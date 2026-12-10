import { createHash } from "node:crypto";

const LEVELS = { silent: 0, error: 1, warn: 2, info: 3, debug: 4 };
let currentLevel = LEVELS.info;

export function setLogLevel(level) {
  currentLevel = LEVELS[level] ?? LEVELS.info;
}

function emit(level, message) {
  if (LEVELS[level] > currentLevel) return;
  const stream = level === "error" ? process.stderr : process.stdout;
  stream.write(`[${new Date().toISOString()}] ${level.toUpperCase().padEnd(5)} ${message}\n`);
}

export const log = {
  error: (m) => emit("error", m),
  warn: (m) => emit("warn", m),
  info: (m) => emit("info", m),
  debug: (m) => emit("debug", m),
};

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const USER_AGENT =
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36";

/**
 * Fetch a URL with retries. Returns the raw Response.
 */
export async function fetchWithRetry(url, { retries = 3, timeoutMs = 30000, headers = {} } = {}) {
  let lastError;
  for (let attempt = 0; attempt <= retries; attempt++) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const res = await fetch(url, {
        signal: controller.signal,
        headers: { "user-agent": USER_AGENT, accept: "*/*", ...headers },
      });
      if (res.status === 429 || res.status === 503 || res.status >= 500) {
        const retryAfter = Number.parseInt(res.headers.get("retry-after") ?? "", 10);
        const error = new Error(`HTTP ${res.status}`);
        error.retryAfterMs = Number.isFinite(retryAfter) ? retryAfter * 1000 : 0;
        throw error;
      }
      return res;
    } catch (error) {
      lastError = error;
      if (attempt < retries) {
        // Rate limits need real breathing room, not a 800ms nudge.
        const wait = Math.max(error.retryAfterMs || 0, 1500 * 3 ** attempt);
        log.debug(`retry ${attempt + 1}/${retries} for ${url} (${error.message}) in ${wait}ms`);
        await sleep(wait);
      }
    } finally {
      clearTimeout(timer);
    }
  }
  throw lastError;
}

export async function fetchText(url, options) {
  const res = await fetchWithRetry(url, options);
  if (!res.ok) throw new Error(`HTTP ${res.status} for ${url}`);
  return res.text();
}

export async function fetchBytes(url, options) {
  const res = await fetchWithRetry(url, options);
  if (!res.ok) throw new Error(`HTTP ${res.status} for ${url}`);
  return new Uint8Array(await res.arrayBuffer());
}

export function sha256Hex(value) {
  return createHash("sha256").update(value).digest("hex");
}

export function decodeBase64(value) {
  const cleaned = String(value).replace(/\s+/g, "").replace(/-/g, "+").replace(/_/g, "/");
  const padded = cleaned + "=".repeat((4 - (cleaned.length % 4)) % 4);
  return Buffer.from(padded, "base64").toString("utf8");
}

export function encodeBase64(value) {
  return Buffer.from(String(value), "utf8").toString("base64");
}

export function safeDecodeUri(value) {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

export function isTruthyFlag(value) {
  return /^(1|true|yes|on)$/i.test(String(value ?? ""));
}

export function toInt(value, fallback) {
  const n = Number.parseInt(String(value ?? ""), 10);
  return Number.isFinite(n) ? n : fallback;
}
