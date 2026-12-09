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
  const { outbounds, skipped } = buildOutbounds(entries);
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
  const { outbounds } = buildOutbounds(entries);
  assert.equal(outbounds.length, 2);
  assert.notEqual(outbounds[0].tag, outbounds[1].tag);

  const config = buildSingboxConfig(outbounds);
  assert.deepEqual(validateSingboxConfig(config), []);
  assert.equal(config.route.final, "proxy");
  assert.deepEqual(config.outbounds[0].outbounds, ["auto", "198.51.100.9", "198.51.100.4"]);
});

test("duplicate servers keep the port so tags stay unique", () => {
  const base = {
    proto: "vless",
    name: "@ConfigX2ray1",
    addedAt: new Date().toISOString(),
  };
  const entries = [
    { ...base, key: "a", link: "vless://11111111-2222-3333-4444-555555555555@203.0.113.5:443?security=tls&sni=x.com#a" },
    { ...base, key: "b", link: "vless://11111111-2222-3333-4444-666666666666@203.0.113.5:8443?security=tls&sni=x.com#b" },
  ];
  const { outbounds } = buildOutbounds(entries);
  assert.deepEqual(
    outbounds.map((o) => o.tag),
    ["203.0.113.5:443", "203.0.113.5:8443"]
  );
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
