import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { sha256Hex } from "./util.mjs";

const STORE_VERSION = 1;
const SEEN_FILE_TTL_MS = 14 * 24 * 60 * 60 * 1000;

function storePath(config) {
  return join(config.dataPath, "configs.json");
}

function emptyStore() {
  return { version: STORE_VERSION, updatedAt: new Date().toISOString(), seenFiles: {}, seenUrls: {}, entries: [] };
}

export function loadStore(config) {
  try {
    const parsed = JSON.parse(readFileSync(storePath(config), "utf8"));
    const rawEntries = Array.isArray(parsed.entries) ? parsed.entries : [];
    const canonical = new Map((config?.channels ?? []).map((name) => [name.toLowerCase(), name]));
    // Repair links that were stored with HTML-escaped separators (&amp;) by an
    // older parser version, and collapse the duplicates that creates.
    const seen = new Set();
    const entries = [];
    for (const entry of rawEntries) {
      if (!entry?.link) continue;
      const link = String(entry.link).replace(/&amp;/g, "&");
      const key = link === entry.link ? entry.key : linkKey(link);
      if (seen.has(key)) continue;
      seen.add(key);
      const repaired = { ...entry, link, key };
      if (repaired.country !== undefined && typeof repaired.country !== "string") delete repaired.country;
      if (repaired.proto === "wireguard") {
        // TCP verdicts for a UDP-only protocol are meaningless.
        delete repaired.alive;
        delete repaired.latencyMs;
      }
      const post = repaired.source?.post ?? "";
      const slug = post.includes("t.me/") ? post.split("t.me/")[1].split("/")[0].toLowerCase() : "";
      if (!repaired.source?.channel && slug && canonical.has(slug)) {
        repaired.source = { ...repaired.source, channel: canonical.get(slug) };
      }
      entries.push(repaired);
    }
    return {
      version: STORE_VERSION,
      updatedAt: parsed.updatedAt ?? new Date().toISOString(),
      seenFiles: parsed.seenFiles && typeof parsed.seenFiles === "object" ? parsed.seenFiles : {},
      seenUrls: parsed.seenUrls && typeof parsed.seenUrls === "object" ? parsed.seenUrls : {},
      entries,
    };
  } catch {
    return emptyStore();
  }
}

export function saveStore(config, store) {
  mkdirSync(config.dataPath, { recursive: true });
  store.updatedAt = new Date().toISOString();
  writeFileSync(storePath(config), `${JSON.stringify(store, null, 2)}\n`, "utf8");
}

/** Dedupe key ignores the remark fragment, so renamed duplicates collapse. */
export function linkKey(link) {
  const withoutFragment = String(link).split("#")[0].trim();
  return sha256Hex(withoutFragment).slice(0, 12);
}

export function protocolOf(link) {
  return String(link).split("://")[0].toLowerCase();
}

export function remarkOf(link) {
  const hashAt = String(link).indexOf("#");
  if (hashAt < 0) return "";
  try {
    return decodeURIComponent(String(link).slice(hashAt + 1)).trim();
  } catch {
    return String(link).slice(hashAt + 1).trim();
  }
}

/**
 * Merge freshly converted links into the store.
 * @returns {{added:number, duplicates:number}}
 */
export function ingestLinks(store, links, source) {
  const known = new Set(store.entries.map((entry) => entry.key));
  const addedAt = new Date().toISOString();
  let added = 0;
  let duplicates = 0;

  for (const link of links) {
    const key = linkKey(link);
    if (known.has(key)) {
      duplicates++;
      continue;
    }
    known.add(key);
    store.entries.push({
      key,
      link: String(link).trim(),
      proto: protocolOf(link),
      name: remarkOf(link),
      source: {
        channel: source.channel ?? "",
        post: source.post ?? "",
        file: source.file ?? "",
        date: source.date ?? "",
      },
      addedAt,
    });
    added++;
  }
  return { added, duplicates };
}

export function markFileSeen(store, fileHash, source) {
  const at = new Date().toISOString();
  store.seenFiles[fileHash] = { at, post: source.post ?? "", file: source.file ?? "", url: source.url ?? "" };
  if (source.url) {
    store.seenUrls = store.seenUrls ?? {};
    store.seenUrls[source.url] = fileHash;
  }
}

export function isFileSeen(store, fileHash) {
  return Boolean(store.seenFiles[fileHash]);
}

/** Cheap pre-download check: the mirror's file URL is stable per post. */
export function isUrlSeen(store, url) {
  return Boolean(url && store.seenUrls?.[url]);
}

/**
 * Drop stale entries (these proxies die quickly) and cap the list size.
 */
export function pruneStore(store, { keepDays, maxEntries }) {
  const cutoff = Date.now() - keepDays * 24 * 60 * 60 * 1000;
  const fresh = store.entries.filter((entry) => {
    const time = Date.parse(entry.addedAt ?? entry.source?.date ?? "");
    return Number.isFinite(time) && time >= cutoff;
  });
  const expired = store.entries.length - fresh.length;

  fresh.sort((a, b) => Date.parse(b.addedAt) - Date.parse(a.addedAt));
  const capped = fresh.slice(0, maxEntries);

  // Drop bookkeeping for files that fell out of the retention window.
  const seenCutoff = Date.now() - SEEN_FILE_TTL_MS;
  const seenFiles = {};
  for (const [hash, value] of Object.entries(store.seenFiles)) {
    const time = Date.parse(value?.at ?? value ?? "");
    if (Number.isFinite(time) && time >= seenCutoff) seenFiles[hash] = value;
  }
  const seenUrls = {};
  for (const [url, hash] of Object.entries(store.seenUrls ?? {})) {
    if (seenFiles[hash]) seenUrls[url] = hash;
  }

  store.entries = capped;
  store.seenFiles = seenFiles;
  store.seenUrls = seenUrls;
  return { removed: expired, truncated: Math.max(0, fresh.length - capped.length) };
}
