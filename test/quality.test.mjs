import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { sampleDelay, summarizeDelays, applyRealDelay } from "../src/realdelay.mjs";
import { qualityOf, writeOutputs, freshSpeed, freshRealDelay } from "../src/build.mjs";
import { downloadSample } from "../src/speed.mjs";

const at = new Date().toISOString();
function node(id, ms, mbps, reliability = 1, jitterMs = 5) {
  return {
    key: String(id), proto: "vless", country: "DE", alive: true,
    link: `vless://11111111-2222-3333-4444-555555555555@203.0.113.${id}:443?security=tls&sni=example.org#${id}`,
    realDelay: { ms, reliability, jitterMs, at }, speed: { mbps, at },
  };
}

test("majority, median and variation reflect actual tunnel samples", async () => {
  assert.deepEqual(summarizeDelays([400, 44, 50]), { ms: 50, attempts: 3, hits: 3, jitterMs: 356 });
  assert.equal(summarizeDelays([40, 60, null]).ms, 50);
  assert.equal(summarizeDelays([1, null, null]).ms, null);
  assert.equal(summarizeDelays([undefined]), undefined);
  const seen = [];
  const failed = await sampleDelay(["a", "b", "a"], async (url) => {
    seen.push(url);
    return null;
  });
  assert.deepEqual(seen, ["a", "b"]);
  assert.equal(failed.ms, null);
});

test("reliability recovers gradually and discarded runs cannot damage it", () => {
  const entry = node(1, 200, 3, 0.5);
  const samples = new Map([["1", summarizeDelays([60, 80, 90])]]);
  applyRealDelay([entry], { results: new Map([["1", 80]]), startedAt: at, samples });
  assert.equal(entry.realDelay.reliability, 0.825);
  applyRealDelay([entry], { results: new Map([["1", null]]), startedAt: at });
  assert.equal(entry.realDelay.reliability, 0.825);
  assert.equal(freshSpeed({ speed: { at: "bad", mbps: 4 } }), undefined);
  assert.equal(freshRealDelay({ realDelay: { at: "bad", ms: 4 } }), undefined);
});

test("a truncated or substituted download cannot be reported as a fast server", async () => {
  const run = (response) => downloadSample("https://example.org", 4, async (url) => {
    assert.equal(url.searchParams.get("bytes"), "4");
    return response;
  }, () => 10);
  assert.equal(await run(new Response("abc")), null);
  assert.equal(await run(new Response("abcd", { headers: { "Content-Type": "text/html" } })), null);
  assert.equal(await run(new Response("abcd", { status: 403 })), null);
  assert.deepEqual(await run(new Response("abcd")), { bytes: 4, elapsedMs: 1 });
});

test("profiles and subscriptions share a deduplicated order and auto avoids unknowns", (t) => {
  const outputPath = mkdtempSync(join(tmpdir(), "quality-"));
  t.after(() => rmSync(outputPath, { recursive: true, force: true }));
  const fast = node(1, 125, 10);
  const erratic = node(2, 18, 30, 0.6, 770);
  const unknown = node(3);
  const duplicate = { ...fast, key: "zz", link: fast.link + "duplicate" };
  const failed = node(4, null, 50);
  const slow = node(5, 15, 0.1);
  assert.ok(qualityOf(fast).cost < qualityOf(erratic).cost);
  const stats = writeOutputs({
    outputPath, naming: { order: "quality" }, speed: { minMbps: 0.4, fastMbps: 3 },
    files: { singbox: "singbox.json", links: "links.txt", subscription: "subscription.txt" },
  }, [unknown, erratic, failed, duplicate, fast, slow]);
  const read = (file) => readFileSync(join(outputPath, file), "utf8").trim();
  const links = [fast.link, erratic.link, unknown.link];
  assert.deepEqual(read("links.txt").split("\n"), links);
  assert.deepEqual(Buffer.from(read("subscription.txt"), "base64").toString().split("\n"), links);
  const { outbounds } = JSON.parse(read("singbox.json"));
  assert.deepEqual(outbounds.find((o) => o.tag === "auto").outbounds, ["DE-01", "DE-02"]);
  assert.deepEqual(outbounds.find((o) => o.tag === "fast").outbounds, ["DE-01"]);
  assert.equal(stats.duplicates, 1);
  assert.equal(stats.verifiedTunnels, 2);
  assert.equal(stats.tooSlow, 1);
  assert.equal(stats.realDelayFailed, 1);
});
