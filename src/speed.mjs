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

/** Two bounded transfers on a warm tunnel. Include response latency and exclude
 * cleanup time. A truncated 200 or an HTML landing page isn't a speed test. */
export async function downloadSample(url, bytes, request, now = () => performance.now()) {
  const target = new URL(url);
  target.searchParams.set("bytes", String(bytes));
  const start = now();
  const response = await request(target);
  const type = response.headers.get("content-type") ?? "";
  if (response.status !== 200 || !response.body || /text\/html|application\/json/i.test(type)) {
    await response.body?.cancel();
    return null;
  }
  let read = 0;
  for await (const chunk of response.body) {
    read += chunk.length;
    if (read >= bytes) break;
  }
  if (read !== bytes) return null;
  return { bytes, elapsedMs: Math.max(1, now() - start) };
}

async function measureThroughput(port, options) {
  const { url, timeoutMs, targetBytes, minBytes } = options;
  const dispatcher = new ProxyAgent({ uri: `http://127.0.0.1:${port}`, connectTimeout: 6000 });
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  const request = (target) => fetch(target, {
    dispatcher,
    signal: controller.signal,
    redirect: "error",
    headers: { "cache-control": "no-cache", "accept-encoding": "identity" },
  });
  const failure = { mbps: null, bytes: 0 };
  try {
    if (!await downloadSample(url, 1024, request)) return failure;
    const first = Math.floor(targetBytes / 2);
    const sizes = first >= minBytes ? [first, targetBytes - first] : [targetBytes];
    let elapsedMs = 0;
    for (const size of sizes) {
      const sample = await downloadSample(url, size, request);
      if (!sample) return failure;
      elapsedMs += sample.elapsedMs;
    }
    return { mbps: targetBytes * 8 / elapsedMs / 1000, bytes: targetBytes };
  } catch {
    return failure;
  } finally {
    clearTimeout(timer);
    controller.abort();
    await dispatcher.destroy().catch(() => {});
  }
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
