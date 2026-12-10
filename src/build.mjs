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
  if (Date.now() - Date.parse(value.at) > REAL_DELAY_TTL_MS) return undefined;
  return value.ms;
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

function orderParsed(parsed, order) {
  const copy = [...parsed];
  const delayOf = (item) =>
    freshRealDelay(item.entry) ?? item.entry.latencyMs ?? Number.MAX_SAFE_INTEGER;
  if (order === "latency") {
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
 * Turn stored share links into sing-box outbounds.
 * The channel's own remarks are just "@ConfigX2ray🌐12" noise, so names are
 * generated from the server's country and address.
 */
export function buildOutbounds(entries, { profileName = "proxy", naming = {}, overrides = {} } = {}) {
  const parsed = [];
  const skipped = [];
  let unreachable = 0;
  let realDelayFailed = 0;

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
    try {
      const result = linkToSingboxOutbound(entry.link);
      parsed.push({ entry, outbound: result.outbound, kind: result.kind, server: result.server });
    } catch (error) {
      skipped.push({ reason: error.message, link: entry.link });
    }
  }

  const items = nameItems(parsed, { naming, overrides, profileName });

  return {
    items,
    outbounds: items.filter((item) => item.kind !== "endpoint").map((item) => item.outbound),
    endpoints: items.filter((item) => item.kind === "endpoint").map((item) => item.outbound),
    skipped,
    unreachable,
    realDelayFailed,
    used: parsed.map((i) => i.entry),
  };
}

export function buildSingboxConfig(outbounds, options = {}) {
  const {
    profileName = "proxy",
    autoTags = null,
    geminiTags = [],
    aiDomains = [],
    endpoints = [],
  } = options;

  const allTags = [...outbounds.map((outbound) => outbound.tag), ...endpoints.map((endpoint) => endpoint.tag)];
  const auto = Array.isArray(autoTags) && autoTags.length ? autoTags : allTags;
  const gemini = geminiTags.length ? geminiTags : [];

  const groupOutbounds = ["auto"];
  if (gemini.length) groupOutbounds.push("gemini");
  groupOutbounds.push(...allTags);

  const groups = [
    { type: "selector", tag: profileName, outbounds: groupOutbounds, default: "auto" },
    {
      type: "urltest",
      tag: "auto",
      outbounds: auto,
      url: "https://cp.cloudflare.com/generate_204",
      interval: "5m",
      tolerance: 50,
    },
  ];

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
        { tag: "dns-remote", type: "https", server: "1.1.1.1", detour: "proxy" },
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
    experimental: { cache_file: { enabled: true } },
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

  return problems;
}

function countBy(items, key) {
  return items.reduce((acc, item) => {
    const value = item[key] ?? "unknown";
    acc[value] = (acc[value] || 0) + 1;
    return acc;
  }, {});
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

export function writeOutputs(config, entries) {
  const profileName = config.profileName || "proxy";
  const naming = { ...NAMING_DEFAULTS, ...(config.naming ?? {}) };
  const overrides = loadNameOverrides(config);
  const { items, outbounds, endpoints, skipped, unreachable, realDelayFailed, used } = buildOutbounds(entries, {
    profileName,
    naming,
    overrides,
  });
  if (!outbounds.length && !endpoints.length) {
    throw new Error("no usable outbounds were produced; keeping previous dist files");
  }

  const domestic = new Set(config.geo?.domesticCountries ?? []);
  const blocked = new Set(config.geo?.blockedCountries ?? []);

  // `auto` is the default group: everything that is not a sanctioned/domestic exit.
  // Unknown-country nodes stay in `auto` (speed) but not in `gemini` (correctness).
  const autoTags = items
    .filter((item) => !domestic.has(item.country) && !blocked.has(item.country))
    .map((item) => item.outbound.tag);
  const geminiTags = items
    .filter((item) => item.country && !domestic.has(item.country) && !blocked.has(item.country))
    .map((item) => item.outbound.tag);

  const singbox = buildSingboxConfig(outbounds, {
    profileName,
    autoTags,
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
    autoGroup: autoTags.length || outbounds.length + endpoints.length,
    skipped: skipped.length,
    skippedReasons: countBy(skipped.map((item) => ({ reason: item.reason })), "reason"),
    unreachable,
    realDelayFailed,
    probedAlive: entries.filter((entry) => entry.alive === true).length,
    probedDead: entries.filter((entry) => entry.alive === false).length,
    realDelayPassed: entries.filter((entry) => typeof freshRealDelay(entry) === "number").length,
    realDelayFailedTotal: entries.filter((entry) => freshRealDelay(entry) === null).length,
    oldestEntry: entries.length ? entries[entries.length - 1].addedAt : null,
    newestEntry: entries.length ? entries[0].addedAt : null,
    files,
    urls: subUrlBase
      ? {
          singbox: `${subUrlBase}/${config.outputDir}/${files.singbox}`,
          subscription: `${subUrlBase}/${config.outputDir}/${files.subscription}`,
          links: `${subUrlBase}/${config.outputDir}/${files.links}`,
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

  if (skipped.length) {
    log.debug(`skipped ${skipped.length} links (${JSON.stringify(stats.skippedReasons)})`);
  }
  return stats;
}
