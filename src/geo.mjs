import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import dns from "node:dns/promises";
import { log } from "./util.mjs";
import { linkToSingboxOutbound } from "./parse-link.mjs";

const CACHE_TTL_MS = 30 * 24 * 60 * 60 * 1000;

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

function withTimeout(promise, ms, fallback) {
  return Promise.race([
    promise.catch(() => fallback),
    new Promise((resolve) => setTimeout(() => resolve(fallback), ms)),
  ]);
}

export function loadGeoCache(path) {
  try {
    const parsed = JSON.parse(readFileSync(path, "utf8"));
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch {
    return {};
  }
}

export function saveGeoCache(path, cache) {
  mkdirSync(join(path, ".."), { recursive: true });
  writeFileSync(path, `${JSON.stringify(cache, null, 2)}\n`, "utf8");
}

function fresh(cache, key) {
  const item = cache[key];
  if (!item) return null;
  const at = Date.parse(item.at ?? "");
  if (!Number.isFinite(at) || Date.now() - at > CACHE_TTL_MS) return null;
  return item;
}

const COUNTRY_RE = /^[A-Z]{2}$/;

/** Drop cache rows written by older buggy versions (non-ISO country values). */
function sanitizeCache(cache) {
  for (const [key, value] of Object.entries(cache)) {
    if (key.startsWith("ip:") && !COUNTRY_RE.test(String(value?.cc ?? ""))) delete cache[key];
    if (key.startsWith("host:") && (typeof value?.ip !== "string" || !value.ip)) delete cache[key];
  }
  return cache;
}

async function resolveHosts(hosts, concurrency) {
  return runPool(hosts, concurrency, async (host) => {
    if (/^[\d.]+$/.test(host) || host.includes(":")) return host;
    const result = await withTimeout(dns.lookup(host, { family: 0 }), 4000, null);
    return result?.address ?? null;
  });
}

async function lookupBatch(ips) {
  const countries = new Map();
  for (let index = 0; index < ips.length; index += 100) {
    const chunk = ips.slice(index, index + 100);
    try {
      const response = await fetch("http://ip-api.com/batch?fields=status,countryCode,query", {
        method: "POST",
        body: JSON.stringify(chunk),
        headers: { "content-type": "application/json" },
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const rows = await response.json();
      for (const row of rows) {
        if (row?.status === "success" && row.countryCode) countries.set(row.query, row.countryCode);
      }
    } catch (error) {
      log.debug(`ip-api batch failed: ${error.message}`);
    }
  }
  return countries;
}

async function lookupSingle(ip) {
  const providers = [
    { url: `https://api.country.is/${encodeURIComponent(ip)}`, pick: (row) => row.country },
    {
      url: `https://api.iplocation.net/?ip=${encodeURIComponent(ip)}`,
      pick: (row) => row.country_code2,
    },
    {
      url: `https://ipwho.is/${encodeURIComponent(ip)}`,
      pick: (row) => (row.success === false ? null : row.country_code),
    },
  ];
  for (const provider of providers) {
    try {
      const response = await fetch(provider.url, {
        signal: AbortSignal.timeout(4000),
        headers: { "user-agent": "arsalanConfs/1.0" },
      });
      if (!response.ok) continue;
      const value = provider.pick(await response.json());
      if (value) return String(value).toUpperCase();
    } catch {
      // try the next provider
    }
  }
  return null;
}

/**
 * Resolve each entry's server address and tag it with an ISO country code.
 * Free-config subscriptions mostly sell "Iran is blocked" problems: a node whose
 * server sits in a sanctioned country will get blocked by Google/Gemini no matter
 * how fast it is, so the builder needs this to route around them.
 */
export async function annotateCountries(entries, options, cachePath) {
  const { concurrency = 16, enabled = true } = options;
  if (!enabled) return { annotated: 0, unknown: 0, countries: {} };

  const cache = sanitizeCache(loadGeoCache(cachePath));
  const targets = new Map();
  for (const entry of entries) {
    if (!entry?.link) continue;
    let parsed;
    try {
      parsed = linkToSingboxOutbound(entry.link);
    } catch {
      continue;
    }
    if (!targets.has(parsed.server)) targets.set(parsed.server, []);
    targets.get(parsed.server).push(entry);
  }

  const hosts = [...targets.keys()];
  log.info(`geolocating ${hosts.length} server address(es)`);

  const cachedHosts = hosts.filter((host) => fresh(cache, `host:${host}`));
  const uncachedHosts = hosts.filter((host) => !cachedHosts.includes(host));

  const resolved = new Map();
  for (const host of cachedHosts) resolved.set(host, cache[`host:${host}`].ip);
  if (uncachedHosts.length) {
    const fresh_ = await resolveHosts(uncachedHosts, concurrency);
    for (const [host, ip] of fresh_) {
      resolved.set(host, ip);
      cache[`host:${host}`] = { ip, at: new Date().toISOString() };
    }
  }

  const ips = [...new Set([...resolved.values()].filter(Boolean))];
  const uncachedIps = ips.filter((ip) => !fresh(cache, `ip:${ip}`));
  const countries = new Map();
  for (const ip of ips) {
    const item = fresh(cache, `ip:${ip}`);
    if (item?.cc && COUNTRY_RE.test(String(item.cc))) countries.set(ip, String(item.cc).toUpperCase());
  }

  if (uncachedIps.length) {
    log.info(`country lookup for ${uncachedIps.length} address(es)`);
    const looked = await lookupBatch(uncachedIps);
    const missing = uncachedIps.filter((ip) => !looked.has(ip));
    if (missing.length) {
      log.debug(`batch lookup missed ${missing.length} address(es); falling back to api.country.is`);
      // runPool returns Map<ip, country>, so no extra tuple wrapping here.
      const fallback = await runPool(missing, 6, (ip) => lookupSingle(ip));
      for (const [ip, cc] of fallback) {
        if (cc) looked.set(ip, cc);
      }
    }
    for (const [ip, cc] of looked) {
      if (!COUNTRY_RE.test(String(cc))) continue;
      countries.set(ip, String(cc).toUpperCase());
      cache[`ip:${ip}`] = { cc: String(cc).toUpperCase(), at: new Date().toISOString() };
    }
  }

  let annotated = 0;
  let unknown = 0;
  const byCountry = {};
  for (const [host, hostEntries] of targets) {
    const ip = resolved.get(host);
    const cc = ip ? countries.get(ip) : null;
    for (const entry of hostEntries) {
      if (cc) {
        entry.country = cc;
        annotated++;
        byCountry[cc] = (byCountry[cc] || 0) + 1;
      } else {
        delete entry.country;
        unknown++;
      }
    }
  }

  const known = annotated / Math.max(1, entries.length);
  if (known < 0.2 && entries.length > 20) {
    // The resolver or the geolocation API is down, not "everything is unknown".
    // Keep whatever we already know instead of collapsing every group.
    log.warn(`only ${(known * 100).toFixed(0)}% of servers could be geolocated; country routing is limited`);
  }

  log.info(`geolocation done: ${annotated} tagged, ${unknown} unknown, ${Object.keys(byCountry).length} countries`);
  saveGeoCache(cachePath, cache);
  return { annotated, unknown, countries: byCountry };
}
