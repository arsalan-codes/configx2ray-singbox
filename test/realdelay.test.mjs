import assert from "node:assert/strict";
import { test } from "node:test";
import { applyRealDelay } from "../src/realdelay.mjs";
import { freshRealDelay } from "../src/build.mjs";
import { extractShareLinks } from "../src/source.mjs";

const link = (host) => `vless://11111111-2222-3333-4444-555555555555@${host}:443?security=tls&sni=a.com#n`;

test("applyRealDelay stores verdicts and keeps the TTL", () => {
  const entries = [
    { key: "a", link: link("203.0.113.1") },
    { key: "b", link: link("203.0.113.2") },
  ];
  const results = new Map([
    ["a", 120],
    ["b", null],
  ]);
  const startedAt = new Date().toISOString();
  const applied = applyRealDelay(entries, { results, startedAt }, { minPassRate: 0.4 });

  assert.equal(applied.applied, true);
  assert.equal(applied.passed, 1);
  assert.equal(applied.failed, 1);
  assert.equal(freshRealDelay(entries[0]), 120);
  assert.equal(freshRealDelay(entries[1]), null);
});

test("applyRealDelay refuses a run where almost everything failed", () => {
  const entries = [{ key: "a", link: link("203.0.113.1") }];
  const results = new Map([
    ["a", null],
    ["x", null],
    ["y", null],
  ]);
  const applied = applyRealDelay(entries, { results, startedAt: new Date().toISOString() }, { minPassRate: 0.15 });
  assert.equal(applied.applied, false);
  assert.equal(entries[0].realDelay, undefined);
});

test("freshRealDelay ignores expired verdicts", () => {
  const old = new Date(Date.now() - 10 * 60 * 60 * 1000).toISOString();
  assert.equal(freshRealDelay({ realDelay: { ms: 100, at: old } }), undefined);
  assert.equal(freshRealDelay({ realDelay: { ms: null, at: old } }), undefined);
  assert.equal(freshRealDelay({}), undefined);
});

test("extractShareLinks picks up wireguard links", () => {
  const text =
    "wireguard://GLIMer1bRADjXlqKuQt90pZZyK9DqweD8VroNx3iYUg%3D@162.159.192.8:4500?address=172.16.0.2%2F32&publickey=abc%3D#MTB";
  const links = extractShareLinks(text);
  assert.equal(links.length, 1);
  assert.ok(links[0].startsWith("wireguard://"));
});
