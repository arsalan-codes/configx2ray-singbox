import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { encodeBase64, log } from "./util.mjs";
import { linkToSingboxOutbound, SUPPORTED_PROTOCOLS } from "./parse-link.mjs";

const RESERVED_TAGS = new Set(["proxy", "auto", "direct", "block", "dns-out", "tun-in", "mixed-in"]);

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
    tag = `${base.slice(0, 55)} #${index}`;
    index++;
  }
  used.add(tag);
  return tag;
}

/**
 * Turn stored share links into sing-box outbounds.
 * Tags come from the server address (the channel's own remarks are just
 * "@ConfigX2ray🌐12" noise), with the port appended only when ambiguous.
 */
export function buildOutbounds(entries) {
  const parsed = [];
  const skipped = [];
  let unreachable = 0;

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
    try {
      const result = linkToSingboxOutbound(entry.link);
      parsed.push({ entry, outbound: result.outbound, name: entry.name || result.name || "" });
    } catch (error) {
      skipped.push({ reason: error.message, link: entry.link });
    }
  }

  const serverCount = new Map();
  for (const item of parsed) {
    const server = item.outbound.server;
    serverCount.set(server, (serverCount.get(server) ?? 0) + 1);
  }

  const used = new Set(RESERVED_TAGS);
  const outbounds = [];
  for (const item of parsed) {
    const { outbound } = item;
    const server = outbound.server;
    const base = (serverCount.get(server) ?? 0) > 1 ? `${server}:${outbound.server_port}` : server;
    const tag = uniqueTag(cleanTag(base, `${item.entry.proto}-${item.entry.key}`), used);
    outbounds.push({ ...outbound, tag });
  }

  return { outbounds, skipped, unreachable, used: parsed.map((item) => item.entry) };
}

export function buildSingboxConfig(outbounds) {
  const tags = outbounds.map((outbound) => outbound.tag);
  return {
    log: { level: "warn", timestamp: true },
    dns: {
      servers: [
        {
          tag: "dns-remote",
          type: "https",
          server: "1.1.1.1",
          domain_resolver: "dns-local",
          strategy: "prefer_ipv4",
          detour: "proxy",
        },
        { tag: "dns-local", type: "local" },
      ],
      final: "dns-remote",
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
    outbounds: [
      { type: "selector", tag: "proxy", outbounds: ["auto", ...tags], default: "auto" },
      {
        type: "urltest",
        tag: "auto",
        outbounds: tags,
        url: "https://cp.cloudflare.com/generate_204",
        interval: "5m",
        tolerance: 50,
      },
      ...outbounds,
      { type: "direct", tag: "direct" },
    ],
    route: {
      rules: [
        { action: "sniff" },
        { protocol: "dns", action: "hijack-dns" },
        { ip_is_private: true, outbound: "direct" },
      ],
      final: "proxy",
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
};

export function validateSingboxConfig(config) {
  const problems = [];
  if (!Array.isArray(config.outbounds) || config.outbounds.length < 3) problems.push("config has no outbounds");

  const tags = new Set();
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

export function writeOutputs(config, entries) {
  const { outbounds, skipped, unreachable, used } = buildOutbounds(entries);
  if (!outbounds.length) throw new Error("no usable outbounds were produced; keeping previous dist files");

  const singbox = buildSingboxConfig(outbounds);
  const problems = validateSingboxConfig(singbox);
  if (problems.length) throw new Error(`generated sing-box config is invalid: ${problems.slice(0, 5).join("; ")}`);

  // The link list and the sing-box profile must describe the same set of nodes.
  const links = used.map((entry) => entry.link);
  const subUrlBase = config.subUrlBase || "";
  const generatedAt = new Date().toISOString();

  const stats = {
    generatedAt,
    channel: `https://t.me/${config.channel}`,
    totalOutbounds: outbounds.length,
    byProtocol: countBy(outbounds, "type"),
    skipped: skipped.length,
    skippedReasons: countBy(skipped.map((item) => ({ reason: item.reason })), "reason"),
    unreachable: unreachable,
    probedAlive: entries.filter((entry) => entry.alive === true).length,
    probedDead: entries.filter((entry) => entry.alive === false).length,
    oldestEntry: entries.length ? entries[entries.length - 1].addedAt : null,
    newestEntry: entries.length ? entries[0].addedAt : null,
    files: {
      singbox: "singbox.json",
      links: "links.txt",
      subscription: "subscription.txt",
    },
    urls: subUrlBase
      ? {
          singbox: `${subUrlBase}/${config.outputDir}/singbox.json`,
          subscription: `${subUrlBase}/${config.outputDir}/subscription.txt`,
          links: `${subUrlBase}/${config.outputDir}/links.txt`,
        }
      : null,
  };

  mkdirSync(config.outputPath, { recursive: true });
  writeFileSync(join(config.outputPath, "singbox.json"), `${JSON.stringify(singbox, null, 2)}\n`, "utf8");
  writeFileSync(join(config.outputPath, "links.txt"), `${links.join("\n")}\n`, "utf8");
  writeFileSync(join(config.outputPath, "subscription.txt"), `${encodeBase64(links.join("\n"))}\n`, "utf8");
  writeFileSync(join(config.outputPath, "stats.json"), `${JSON.stringify(stats, null, 2)}\n`, "utf8");

  if (skipped.length) {
    log.debug(`skipped ${skipped.length} links (${JSON.stringify(stats.skippedReasons)})`);
  }
  return stats;
}
