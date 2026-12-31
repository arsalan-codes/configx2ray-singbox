import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { encodeBase64, log } from "./util.mjs";
import { linkToSingboxOutbound, SUPPORTED_PROTOCOLS } from "./parse-link.mjs";

const RESERVED_EXTRA = ["proxy", "direct", "block", "dns-out", "tun-in", "mixed-in", "auto", "gemini"];

/** How long a real-delay verdict stays valid before it must be re-measured. */
export const REAL_DELAY_TTL_MS = 6 * 60 * 60 * 1000;

export function freshRealDelay(entry) {
  const value = entry?.realDelay;
  if (!value || !value.at) return undefined;
  const age = Date.now() - Date.parse(value.at);
  if (!Number.isFinite(age) || age < -60000 || age > REAL_DELAY_TTL_MS) return undefined;
  return value.ms;
}

/** Measured throughput in Mbit/s (null = measured but failed, undefined = never measured). */
export function freshSpeed(entry) {
  const value = entry?.speed;
  if (!value || !value.at) return undefined;
  const age = Date.now() - Date.parse(value.at);
  if (!Number.isFinite(age) || age < -60000 || age > REAL_DELAY_TTL_MS) return undefined;
  return value.mbps;
}

export const NAMING_DEFAULTS = {
  scheme: "country-index",
  prefix: "arsalanConfs",
  pad: 2,
  order: "latency",
  includeServer: false,
  overridesPath: "data/names.json",
};

function cleanTag(raw, fallback) {
  const cleaned = String(raw ?? "")
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u001f\u007f]/g, " ")
    .replace(/\s+/g, " ")
    .trim();
  return (cleaned || fallback).slice(0, 60);
}

function uniqueTag(base, used) {
  let tag = base;
  let index = 2;
  while (used.has(tag)) {
    tag = `${base.slice(0, 52)} #${index}`;
    index++;
  }
  used.add(tag);
  return tag;
}

function pad(value, width) {
  return String(value).padStart(width, "0");
}

// Estimated wait for a 256 KiB transfer with a penalty for retries and
// delay variation. Measurements are evidence tiers, not synthetic ping values.
export function qualityOf(entry) {
  const delay = freshRealDelay(entry);
  const speed = freshSpeed(entry);
  const timed = Number.isFinite(delay) && delay > 0;
  const transferred = Number.isFinite(speed) && speed > 0;
  const tier = timed && transferred ? 0 : transferred ? 1 : timed ? 2 : 3;
  const reliability = timed ? entry.realDelay.reliability ?? 1 : 0;
  const jitter = timed ? entry.realDelay.jitterMs ?? 0 : 0;
  const transfer = transferred ? 2097.152 / speed : 0;
  const cost = (timed ? delay : 0) + Math.min(jitter, 3000) * 0.5 +
    Math.min(transfer, 10000) + 1800 * (1 - reliability);
  return { tier, cost };
}

function compareQuality(a, b) {
  const left = qualityOf(a.entry);
  const right = qualityOf(b.entry);
  return left.tier - right.tier || left.cost - right.cost ||
    String(a.entry.key).localeCompare(String(b.entry.key));
}

function orderParsed(parsed, order) {
  const copy = [...parsed];
  const delayOf = (item) =>
    freshRealDelay(item.entry) ?? item.entry.latencyMs ?? Number.MAX_SAFE_INTEGER;
  const speedOf = (item) => {
    const value = freshSpeed(item.entry);
    return typeof value === "number" ? value : -1;
  };

  if (order === "quality") {
    copy.sort(compareQuality);
  } else if (order === "speed") {
    // Fastest countries first, then the fastest node inside each country.
    const best = new Map();
    for (const item of copy) {
      const cc = item.entry.country ?? "XX";
      const value = speedOf(item);
      if (!best.has(cc) || value > best.get(cc)) best.set(cc, value);
    }
    const rank = (cc) => (cc === "XX" ? -2 : best.get(cc) ?? -1);
    copy.sort((a, b) => {
      const left = String(a.entry.country ?? "XX");
      const right = String(b.entry.country ?? "XX");
      if (left !== right) {
        const diff = rank(right) - rank(left);
        if (diff !== 0) return diff;
        return left.localeCompare(right);
      }
      return speedOf(b) - speedOf(a) || delayOf(a) - delayOf(b);
    });
  } else if (order === "latency") {
    // Countries are grouped (so the client list reads US-01…US-79, then the next
    // country) and the groups themselves are ordered by their fastest node.
    const best = new Map();
    for (const item of copy) {
      const cc = item.entry.country ?? "XX";
      const latency = delayOf(item);
      if (!best.has(cc) || latency < best.get(cc)) best.set(cc, latency);
    }
    const rank = (cc) => (cc === "XX" ? Number.MAX_SAFE_INTEGER : best.get(cc) ?? Number.MAX_SAFE_INTEGER);
    copy.sort((a, b) => {
      const left = String(a.entry.country ?? "XX");
      const right = String(b.entry.country ?? "XX");
      if (left !== right) {
        const diff = rank(left) - rank(right);
        if (diff !== 0) return diff;
        return left.localeCompare(right);
      }
      return (
        delayOf(a) - delayOf(b) ||
        (a.outbound.server ?? "").localeCompare(b.outbound.server ?? "")
      );
    });
  } else if (order === "country") {
    copy.sort(
      (a, b) =>
        (a.entry.country ?? "ZZ").localeCompare(b.entry.country ?? "ZZ") ||
        a.outbound.server.localeCompare(b.outbound.server)
    );
  } else if (order === "added") {
    copy.sort((a, b) => Date.parse(b.entry.addedAt ?? 0) - Date.parse(a.entry.addedAt ?? 0));
  }
  return copy;
}

/**
 * Node names are configurable: see `naming` in config.json.
 * scheme=country-index -> "US-01", country-server -> "US 8.211.53.194",
 * index -> "arsalanConfs-001", remark -> the channel's own label.
 * data/names.json can override any single node by server address or link key.
 */
export function nameItems(parsed, { naming = {}, overrides = {}, profileName = "proxy" } = {}) {
  const options = { ...NAMING_DEFAULTS, ...naming };
  const ordered = orderParsed(parsed, options.order);
  const used = new Set([...RESERVED_EXTRA, profileName]);
  const counters = { all: 0 };
  const items = [];

  for (const item of ordered) {
    const { outbound, entry } = item;
    const country = entry.country ?? null;
    const cc = country ?? "XX";
    const server = outbound.server;

    const override = overrides[server] ?? overrides[entry.key];
    let base;
    if (override) {
      base = override;
    } else if (options.scheme === "remark") {
      base = entry.name || server;
    } else if (options.scheme === "country-server") {
      base = country ? `${country} ${server}` : server;
    } else if (options.scheme === "index") {
      counters.all++;
      base = `${options.prefix}-${pad(counters.all, options.pad)}`;
    } else {
      // country-index (default)
      counters[cc] = (counters[cc] ?? 0) + 1;
      base = `${cc}-${pad(counters[cc], options.pad)}`;
    }

    if (options.includeServer && !override && options.scheme !== "country-server") {
      base = `${base} ${server}`;
    }

    const tag = uniqueTag(cleanTag(base, `${entry.proto}-${entry.key}`), used);
    items.push({ outbound: { ...outbound, tag }, country, entry, kind: item.kind ?? "outbound" });
  }

  return items;
}

/**
 * Identity of a node, ignoring its tag. The upstream channel republishes the
 * same config under many links (one run had 24 identical US entries), which
 * inflates the profile, makes every client probe the same endpoint repeatedly
 * and hides the real choice from the user.
 */
export function outboundIdentity(outbound) {
  const canonical = (value) => {
    if (Array.isArray(value)) return value.map(canonical);
    if (value && typeof value === "object") {
      return Object.fromEntries(
        Object.keys(value)
          .sort((a, b) => a.localeCompare(b))
          .map((key) => [key, canonical(value[key])])
      );
    }
    return value;
  };
  const copy = { ...outbound };
  // The tag is only a label; everything else defines the actual connection, so
  // two nodes with the same credentials but a different transport must stay
  // separate.
  delete copy.tag;
  return JSON.stringify(canonical(copy));
}

/** Keeps the copy with the best measured speed, then the lowest real delay. */
function preferCopy(candidate, current) {
  const candidateSpeed = freshSpeed(candidate.entry);
  const currentSpeed = freshSpeed(current.entry);
  if (typeof candidateSpeed === "number" && typeof currentSpeed === "number" && candidateSpeed !== currentSpeed) {
    return candidateSpeed > currentSpeed;
  }
  const candidateDelay = freshRealDelay(candidate.entry);
  const currentDelay = freshRealDelay(current.entry);
  if (typeof candidateDelay === "number" && typeof currentDelay === "number" && candidateDelay !== currentDelay) {
    return candidateDelay < currentDelay;
  }
  if (typeof candidateDelay === "number" && typeof currentDelay !== "number") return true;
  return false;
}

/**
 * Turn stored share links into sing-box outbounds.
 * The channel's own remarks are just "@ConfigX2ray🌐12" noise, so names are
 * generated from the server's country and address.
 */
export function buildOutbounds(entries, { profileName = "proxy", naming = {}, overrides = {}, minMbps = 0 } = {}) {
  const parsed = [];
  const skipped = [];
  let unreachable = 0;
  let realDelayFailed = 0;
  let tooSlow = 0;

  for (const entry of entries) {
    if (SUPPORTED_PROTOCOLS.includes(entry.proto) === false) {
      skipped.push({ reason: `unsupported protocol: ${entry.proto}`, link: entry.link });
      continue;
    }
    if (entry.alive === false) {
      // Dropped by the latest TCP probe: the endpoint no longer answers.
      unreachable++;
      continue;
    }
    if (freshRealDelay(entry) === null) {
      // TCP answered but no real request ever came back through the tunnel.
      realDelayFailed++;
      continue;
    }
    const mbps = freshSpeed(entry);
    if (mbps === null || (typeof mbps === "number" && minMbps > 0 && mbps < minMbps)) {
      // Connected and answered, but throughput is unusable (the "works but crawls" case).
      tooSlow++;
      continue;
    }
    try {
      const result = linkToSingboxOutbound(entry.link);
      parsed.push({ entry, outbound: result.outbound, kind: result.kind, server: result.server });
    } catch (error) {
      skipped.push({ reason: error.message, link: entry.link });
    }
  }

  const byIdentity = new Map();
  let duplicates = 0;
  for (const item of parsed) {
    const identity = outboundIdentity(item.outbound);
    const current = byIdentity.get(identity);
    if (!current) {
      byIdentity.set(identity, item);
      continue;
    }
    duplicates++;
    const better = naming.order === "quality"
      ? compareQuality(item, current) < 0 : preferCopy(item, current);
    if (better) byIdentity.set(identity, item);
  }
  const items = nameItems([...byIdentity.values()], { naming, overrides, profileName });

  return {
    items,
    outbounds: items.filter((item) => item.kind !== "endpoint").map((item) => item.outbound),
    endpoints: items.filter((item) => item.kind === "endpoint").map((item) => item.outbound),
    skipped,
    duplicates,
    unreachable,
    realDelayFailed,
    tooSlow,
    used: items.map((i) => i.entry),
  };
}

export function buildSingboxConfig(outbounds, options = {}) {
  const {
    profileName = "proxy",
    autoTags = null,
    fastTags = [],
    geminiTags = [],
    aiDomains = [],
    endpoints = [],
  } = options;

  const allTags = [...outbounds.map((outbound) => outbound.tag), ...endpoints.map((endpoint) => endpoint.tag)];
  const auto = Array.isArray(autoTags) && autoTags.length ? autoTags : allTags;
  const fast = fastTags.length ? fastTags : [];
  const gemini = geminiTags.length ? geminiTags : [];

  const groupOutbounds = ["auto"];
  if (fast.length) groupOutbounds.push("fast");
  if (gemini.length) groupOutbounds.push("gemini");
  groupOutbounds.push(...allTags);

  const groups = [
    {
      type: "selector",
      tag: profileName,
      outbounds: groupOutbounds,
      // When enough nodes have a measured fast throughput, start there: a
      // latency-based pick is often a fast-ping / crawling-download node.
      default: fast.length ? "fast" : "auto",
    },
    {
      type: "urltest",
      tag: "auto",
      outbounds: auto,
      url: "https://cp.cloudflare.com/generate_204",
      interval: "5m",
      tolerance: 50,
    },
  ];

  if (fast.length) {
    // Only nodes above speed.fastMbps. `auto` still contains everything that
    // passed the floor, so a user can choose ping (auto) or throughput (fast).
    groups.push({
      type: "urltest",
      tag: "fast",
      outbounds: fast,
      url: "https://cp.cloudflare.com/generate_204",
      interval: "5m",
      tolerance: 50,
    });
  }

  if (gemini.length) {
    groups.push({
      type: "urltest",
      tag: "gemini",
      outbounds: gemini,
      url: "https://www.gstatic.com/generate_204",
      interval: "5m",
      tolerance: 50,
    });
  }

  const rules = [
    { action: "sniff" },
    { protocol: "dns", action: "hijack-dns" },
    { ip_is_private: true, outbound: "direct" },
  ];
  if (gemini.length && aiDomains.length) {
    // Google/Gemini refuse sanctioned exit IPs; send those domains through the
    // group that only holds nodes whose server sits in a supported country.
    rules.push({ domain_suffix: aiDomains, outbound: "gemini" });
  }

  return {
    log: { level: "warn", timestamp: true },
    dns: {
      servers: [
        // The detour must be the selector itself: the published profile has no
        // outbound named "proxy", so a fixed name silently broke DNS-over-HTTPS.
        { tag: "dns-remote", type: "https", server: "1.1.1.1", detour: profileName },
        { tag: "dns-local", type: "local" },
      ],
      final: "dns-remote",
      strategy: "prefer_ipv4",
    },
    inbounds: [
      {
        type: "tun",
        tag: "tun-in",
        address: ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
        mtu: 9000,
        auto_route: true,
        stack: "mixed",
      },
      { type: "mixed", tag: "mixed-in", listen: "127.0.0.1", listen_port: 2080 },
    ],
    outbounds: [...groups, ...outbounds, { type: "direct", tag: "direct" }],
    ...(endpoints.length ? { endpoints } : {}),
    route: {
      rules,
      final: profileName,
      auto_detect_interface: true,
      default_domain_resolver: "dns-local",
    },
    experimental: {
      cache_file: { enabled: true },
      // The published file is a complete client profile: GUI clients (including
      // the bundled app) drive group selection and traffic stats over this API.
      clash_api: { external_controller: "127.0.0.1:9090", default_mode: "rule" },
    },
  };
}

const REQUIRED = {
  vless: ["server", "server_port", "uuid"],
  vmess: ["server", "server_port", "uuid"],
  trojan: ["server", "server_port", "password"],
  shadowsocks: ["server", "server_port", "method", "password"],
  socks: ["server", "server_port"],
  wireguard: ["address", "private_key", "peers"],
};

export function validateSingboxConfig(config) {
  const problems = [];
  if (!Array.isArray(config.outbounds) || config.outbounds.length < 3) problems.push("config has no outbounds");

  const tags = new Set();
  for (const endpoint of config.endpoints ?? []) {
    if (!endpoint.tag) problems.push("endpoint without tag");
    if (tags.has(endpoint.tag)) problems.push(`duplicate tag: ${endpoint.tag}`);
    tags.add(endpoint.tag);
    for (const field of REQUIRED.wireguard) {
      if (!endpoint[field] || (Array.isArray(endpoint[field]) && !endpoint[field].length)) {
        problems.push(`${endpoint.tag}: missing ${field}`);
      }
    }
    const peer = endpoint.peers?.[0];
    if (!peer?.address || !peer?.port || !peer?.public_key) {
      problems.push(`${endpoint.tag}: incomplete peer`);
    }
  }
  for (const outbound of config.outbounds) {
    if (!outbound.tag) problems.push(`outbound without tag: ${JSON.stringify(outbound).slice(0, 80)}`);
    if (tags.has(outbound.tag)) problems.push(`duplicate tag: ${outbound.tag}`);
    tags.add(outbound.tag);
    if (["selector", "urltest", "direct", "block"].includes(outbound.type)) continue;
    const required = REQUIRED[outbound.type];
    if (!required) {
      problems.push(`unknown outbound type: ${outbound.type}`);
      continue;
    }
    for (const field of required) {
      if (outbound[field] === undefined || outbound[field] === null || outbound[field] === "") {
        problems.push(`${outbound.tag}: missing ${field}`);
      }
    }
    if (outbound.tls?.reality?.enabled) {
      if (!outbound.tls.server_name) problems.push(`${outbound.tag}: reality without server_name`);
      if (!outbound.tls.utls?.enabled) problems.push(`${outbound.tag}: reality without uTLS fingerprint`);
    }
  }

  for (const outbound of config.outbounds) {
    if (outbound.type !== "selector" && outbound.type !== "urltest") continue;
    if (!Array.isArray(outbound.outbounds) || !outbound.outbounds.length) {
      problems.push(`${outbound.tag}: empty member list`);
      continue;
    }
    for (const member of outbound.outbounds) {
      if (!tags.has(member)) problems.push(`${outbound.tag}: unknown member ${member}`);
    }
    if (outbound.type === "selector" && outbound.default && !outbound.outbounds.includes(outbound.default)) {
      problems.push(`${outbound.tag}: default not in member list`);
    }
  }

  // sing-box parses these references without complaint but fails (or falls
  // back) at runtime, so validate them here: the published file is a complete
  // client config, not just a node list.
  for (const server of config.dns?.servers ?? []) {
    if (server.detour && !tags.has(server.detour)) {
      problems.push(`dns ${server.tag ?? server.server}: unknown detour ${server.detour}`);
    }
  }
  for (const rule of config.route?.rules ?? []) {
    if (rule.outbound && !tags.has(rule.outbound)) {
      problems.push(`route rule: unknown outbound ${rule.outbound}`);
    }
  }
  if (typeof config.route?.final === "string" && !tags.has(config.route.final)) {
    problems.push(`route final: unknown outbound ${config.route.final}`);
  }

  return problems;
}

function countBy(items, key) {
  return items.reduce((acc, item) => {
    const value = item[key] ?? "unknown";
    acc[value] = (acc[value] || 0) + 1;
    return acc;
  }, {});
}

function median(values) {
  if (!values.length) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  const value = sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
  return Number(value.toFixed(2));
}

function loadNameOverrides(config) {
  const path = resolve(config.root ?? process.cwd(), config.naming?.overridesPath ?? NAMING_DEFAULTS.overridesPath);
  try {
    const parsed = JSON.parse(readFileSync(path, "utf8"));
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return {};
    const entries = Object.entries(parsed).filter(([, value]) => typeof value === "string" && value.trim());
    if (entries.length) log.debug(`applied ${entries.length} custom node name(s) from ${path}`);
    return Object.fromEntries(entries);
  } catch {
    return {};
  }
}

const DURU_UNSAFE_KEYS = [
  "file",
  "pathfile",
  "plugin",
  "certificate",
  "keylog",
  "detour",
  "proxysettings",
  "sockopt",
  "dialerproxy",
  "routingmark",
  "bindinterface",
  "resolver",
  "sendthrough",
  "dialeroptions",
  "downloadsettings",
  "echconfigpath",
  "privatekey",
  "realitykey",
  "brutal",
  "packetaddr",
  "fragment",
  "addressresolver",
  "interface",
  "reuseaddr",
  "tlsfragment",
];
const DURU_TYPES = ["vless", "vmess", "trojan", "shadowsocks", "socks", "http", "wireguard"];
const DURU_DEFAULTS = {
  enabled: true,
  file: "duruConfs.json",
  metaFile: "duruConfs.meta.json",
  linksFile: "duruConfs.txt",
  maxNodes: 40,
  maxPerCountry: 4,
  minMbps: 0.4,
  tagPrefix: "Duru",
};

/**
 * Mirrors Duru VPN's import sanitizer (src/engine/proxy/import.rs safe_inner):
 * subscriptions with path/plugin/detour fields or `insecure: true` are rejected
 * per node, so the dedicated Duru feed must only contain nodes that pass.
 */
export function isDuruSafe(value, wireguard = false) {
  if (Array.isArray(value)) return value.every((item) => isDuruSafe(item, wireguard));
  if (value && typeof value === "object") {
    for (const [key, nested] of Object.entries(value)) {
      const normalized = key.toLowerCase().replace(/[-_]/g, "");
      if (DURU_UNSAFE_KEYS.some((unsafe) => normalized.includes(unsafe) && !(wireguard && unsafe === "privatekey"))) {
        return false;
      }
      if (normalized.includes("insecure") && nested !== false) return false;
      if (!isDuruSafe(nested, wireguard)) return false;
    }
  }
  return true;
}

/**
 * Curated, Duru-compatible subscription: only nodes whose real-delay and speed
 * measurements are fresh (i.e. actually carried traffic in this run), safe for
 * Duru's parser, outside domestic/sanctioned countries and capped per country.
 */
export function buildDuruSubscription(items, { config = {}, generatedAt = new Date().toISOString() } = {}) {
  const options = { ...DURU_DEFAULTS, ...(config.duru ?? {}) };
  if (options.enabled === false) return null;
  const domestic = new Set(config.geo?.domesticCountries ?? []);
  const blocked = new Set(config.geo?.blockedCountries ?? []);
  const minMbps = options.minMbps ?? config.speed?.minMbps ?? 0;
  const maxNodes = Math.max(1, options.maxNodes ?? 40);
  const maxPerCountry = Math.max(1, options.maxPerCountry ?? 4);
  const chosen = [];
  const perCountry = new Map();

  for (const item of items) {
    if (chosen.length >= maxNodes) break;
    const outbound = item.outbound;
    if (!DURU_TYPES.includes(outbound?.type)) continue;
    const entry = item.entry ?? {};
    if (entry.alive === false) continue;
    const delay = freshRealDelay(entry);
    const speed = freshSpeed(entry);
    // Only nodes that proved a real tunnel and a usable throughput right now.
    if (typeof delay !== "number" || typeof speed !== "number" || speed < minMbps) continue;
    const country = item.country ?? entry.country ?? "XX";
    if (domestic.has(country) || blocked.has(country)) continue;
    if (!isDuruSafe(outbound, outbound.type === "wireguard")) continue;
    const count = perCountry.get(country) ?? 0;
    if (count >= maxPerCountry) continue;
    perCountry.set(country, count + 1);
    chosen.push({ ...item, country });
  }

  const used = new Set();
  const prefix = options.tagPrefix ? `${options.tagPrefix}-` : "";
  const nodes = chosen.map((item, index) => {
    const baseTag = String(item.outbound.tag ?? item.entry.key ?? `node-${index + 1}`);
    let tag = `${prefix}${baseTag}`;
    let suffix = 2;
    while (used.has(tag)) tag = `${prefix}${baseTag}-${suffix++}`;
    used.add(tag);
    const outbound = { ...item.outbound, tag };
    const isEndpoint = item.kind === "endpoint" || outbound.type === "wireguard";
    const server = outbound.server ?? outbound.peers?.[0]?.address ?? outbound.peers?.[0]?.server ?? "";
    const port = outbound.server_port ?? outbound.peers?.[0]?.port ?? null;
    return {
      kind: isEndpoint ? "endpoint" : "outbound",
      outbound,
      meta: {
        tag,
        protocol: outbound.type,
        country: item.country,
        server,
        port,
        link: item.entry.link,
        realDelayMs: freshRealDelay(item.entry),
        jitterMs: item.entry.realDelay?.jitterMs ?? null,
        reliability: item.entry.realDelay?.reliability ?? null,
        speedMbps: freshSpeed(item.entry),
        testedAt: item.entry.realDelay?.at ?? null,
        source: item.entry.source?.post || null,
      },
    };
  });

  const outboundNodes = nodes.filter((node) => node.kind !== "endpoint");
  const endpointNodes = nodes.filter((node) => node.kind === "endpoint");
  const ordered = [...outboundNodes, ...endpointNodes];
  return {
    file: options.file,
    metaFile: options.metaFile,
    linksFile: options.linksFile,
    outbounds: outboundNodes.map((node) => node.outbound),
    endpoints: endpointNodes.map((node) => node.outbound),
    links: ordered.map((node) => node.meta.link).filter(Boolean),
    meta: {
      generatedAt,
      profileName: options.tagPrefix ? `${options.tagPrefix}VPN` : "duru",
      count: ordered.length,
      nodes: ordered.map((node) => node.meta),
    },
  };
}

export function writeOutputs(config, entries) {
  const profileName = config.profileName || "proxy";
  const naming = { ...NAMING_DEFAULTS, ...(config.naming ?? {}) };
  const overrides = loadNameOverrides(config);
  const buildOptions = {
    profileName,
    naming,
    overrides,
    minMbps: config.speed?.minMbps ?? 0,
  };
  let build = buildOutbounds(entries, buildOptions);
  const testable = entries.filter((entry) => entry.alive !== false && freshRealDelay(entry) !== null).length;
  if (build.tooSlow && testable >= 10 && build.items.length < Math.max(5, testable * 0.1)) {
    // A broken measurement run or an over-tight floor must not gut the profile:
    // keep the slow-but-working nodes for this run and let the next one decide.
    log.warn(
      `speed floor ${config.speed?.minMbps ?? 0} Mbps dropped ${build.tooSlow} node(s) and left ${build.items.length}; keeping every working node this run`
    );
    build = buildOutbounds(entries, { ...buildOptions, minMbps: 0 });
  }
  const { items, outbounds, endpoints, skipped, unreachable, realDelayFailed, tooSlow, duplicates, used } = build;
  if (duplicates) {
    log.info(`deduplicated ${duplicates} repeated config(s): the same node was published under several tags`);
  }
  if (!outbounds.length && !endpoints.length) {
    throw new Error("no usable outbounds were produced; keeping previous dist files");
  }

  const domestic = new Set(config.geo?.domesticCountries ?? []);
  const blocked = new Set(config.geo?.blockedCountries ?? []);
  const allowed = (item) => !domestic.has(item.country) && !blocked.has(item.country);

  // `auto` is the default group: everything that is not a sanctioned/domestic exit.
  // Unknown-country nodes stay in `auto` (speed) but not in `gemini` (correctness).
  const verified = items.filter((item) => allowed(item) && qualityOf(item.entry).tier < 3);
  const pool = naming.order === "quality" && verified.length ? verified : items.filter(allowed);
  const autoTags = pool.map((item) => item.outbound.tag);
  const geminiTags = items
    .filter((item) => item.country && allowed(item))
    .map((item) => item.outbound.tag);
  const fastFloor = config.speed?.fastMbps ?? 3;
  const fastTags = pool
    .filter((item) => typeof freshSpeed(item.entry) === "number" && freshSpeed(item.entry) >= fastFloor)
    .filter((item) => naming.order !== "quality" || freshRealDelay(item.entry) === undefined ||
        ((item.entry.realDelay.reliability ?? 1) >= 0.8 && (item.entry.realDelay.jitterMs ?? 0) <= 500))
    .map((item) => item.outbound.tag);

  const singbox = buildSingboxConfig(outbounds, {
    profileName,
    autoTags,
    fastTags,
    geminiTags,
    aiDomains: config.geo?.aiDomains ?? [],
    endpoints,
  });
  const problems = validateSingboxConfig(singbox);
  if (problems.length) throw new Error(`generated sing-box config is invalid: ${problems.slice(0, 5).join("; ")}`);

  // The link list and the sing-box profile must describe the same set of nodes.
  const links = used.map((entry) => entry.link);
  const files = config.files;
  const generatedAt = new Date().toISOString();
  const subUrlBase = config.subUrlBase || "";
  const duru = buildDuruSubscription(items, { config, generatedAt });
  const duruUrl = subUrlBase && duru && duru.meta.count
    ? `${subUrlBase}/${config.outputDir}/${duru.file}`
    : null;

  const stats = {
    generatedAt,
    channel: `https://t.me/${config.channel}`,
    channels: config.channels ?? [config.channel],
    profileName,
    naming: { scheme: naming.scheme, order: naming.order, customNames: Object.keys(overrides).length },
    totalOutbounds: outbounds.length + endpoints.length,
    totalEndpoints: endpoints.length,
    byProtocol: countBy([...outbounds, ...endpoints], "type"),
    byCountry: countBy(items.filter((item) => item.country), "country"),
    bySource: countBy(items.map((item) => ({ source: item.entry.source?.channel || "unattributed" })), "source"),
    geminiGroup: geminiTags.length,
    fastGroup: fastTags.length,
    fastFloorMbps: fastFloor,
    autoGroup: autoTags.length || outbounds.length + endpoints.length,
    skipped: skipped.length,
    skippedReasons: countBy(skipped.map((item) => ({ reason: item.reason })), "reason"),
    unreachable,
    realDelayFailed,
    duplicates,
    tooSlow,
    probedAlive: entries.filter((entry) => entry.alive === true).length,
    probedDead: entries.filter((entry) => entry.alive === false).length,
    realDelayPassed: entries.filter((entry) => typeof freshRealDelay(entry) === "number").length,
    verifiedTunnels: verified.length,
    medianJitterMs: median(items.filter((i) => Number.isFinite(freshRealDelay(i.entry)))
      .map((i) => i.entry.realDelay.jitterMs).filter(Number.isFinite)),
    realDelayFailedTotal: entries.filter((entry) => freshRealDelay(entry) === null).length,
    speedMeasured: items.filter((item) => typeof freshSpeed(item.entry) === "number").length,
    speedMedianMbps: median(items.map((item) => freshSpeed(item.entry)).filter((value) => typeof value === "number")),
    oldestEntry: entries.length ? entries[entries.length - 1].addedAt : null,
    newestEntry: entries.length ? entries[0].addedAt : null,
    files,
    ...(duru
      ? {
          duru: {
            count: duru.meta.count,
            outbounds: duru.outbounds.length,
            endpoints: duru.endpoints.length,
            url: duruUrl,
          },
        }
      : {}),
    urls: subUrlBase
      ? {
          singbox: `${subUrlBase}/${config.outputDir}/${files.singbox}`,
          subscription: `${subUrlBase}/${config.outputDir}/${files.subscription}`,
          links: `${subUrlBase}/${config.outputDir}/${files.links}`,
          ...(duruUrl ? { duru: duruUrl } : {}),
        }
      : null,
  };

  mkdirSync(config.outputPath, { recursive: true });
  const singboxJson = `${JSON.stringify(singbox, null, 2)}\n`;
  writeFileSync(join(config.outputPath, files.singbox), singboxJson, "utf8");
  if (files.singbox !== "singbox.json") {
    // Keep the very first published URL working for anyone who already added it.
    writeFileSync(join(config.outputPath, "singbox.json"), singboxJson, "utf8");
  }
  const base64Links = `${encodeBase64(links.join("\n"))}\n`;
  writeFileSync(join(config.outputPath, files.subscription), base64Links, "utf8");
  if (files.subscription !== "subscription.txt") {
    writeFileSync(join(config.outputPath, "subscription.txt"), base64Links, "utf8");
  }
  writeFileSync(join(config.outputPath, files.links), `${links.join("\n")}\n`, "utf8");
  writeFileSync(join(config.outputPath, "stats.json"), `${JSON.stringify(stats, null, 2)}\n`, "utf8");

  if (duru && duru.meta.count) {
    const duruProfile = {
      outbounds: duru.outbounds,
      ...(duru.endpoints.length ? { endpoints: duru.endpoints } : {}),
    };
    writeFileSync(join(config.outputPath, duru.file), `${JSON.stringify(duruProfile, null, 2)}\n`, "utf8");
    writeFileSync(join(config.outputPath, duru.linksFile), `${encodeBase64(duru.links.join("\n"))}\n`, "utf8");
    writeFileSync(join(config.outputPath, duru.metaFile), `${JSON.stringify(duru.meta, null, 2)}\n`, "utf8");
    log.info(`Duru exclusive subscription: ${duru.meta.count} freshly tested node(s) -> ${duru.file}`);
  } else if (duru) {
    log.warn("no freshly tested Duru-compatible nodes; keeping previous Duru subscription files");
  }

  if (skipped.length) {
    log.debug(`skipped ${skipped.length} links (${JSON.stringify(stats.skippedReasons)})`);
  }
  return stats;
}
