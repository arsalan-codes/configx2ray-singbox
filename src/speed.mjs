import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { connect } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { performance } from "node:perf_hooks";
import { ProxyAgent, fetch } from "undici";
import { log } from "./util.mjs";
import { linkToSingboxOutbound } from "./parse-link.mjs";

function portOpen(port, timeoutMs) {
  return new Promise((resolve) => {
    const socket = connect({ host: "127.0.0.1", port });
    const finish = (value) => {
      socket.removeAllListeners();
      socket.destroy();
      resolve(value);
    };
    socket.setTimeout(timeoutMs, () => finish(false));
    socket.once("connect", () => finish(true));
    socket.once("error", () => finish(false));
  });
}

async function waitForInbound(port, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await portOpen(port, 1000)) return true;
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  return false;
}

/**
 * Download a bounded slice of a public file through one local inbound and
 * return the measured throughput in Mbit/s. A node can answer TCP and even
 * a 204 delay test while its real throughput is unusable, which is exactly the
 * "connected but crawling" case.
 *
 * A tiny warm-up request opens the tunnel first, so the measurement is the
 * body transfer speed rather than TLS handshake time. A node with a broken
 * tunnel fails the warm-up and is reported as null.
 */
async function measureThroughput(port, options) {
  const { url, timeoutMs, targetBytes, minBytes } = options;
  const dispatcher = new ProxyAgent({ uri: `http://127.0.0.1:${port}`, connectTimeout: 6000 });
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  let bytes = 0;
  let startedAt = null;

  try {
    // Warm-up: same origin and same keep-alive tunnel as the measured request.
    const warmUrl = new URL(url);
    warmUrl.searchParams.set("bytes", "1024");
    const warm = await fetch(warmUrl, {
      dispatcher,
      signal: controller.signal,
      headers: { "cache-control": "no-cache" },
    });
    await warm.arrayBuffer();
    if (!warm.ok) return { mbps: null, bytes: 0 };

    const response = await fetch(url, {
      dispatcher,
      signal: controller.signal,
      headers: { "cache-control": "no-cache", accept: "*/*" },
    });
    if (!response.ok || !response.body) return { mbps: null, bytes: 0 };

    startedAt = performance.now();
    for await (const chunk of response.body) {
      bytes += chunk.length;
      if (bytes >= targetBytes) break;
      if (performance.now() - startedAt > timeoutMs) break;
    }
  } catch {
    // aborted or broken tunnel: judged below from the bytes we did get
  } finally {
    clearTimeout(timer);
    try {
      controller.abort();
    } catch {
      // already aborted
    }
    try {
      await dispatcher.close();
    } catch {
      // best effort
    }
  }

  if (startedAt === null || bytes < minBytes) return { mbps: null, bytes };
  const seconds = Math.max(0.05, (performance.now() - startedAt) / 1000);
  return { mbps: (bytes * 8) / seconds / 1e6, bytes };
}

async function runPool(items, limit, worker) {
  const results = new Map();
  let cursor = 0;
  const size = Math.max(1, Math.min(limit, items.length));
  async function drain() {
    while (cursor < items.length) {
      const index = cursor++;
      results.set(items[index], await worker(items[index]));
    }
  }
  await Promise.all(Array.from({ length: size }, drain));
  return results;
}

/**
 * Runs one sing-box process per chunk with a dedicated mixed inbound per node,
 * so several nodes can be measured in parallel without selector switching.
 */
export async function speedTest(entries, options) {
  const { bin, concurrency, portBase, startupTimeoutMs, timeoutMs } = options;
  const startedAt = new Date().toISOString();

  const parsed = [];
  for (const entry of entries) {
    if (!entry?.link) continue;
    try {
      const result = linkToSingboxOutbound(entry.link);
      // Spread the parser result first: it also has a `port` (the server port),
      // which must not overwrite the local listener port.
      parsed.push({ ...result, entry, tag: `t${parsed.length}`, port: portBase + parsed.length });
    } catch {
      // unsupported links never reach the profile anyway
    }
  }
  if (!parsed.length) return { results: new Map(), startedAt, tested: 0 };

  const inbounds = parsed.map((item, index) => ({
    type: "mixed",
    tag: `in-${index}`,
    listen: "127.0.0.1",
    listen_port: item.port,
  }));
  const rules = parsed.map((item, index) => ({ inbound: [`in-${index}`], outbound: item.tag }));

  const testConfig = {
    log: { level: "error" },
    dns: { servers: [{ type: "local", tag: "dns-local" }], final: "dns-local" },
    inbounds,
    outbounds: [
      ...parsed.filter((item) => item.kind !== "endpoint").map((item) => ({ ...item.outbound, tag: item.tag })),
      { type: "direct", tag: "direct" },
    ],
    ...(parsed.some((item) => item.kind === "endpoint")
      ? { endpoints: parsed.filter((item) => item.kind === "endpoint").map((item) => ({ ...item.outbound, tag: item.tag })) }
      : {}),
    // The unmatched-traffic rule rejects instead of falling through to direct:
    // a route mistake must fail the measurement, not silently measure the
    // runner's own connection and report a fake 500 Mbps.
    route: {
      rules: [...rules, { action: "reject" }],
      final: "direct",
      default_domain_resolver: "dns-local",
      auto_detect_interface: true,
    },
  };

  const dir = mkdtempSync(join(tmpdir(), "arsalanconfs-speed-"));
  const configPath = join(dir, "test.json");
  writeFileSync(configPath, JSON.stringify(testConfig, null, 2), "utf8");

  const child = spawn(bin, ["run", "-c", configPath], { stdio: ["ignore", "pipe", "pipe"] });
  let stderr = "";
  child.stderr.on("data", (chunk) => {
    if (stderr.length < 4000) stderr += chunk.toString();
  });
  child.stdout.on("data", () => {});

  const results = new Map();
  try {
    const ready = await waitForInbound(portBase, startupTimeoutMs);
    if (!ready) {
      log.warn(`speed: sing-box did not start (${stderr.split("\n").slice(0, 3).join(" | ") || "no output"})`);
      return { results, startedAt, tested: 0 };
    }

    log.info(`speed: measuring ${parsed.length} node(s) through sing-box (${Math.round(timeoutMs / 1000)}s per node)`);
    const measured = await runPool(parsed, concurrency, (item) => measureThroughput(item.port, options));
    for (const item of parsed) {
      const value = measured.get(item);
      if (!value) continue;
      results.set(item.entry.key, value.mbps);
    }
  } finally {
    child.kill("SIGKILL");
    try {
      rmSync(dir, { recursive: true, force: true });
    } catch {
      // best effort
    }
  }

  return { results, startedAt, tested: results.size };
}

/** Store the measurement; a null value means "measured, unusably slow". */
export function applySpeed(entries, { results: speedResults, startedAt }, { minMbps = 0.4, minPassRate = 0.1 } = {}) {
  if (!speedResults.size) return { applied: false, passed: 0, failed: 0, reason: "no measurable node", median: null };

  const passed = [...speedResults.values()].filter((value) => typeof value === "number").length;
  const rate = passed / speedResults.size;
  if (rate < minPassRate) {
    log.warn(
      `speed pass rate ${(rate * 100).toFixed(0)}% is below the ${(minPassRate * 100).toFixed(0)}% floor; keeping the previous measurements`
    );
    return { applied: false, passed, failed: speedResults.size - passed, reason: "pass rate below floor", median: null };
  }

  let fast = 0;
  let slow = 0;
  const values = [];
  for (const entry of entries) {
    if (!speedResults.has(entry.key)) continue;
    const mbps = speedResults.get(entry.key);
    entry.speed = { mbps: typeof mbps === "number" ? Number(mbps.toFixed(2)) : null, at: startedAt };
    if (entry.speed.mbps !== null && entry.speed.mbps >= minMbps) {
      fast++;
      values.push(entry.speed.mbps);
    } else {
      slow++;
    }
  }
  values.sort((a, b) => a - b);
  const median = values.length ? Number(values[Math.floor(values.length / 2)].toFixed(2)) : null;
  return { applied: true, passed: fast, failed: slow, reason: "", entries: fast + slow, median };
}
