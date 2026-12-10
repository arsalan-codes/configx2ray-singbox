import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { log } from "./util.mjs";
import { linkToSingboxOutbound } from "./parse-link.mjs";

/** Locate the sing-box binary: config value, SINGBOX_BIN, ./bin, then PATH. */
export function findSingboxBin(config = {}) {
  const candidates = [
    config.realDelay?.bin,
    config.speed?.bin,
    process.env.SINGBOX_BIN,
    config.root ? resolve(config.root, "bin/sing-box.exe") : null,
    config.root ? resolve(config.root, "bin/sing-box") : null,
  ].filter(Boolean);
  for (const candidate of candidates) {
    if (existsSync(candidate)) return candidate;
  }
  return null;
}

async function waitForApi(port, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const response = await fetch(`http://127.0.0.1:${port}/version`, { signal: AbortSignal.timeout(1500) });
      if (response.ok) return true;
    } catch {
      // not up yet
    }
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  return false;
}

async function measure(port, tag, url, timeoutMs) {
  const query = new URLSearchParams({ url, timeout: String(timeoutMs) });
  try {
    const response = await fetch(
      `http://127.0.0.1:${port}/proxies/${encodeURIComponent(tag)}/delay?${query.toString()}`,
      { signal: AbortSignal.timeout(timeoutMs + 3000) }
    );
    if (response.status === 404) return undefined; // not exposed as a Clash proxy (e.g. endpoint)
    if (!response.ok) return null;
    const body = await response.json();
    return typeof body.delay === "number" && body.delay > 0 ? body.delay : null;
  } catch {
    return null;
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
 * Real-delay test (the same idea as v2rayN's "real delay"):
 * sing-box actually establishes each tunnel and fetches a 204 URL through it,
 * so a node that answers TCP but has broken TLS/Reality/credentials fails here.
 * Returns a Map of entry key -> milliseconds or null.
 */
export async function realDelayTest(entries, options) {
  const { bin, url, timeoutMs, concurrency, apiPort, startupTimeoutMs } = options;
  const startedAt = new Date().toISOString();

  const parsed = [];
  for (const entry of entries) {
    if (!entry?.link) continue;
    try {
      const result = linkToSingboxOutbound(entry.link);
      parsed.push({ entry, tag: `t${parsed.length}`, ...result });
    } catch {
      // unsupported links are filtered later anyway
    }
  }
  if (!parsed.length) return { results: new Map(), startedAt, tested: 0 };

  const outbounds = parsed.filter((item) => item.kind !== "endpoint").map((item) => ({ ...item.outbound, tag: item.tag }));
  const endpoints = parsed.filter((item) => item.kind === "endpoint").map((item) => ({ ...item.outbound, tag: item.tag }));

  const testConfig = {
    log: { level: "error" },
    dns: { servers: [{ type: "local", tag: "dns-local" }], final: "dns-local" },
    outbounds: [...outbounds, { type: "direct", tag: "direct" }],
    ...(endpoints.length ? { endpoints } : {}),
    route: { final: "direct", default_domain_resolver: "dns-local", auto_detect_interface: true },
    experimental: { clash_api: { external_controller: `127.0.0.1:${apiPort}` } },
  };

  const dir = mkdtempSync(join(tmpdir(), "arsalanconfs-rd-"));
  const configPath = join(dir, "test.json");
  const logPath = join(dir, "sing-box.log");
  writeFileSync(configPath, JSON.stringify(testConfig, null, 2), "utf8");

  log.info(`real-delay: starting sing-box with ${outbounds.length + endpoints.length} node(s)`);
  const child = spawn(bin, ["run", "-c", configPath], { stdio: ["ignore", "pipe", "pipe"] });
  let stderr = "";
  child.stderr.on("data", (chunk) => {
    if (stderr.length < 4000) stderr += chunk.toString();
  });
  child.stdout.on("data", () => {});

  let results = new Map();
  try {
    const ready = await waitForApi(apiPort, startupTimeoutMs);
    if (!ready) {
      log.warn(`real-delay: sing-box API did not start (${stderr.split("\n")[0] || "no output"})`);
      return { results, startedAt, tested: 0 };
    }
    log.info(`real-delay: testing ${parsed.length} node(s) against ${url} (timeout ${timeoutMs}ms, concurrency ${concurrency})`);
    const measured = await runPool(
      parsed.map((item) => item.tag),
      concurrency,
      (tag) => measure(apiPort, tag, url, timeoutMs)
    );
    for (const item of parsed) {
      const value = measured.get(item.tag);
      if (value !== undefined) results.set(item.entry.key, value);
    }
    const notExposed = [...measured.values()].filter((value) => value === undefined).length;
    if (notExposed) log.info(`real-delay: ${notExposed} node(s) are not exposed by the Clash API (left unverified)`);
  } finally {
    child.kill("SIGKILL");
    try {
      writeFileSync(logPath, stderr, "utf8");
    } catch {
      // temp dir cleanup below
    }
    try {
      rmSync(dir, { recursive: true, force: true });
    } catch {
      // best effort
    }
  }

  const passed = [...results.values()].filter((value) => typeof value === "number").length;
  log.info(`real-delay: ${passed}/${results.size} node(s) returned a real response`);
  return { results, startedAt, tested: results.size };
}

/** Write results into entries; refuse to trust a run where almost nothing passed. */
export function applyRealDelay(entries, { results, startedAt }, { minPassRate = 0.1 } = {}) {
  if (!results.size) return { applied: false, passed: 0, failed: 0, reason: "no measurable node" };

  const passed = [...results.values()].filter((value) => typeof value === "number").length;
  const rate = passed / results.size;
  if (rate < minPassRate) {
    log.warn(
      `real-delay pass rate ${(rate * 100).toFixed(0)}% is below the ${(minPassRate * 100).toFixed(0)}% floor; keeping the previous results`
    );
    return { applied: false, passed, failed: results.size - passed, reason: "pass rate below floor" };
  }

  let applied = 0;
  for (const entry of entries) {
    if (!results.has(entry.key)) continue;
    entry.realDelay = { ms: results.get(entry.key), at: startedAt };
    applied++;
  }
  return { applied: true, passed, failed: results.size - passed, reason: "", entries: applied };
}
