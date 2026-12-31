import assert from "node:assert/strict";
import { test } from "node:test";
import { decodeEntities, extractShareLinks } from "../src/source.mjs";
import {
  buildDuruSubscription,
  buildOutbounds,
  buildSingboxConfig,
  freshSpeed,
  isDuruSafe,
  validateSingboxConfig,
} from "../src/build.mjs";
import { applySpeed } from "../src/speed.mjs";
import { linkKey, pruneStore } from "../src/store.mjs";

test("decodeEntities handles telegram html", () => {
  assert.equal(decodeEntities("a &amp; b &lt;c&gt; &#39;d&#39; &quot;e&quot;"), "a & b <c> 'd' \"e\"");
});

test("extractShareLinks dedupes and trims punctuation", () => {
  const text = [
    "vless://11111111-2222-3333-4444-555555555555@198.51.100.9:443?type=tcp#a,",
    "trojan://secret@198.51.100.4:443?sni=t.example.com#b",
    "vless://11111111-2222-3333-4444-555555555555@198.51.100.9:443?type=tcp#a",
  ].join("\n");
  const links = extractShareLinks(text);
  assert.equal(links.length, 2);
  assert.ok(links[0].endsWith("#a"));
});

test("linkKey ignores the remark fragment", () => {
  assert.equal(linkKey("vless://u@h:1?a=b#one"), linkKey("vless://u@h:1?a=b#two"));
});

test("buildOutbounds skips unsupported links but keeps the rest", () => {
  const entries = [
    {
      key: "k1",
      link: "vless://11111111-2222-3333-4444-555555555555@198.51.100.9:443?type=tcp&security=tls&sni=a.com#proxy",
      proto: "vless",
      name: "a-node",
      addedAt: new Date().toISOString(),
    },
    {
      key: "k2",
      link: "hysteria2://x@198.51.100.10:443#hy",
      proto: "hysteria2",
      name: "hy-node",
      addedAt: new Date().toISOString(),
    },
  ];
  const { outbounds, skipped } = buildOutbounds(entries, { naming: { scheme: "country-server" } });
  assert.equal(outbounds.length, 1);
  assert.equal(skipped.length, 1);
  // tags are server addresses so a reserved tag like "proxy" is never taken
  assert.equal(outbounds[0].tag, "198.51.100.9");
});

test("generated sing-box config passes validation", () => {
  const entries = [
    {
      key: "k1",
      link: "vless://11111111-2222-3333-4444-555555555555@198.51.100.9:443?type=ws&security=tls&sni=a.com&path=%2Fws#node-1",
      proto: "vless",
      name: "node-1",
      addedAt: new Date().toISOString(),
    },
    {
      key: "k2",
      link: "trojan://secret@198.51.100.4:443?sni=t.example.com#node-1",
      proto: "trojan",
      name: "node-1",
      addedAt: new Date().toISOString(),
    },
  ];
  const { outbounds } = buildOutbounds(entries, { naming: { scheme: "country-server" } });
  assert.equal(outbounds.length, 2);
  assert.notEqual(outbounds[0].tag, outbounds[1].tag);

  const config = buildSingboxConfig(outbounds);
  assert.deepEqual(validateSingboxConfig(config), []);
  assert.equal(config.route.final, "proxy");
  assert.deepEqual(
    [...config.outbounds[0].outbounds].sort(),
    ["198.51.100.4", "198.51.100.9", "auto"].sort()
  );
});

test("duplicate servers stay unique with a numeric suffix", () => {
  const base = {
    proto: "vless",
    name: "@ConfigX2ray1",
    addedAt: new Date().toISOString(),
  };
  const entries = [
    { ...base, key: "a", link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.5:443?security=tls&sni=x.com#a" },
    { ...base, key: "b", link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.5:8443?security=tls&sni=x.com#b" },
  ];
  const { outbounds } = buildOutbounds(entries, { naming: { scheme: "country-server" } });
  assert.deepEqual(
    outbounds.map((o) => o.tag),
    ["203.0.113.5", "203.0.113.5 #2"]
  );
});

test("identical nodes published under several tags collapse to one", () => {
  const link = "vless://11111111-2222-3333-4444-555555555555@203.0.113.5:443?security=tls&sni=x.com";
  const base = { proto: "vless", addedAt: new Date().toISOString() };
  const entries = [
    { ...base, key: "a1", country: "US", link: `${link}#one`, speed: { mbps: 2, at: new Date().toISOString() } },
    { ...base, key: "a2", country: "US", link: `${link}#two`, speed: { mbps: 12, at: new Date().toISOString() } },
    { ...base, key: "a3", country: "US", link: `${link}#three` },
    { ...base, key: "b1", country: "US", link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.5:443?security=tls&sni=x.com&type=ws&path=%2Fws#other" },
  ];
  const { items, outbounds, duplicates } = buildOutbounds(entries, { naming: { scheme: "country-index", order: "speed" } });

  assert.equal(duplicates, 2);
  assert.equal(outbounds.length, 2, "a different transport path is a different node");
  assert.equal(items.length, 2);
  // The fastest copy is the one that survives.
  assert.equal(freshSpeed(items[0].entry), 12);
});

test("profile name, auto group and gemini group follow the country data", () => {
  const base = { proto: "vless", addedAt: new Date().toISOString() };
  const entries = [
    { ...base, key: "ir", country: "IR", link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#ir" },
    { ...base, key: "ru", country: "RU", link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.2:443?security=tls&sni=a.com#ru" },
    { ...base, key: "de", country: "DE", link: "vless://11111111-2222-3333-4444-777777777777@203.0.113.3:443?security=tls&sni=a.com#de" },
  ];
  const { items, outbounds } = buildOutbounds(entries, {
    profileName: "arsalanConfs",
    naming: { scheme: "country-server", order: "country" },
  });
  assert.deepEqual(
    items.map((item) => item.outbound.tag),
    ["DE 203.0.113.3", "IR 203.0.113.1", "RU 203.0.113.2"]
  );

  const autoTags = items.filter((item) => item.country !== "IR").map((item) => item.outbound.tag);
  const geminiTags = items.filter((item) => !["IR", "RU"].includes(item.country)).map((item) => item.outbound.tag);
  const config = buildSingboxConfig(outbounds, {
    profileName: "arsalanConfs",
    autoTags,
    geminiTags,
    aiDomains: ["google.com", "gemini.google.com"],
  });

  assert.equal(config.outbounds[0].tag, "arsalanConfs");
  assert.equal(config.outbounds[0].default, "auto");
  assert.deepEqual(config.outbounds[0].outbounds.slice(0, 2), ["auto", "gemini"]);
  const auto = config.outbounds.find((outbound) => outbound.tag === "auto");
  assert.deepEqual(auto.outbounds, ["DE 203.0.113.3", "RU 203.0.113.2"]);
  const gemini = config.outbounds.find((outbound) => outbound.tag === "gemini");
  assert.deepEqual(gemini.outbounds, ["DE 203.0.113.3"]);
  assert.equal(config.route.final, "arsalanConfs");
  const rule = config.route.rules.find((item) => item.outbound === "gemini");
  assert.deepEqual(rule.domain_suffix, ["google.com", "gemini.google.com"]);
  assert.deepEqual(validateSingboxConfig(config), []);
});

test("country-index naming numbers nodes per country, fastest first", () => {
  const entries = [
    { key: "a", proto: "vless", country: "US", latencyMs: 50, addedAt: new Date().toISOString(), link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#a" },
    { key: "b", proto: "vless", country: "US", latencyMs: 10, addedAt: new Date().toISOString(), link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.2:443?security=tls&sni=a.com#b" },
    { key: "c", proto: "vless", country: "DE", latencyMs: 80, addedAt: new Date().toISOString(), link: "vless://11111111-2222-3333-4444-777777777777@203.0.113.3:443?security=tls&sni=a.com#c" },
  ];
  const { outbounds } = buildOutbounds(entries, { naming: { scheme: "country-index", order: "latency", pad: 2 } });
  assert.deepEqual(
    outbounds.map((o) => o.tag),
    ["US-01", "US-02", "DE-01"]
  );
});

test("index naming prefixes a global counter and custom names win", () => {
  const entries = [
    { key: "a", proto: "vless", country: "US", addedAt: new Date().toISOString(), link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#a" },
    { key: "b", proto: "vless", country: "DE", addedAt: new Date().toISOString(), link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.2:443?security=tls&sni=a.com#b" },
  ];
  const plain = buildOutbounds(entries, { naming: { scheme: "index", prefix: "arsalanConfs", pad: 3, order: "country" } });
  assert.deepEqual(
    plain.outbounds.map((o) => o.tag),
    ["arsalanConfs-001", "arsalanConfs-002"]
  );

  const renamed = buildOutbounds(entries, {
    naming: { scheme: "index", prefix: "arsalanConfs", order: "country" },
    overrides: { "203.0.113.2": "Fast Germany" },
  });
  assert.deepEqual(
    renamed.outbounds.map((o) => o.tag),
    ["Fast Germany", "arsalanConfs-01"]
  );
});

test("no gemini group is added when every node sits in a blocked country", () => {
  const entries = [
    {
      key: "ir",
      proto: "vless",
      country: "IR",
      addedAt: new Date().toISOString(),
      link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#ir",
    },
  ];
  const { outbounds } = buildOutbounds(entries);
  const config = buildSingboxConfig(outbounds, { profileName: "arsalanConfs", geminiTags: [], aiDomains: ["google.com"] });
  assert.equal(config.outbounds.some((outbound) => outbound.tag === "gemini"), false);
  assert.equal(config.route.rules.some((rule) => rule.outbound === "gemini"), false);
  assert.deepEqual(validateSingboxConfig(config), []);
});

test("wireguard entries go to endpoints, not outbounds", () => {
  const entries = [
    {
      key: "wg1",
      proto: "wireguard",
      country: "US",
      addedAt: new Date().toISOString(),
      link: "wireguard://GLIMer1bRADjXlqKuQt90pZZyK9DqweD8VroNx3iYUg%3D@162.159.192.8:4500?address=172.16.0.2%2F32&reserved=37%2C124%2C254&publickey=bmXOC%2BF1FxEMF9dyiK2H5%2F1SUtzH0JuVo51h2wPfgyo%3D&mtu=1280#wg",
    },
    {
      key: "v1",
      proto: "vless",
      country: "US",
      addedAt: new Date().toISOString(),
      link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#v",
    },
  ];
  const { items, outbounds, endpoints } = buildOutbounds(entries, { naming: { scheme: "country-index" } });
  assert.equal(outbounds.length, 1);
  assert.equal(endpoints.length, 1);
  assert.equal(items.filter((item) => item.kind === "endpoint").length, 1);

  const config = buildSingboxConfig(outbounds, { profileName: "arsalanConfs", endpoints });
  assert.equal(config.endpoints.length, 1);
  assert.equal(config.endpoints[0].type, "wireguard");
  assert.ok(config.outbounds[0].outbounds.includes(config.endpoints[0].tag));
  assert.deepEqual(validateSingboxConfig(config), []);
});

test("measured-but-slow nodes are dropped only when a floor is set", () => {
  const now = new Date().toISOString();
  const base = { proto: "vless", country: "US", addedAt: now };
  const entries = [
    { ...base, key: "fast", speed: { mbps: 8, at: now }, link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#fast" },
    { ...base, key: "slow", speed: { mbps: 0.2, at: now }, link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.2:443?security=tls&sni=a.com#slow" },
    { ...base, key: "broken", speed: { mbps: null, at: now }, link: "vless://11111111-2222-3333-4444-777777777777@203.0.113.3:443?security=tls&sni=a.com#broken" },
  ];

  // A failed measurement always drops the node; the Mbps floor is optional.
  const defaultBuild = buildOutbounds(entries, { naming: { scheme: "country-index" } });
  assert.equal(defaultBuild.outbounds.length, 2);
  assert.equal(defaultBuild.tooSlow, 1);

  const floored = buildOutbounds(entries, { naming: { scheme: "country-index" }, minMbps: 0.4 });
  assert.deepEqual(floored.outbounds.map((outbound) => outbound.tag), ["US-01"]);
  assert.equal(floored.tooSlow, 2);
});

test("freshSpeed expires old measurements but remembers failures", () => {
  const now = Date.now();
  const recent = new Date(now).toISOString();
  const stale = new Date(now - 7 * 60 * 60 * 1000).toISOString();
  assert.equal(freshSpeed({ speed: { mbps: 5, at: recent } }), 5);
  assert.equal(freshSpeed({ speed: { mbps: 5, at: stale } }), undefined);
  assert.equal(freshSpeed({ speed: { mbps: null, at: recent } }), null);
  assert.equal(freshSpeed({}), undefined);
});

test("applySpeed stores throughput and refuses to trust a failed run", () => {
  const startedAt = new Date().toISOString();
  const entries = [{ key: "a" }, { key: "b" }, { key: "c" }];
  const applied = applySpeed(
    entries,
    { results: new Map([["a", 9.5], ["b", null], ["c", 0.1]]), startedAt },
    { minMbps: 0.4, minPassRate: 0.1 }
  );
  assert.equal(applied.applied, true);
  assert.equal(applied.passed, 1);
  assert.equal(applied.failed, 2);
  assert.deepEqual(entries[0].speed, { mbps: 9.5, at: startedAt });
  assert.equal(entries[1].speed.mbps, null);

  const floor = applySpeed([{ key: "x" }], { results: new Map([["x", null]]), startedAt }, { minPassRate: 0.1 });
  assert.equal(floor.applied, false);
});

test("speed ordering puts the fastest country and node first", () => {
  const now = new Date().toISOString();
  const base = { proto: "vless", addedAt: now };
  const entries = [
    { ...base, key: "us-slow", country: "US", speed: { mbps: 2, at: now }, link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#a" },
    { ...base, key: "de-fast", country: "DE", speed: { mbps: 8, at: now }, link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.2:443?security=tls&sni=a.com#b" },
    { ...base, key: "us-fast", country: "US", speed: { mbps: 5, at: now }, link: "vless://11111111-2222-3333-4444-777777777777@203.0.113.3:443?security=tls&sni=a.com#c" },
  ];
  const { outbounds } = buildOutbounds(entries, { naming: { scheme: "country-index", order: "speed" } });
  assert.deepEqual(outbounds.map((outbound) => outbound.tag), ["DE-01", "US-01", "US-02"]);
});

test("the fast group only appears when it has members", () => {
  const entries = [
    { key: "a", proto: "vless", country: "US", addedAt: new Date().toISOString(), link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#a" },
    { key: "b", proto: "vless", country: "DE", addedAt: new Date().toISOString(), link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.2:443?security=tls&sni=a.com#b" },
  ];
  const { outbounds } = buildOutbounds(entries, { naming: { scheme: "country-index", order: "country" } });
  const config = buildSingboxConfig(outbounds, { profileName: "arsalanConfs", fastTags: ["US-01"] });
  assert.deepEqual(config.outbounds[0].outbounds.slice(0, 2), ["auto", "fast"]);
  assert.equal(config.outbounds[0].default, "fast");
  const fast = config.outbounds.find((outbound) => outbound.tag === "fast");
  assert.deepEqual(fast.outbounds, ["US-01"]);
  assert.deepEqual(validateSingboxConfig(config), []);
});

test("dns and route references point at real outbounds", () => {
  const entries = [
    { key: "a", proto: "vless", country: "US", addedAt: new Date().toISOString(), link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.1:443?security=tls&sni=a.com#a" },
  ];
  const { outbounds } = buildOutbounds(entries, { naming: { scheme: "country-index" } });
  const config = buildSingboxConfig(outbounds, { profileName: "arsalanConfs" });

  assert.equal(config.dns.servers.find((server) => server.tag === "dns-remote").detour, "arsalanConfs");
  assert.equal(config.experimental.clash_api.external_controller, "127.0.0.1:9090");
  assert.deepEqual(validateSingboxConfig(config), []);

  config.dns.servers[0].detour = "proxy";
  assert.match(validateSingboxConfig(config).join("\n"), /unknown detour proxy/);

  config.dns.servers[0].detour = undefined;
  config.route.final = "gone";
  assert.match(validateSingboxConfig(config).join("\n"), /route final: unknown outbound gone/);
});

test("isDuruSafe mirrors Duru's import sanitizer", () => {
  assert.equal(isDuruSafe({ type: "vless", server: "a.com", tls: { enabled: true, insecure: false } }), true);
  assert.equal(isDuruSafe({ type: "vless", server: "a.com", tls: { enabled: true, insecure: true } }), false);
  assert.equal(isDuruSafe({ type: "shadowsocks", plugin: "obfs-local" }), false);
  assert.equal(isDuruSafe({ type: "vless", detour: "other" }), false);
  const wg = { type: "wireguard", private_key: "k", peers: [{ address: "1.2.3.4" }] };
  assert.equal(isDuruSafe(wg, true), true);
  assert.equal(isDuruSafe(wg, false), false);
});

test("buildDuruSubscription keeps only fresh, safe, allowed nodes with caps", () => {
  const now = new Date().toISOString();
  const measured = { realDelay: { ms: 180, at: now, jitterMs: 12, reliability: 1 }, speed: { mbps: 8, at: now } };
  const base = { proto: "vless", addedAt: now, ...measured };
  const entries = [
    {
      ...base,
      key: "us-ok",
      country: "US",
      link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.5:443?security=tls&sni=x.com#us",
    },
    {
      ...base,
      key: "de-ok",
      proto: "ss",
      country: "DE",
      link: `ss://${Buffer.from("aes-256-gcm:pw").toString("base64")}@203.0.113.6:8388#de`,
    },
    {
      ...base,
      key: "de-insecure",
      country: "DE",
      link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.7:443?security=tls&sni=x.com&allowInsecure=1#de2",
    },
    {
      ...base,
      key: "ir-blocked",
      country: "IR",
      link: "vless://11111111-2222-3333-4444-777777777777@203.0.113.8:443?security=tls&sni=x.com#ir",
    },
    {
      ...base,
      key: "us-no-speed",
      country: "US",
      link: "vless://11111111-2222-3333-4444-888888888888@203.0.113.9:443?security=tls&sni=x.com#slow",
      speed: undefined,
    },
    {
      ...base,
      key: "us-ok2",
      country: "US",
      link: "vless://11111111-2222-3333-4444-999999999999@203.0.113.10:443?security=tls&sni=x.com#us2",
    },
  ];
  const { items } = buildOutbounds(entries, { naming: { scheme: "country-index", order: "quality" } });
  const duru = buildDuruSubscription(items, {
    config: {
      geo: { domesticCountries: ["IR"], blockedCountries: ["RU"] },
      duru: { maxNodes: 4, maxPerCountry: 1, minMbps: 0.4, tagPrefix: "Duru" },
    },
  });
  assert.equal(duru.meta.count, 2);
  assert.equal(duru.outbounds.length, 2);
  assert.equal(duru.endpoints.length, 0);
  assert.ok(duru.outbounds.every((out) => out.tag.startsWith("Duru-")));
  assert.deepEqual(new Set(duru.outbounds.map((out) => out.type)), new Set(["vless", "shadowsocks"]));
  assert.ok(duru.outbounds.every((out) => isDuruSafe(out)));
  assert.equal(duru.links.length, 2);
  assert.ok(duru.meta.nodes.every((node) => typeof node.realDelayMs === "number" && node.source === null));

  const stale = buildDuruSubscription(items, {
    config: {
      geo: { domesticCountries: ["IR"], blockedCountries: ["RU"] },
      duru: { minMbps: 50 },
    },
  });
  assert.equal(stale.meta.count, 0);
});

test("pruneStore drops stale entries and caps the list", () => {
  const now = Date.now();
  const store = {
    seenFiles: { abc: { at: new Date(now).toISOString() }, old: { at: new Date(now - 40 * 864e5).toISOString() } },
    entries: [
      { key: "new", link: "a", addedAt: new Date(now).toISOString() },
      { key: "old", link: "b", addedAt: new Date(now - 10 * 864e5).toISOString() },
    ],
  };
  const result = pruneStore(store, { keepDays: 3, maxEntries: 10 });
  assert.equal(result.removed, 1);
  assert.equal(store.entries.length, 1);
  assert.equal(store.entries[0].key, "new");
  assert.deepEqual(Object.keys(store.seenFiles), ["abc"]);
});
