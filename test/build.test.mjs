import assert from "node:assert/strict";
import { test } from "node:test";
import { decodeEntities, extractShareLinks } from "../src/source.mjs";
import { buildOutbounds, buildSingboxConfig, validateSingboxConfig } from "../src/build.mjs";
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
