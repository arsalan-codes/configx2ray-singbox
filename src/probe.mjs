import net from "node:net";
import { log } from "./util.mjs";
import { linkToSingboxOutbound } from "./parse-link.mjs";

/**
 * A TCP handshake is the cheapest liveness signal that still means something:
 * it proves something is listening on server:port right now.
 */
export function tcpPing(host, port, timeoutMs = 3500) {
  return new Promise((resolve) => {
    const startedAt = Date.now();
    const socket = new net.Socket();
    let settled = false;

    const finish = (alive) => {
      if (settled) return;
      settled = true;
      socket.destroy();
      resolve({ alive, latencyMs: Date.now() - startedAt });
    };

    socket.setTimeout(timeoutMs);
    socket.once("connect", () => finish(true));
    socket.once("timeout", () => finish(false));
    socket.once("error", () => finish(false));
    try {
      socket.connect({ host, port });
    } catch {
      finish(false);
    }
  });
}

async function runPool(items, limit, worker) {
  const results = new Map();
  let cursor = 0;
  const size = Math.max(1, Math.min(limit, items.length));

  async function drain() {
    while (cursor < items.length) {
      const index = cursor++;
      const item = items[index];
      results.set(item, await worker(item));
    }
  }

  await Promise.all(Array.from({ length: size }, drain));
  return results;
}

function targetKey(server, port) {
  return `${server}:${port}`;
}

const UDP_ONLY_PROTOCOLS = new Set(["wireguard"]);

/**
 * Probe every distinct server:port pair used by the stored links.
 * WireGuard is UDP-only, so a TCP handshake says nothing about it; those entries
 * stay "unknown" and are judged by the real-delay test instead.
 */
export async function probeEntries(entries, options) {
  const { timeoutMs = 3500, concurrency = 32, attempts = 2 } = options;

  const targets = new Map();
  for (const entry of entries) {
    if (!entry?.link) continue;
    if (UDP_ONLY_PROTOCOLS.has(entry.proto)) continue;
    let parsed;
    try {
      parsed = linkToSingboxOutbound(entry.link);
    } catch {
      continue;
    }
    const key = targetKey(parsed.server, parsed.port);
    if (!targets.has(key)) targets.set(key, { server: parsed.server, port: parsed.port });
  }

  const keys = [...targets.keys()];
  log.info(`probing ${keys.length} unique endpoint(s) (timeout ${timeoutMs}ms, concurrency ${concurrency})`);

  const results = await runPool(keys, concurrency, async (key) => {
    const { server, port } = targets.get(key);
    let last = { alive: false, latencyMs: 0 };
    for (let attempt = 0; attempt < attempts; attempt++) {
      last = await tcpPing(server, port, timeoutMs);
      if (last.alive) break;
    }
    return last;
  });

  const aliveTargets = [...results.values()].filter((item) => item.alive).length;
  const successRate = keys.length ? aliveTargets / keys.length : 0;
  log.info(`endpoints responding: ${aliveTargets}/${keys.length} (${(successRate * 100).toFixed(0)}%)`);

  return { targets: keys.length, alive: aliveTargets, dead: keys.length - aliveTargets, successRate, results };
}

/**
 * Write probe results into the stored entries. Returns the applied counts.
 * If too few endpoints answered, the whole result set is discarded: that means
 * the *prober* is blind (CI network, DNS outage), not that every config died.
 */
export function applyProbeResults(entries, probe, options = {}) {
  const { minSuccessRate = 0.15 } = options;
  const checkedAt = new Date().toISOString();

  if (!probe.targets) return { applied: false, alive: 0, dead: 0, reason: "no probeable endpoints" };

  if (probe.successRate < minSuccessRate) {
    log.warn(
      `probe success rate ${(probe.successRate * 100).toFixed(0)}% is below the ${(minSuccessRate * 100).toFixed(0)}% floor; keeping the previous liveness data`
    );
    return { applied: false, alive: 0, dead: 0, reason: "success rate below floor" };
  }

  let alive = 0;
  let dead = 0;
  for (const entry of entries) {
    if (!entry?.link) continue;
    if (UDP_ONLY_PROTOCOLS.has(entry.proto)) continue;
    let parsed;
    try {
      parsed = linkToSingboxOutbound(entry.link);
    } catch {
      continue;
    }
    const result = probe.results.get(targetKey(parsed.server, parsed.port));
    if (!result) continue;
    entry.alive = result.alive;
    entry.latencyMs = result.alive ? result.latencyMs : null;
    entry.checkedAt = checkedAt;
    if (result.alive) alive++;
    else dead++;
  }

  return { applied: true, alive, dead, reason: "" };
}
