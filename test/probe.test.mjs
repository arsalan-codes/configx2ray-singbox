import assert from "node:assert/strict";
import net from "node:net";
import { test } from "node:test";
import { applyProbeResults, probeEntries, tcpPing } from "../src/probe.mjs";

function listen() {
  return new Promise((resolve) => {
    const server = net.createServer((socket) => socket.destroy());
    server.listen(0, "127.0.0.1", () => resolve(server));
  });
}

test("tcpPing reports an open port as alive", async () => {
  const server = await listen();
  const { port } = server.address();
  const result = await tcpPing("127.0.0.1", port, 1000);
  server.close();
  assert.equal(result.alive, true);
  assert.ok(result.latencyMs >= 0);
});

test("tcpPing reports a closed port as dead", async () => {
  const server = await listen();
  const { port } = server.address();
  await new Promise((resolve) => server.close(resolve));
  const result = await tcpPing("127.0.0.1", port, 800);
  assert.equal(result.alive, false);
});

test("applyProbeResults marks entries and refuses a blind probe run", () => {
  const entries = [
    {
      key: "a",
      link: "vless://11111111-2222-3333-4444-555555555555@127.0.0.1:443?security=tls&sni=a.com#a",
      proto: "vless",
    },
    {
      key: "b",
      link: "vless://11111111-2222-3333-4444-666666666666@127.0.0.1:8443?security=tls&sni=a.com#b",
      proto: "vless",
    },
  ];

  const blind = applyProbeResults(
    entries,
    { targets: 10, alive: 1, dead: 9, successRate: 0.1, results: new Map() },
    { minSuccessRate: 0.15 }
  );
  assert.equal(blind.applied, false);
  assert.equal(entries[0].alive, undefined);

  const results = new Map([
    ["127.0.0.1:443", { alive: true, latencyMs: 12 }],
    ["127.0.0.1:8443", { alive: false, latencyMs: 800 }],
  ]);
  const applied = applyProbeResults(
    entries,
    { targets: 2, alive: 1, dead: 1, successRate: 0.5, results },
    { minSuccessRate: 0.15 }
  );
  assert.equal(applied.applied, true);
  assert.equal(applied.alive, 1);
  assert.equal(applied.dead, 1);
  assert.equal(entries[0].alive, true);
  assert.equal(entries[0].latencyMs, 12);
  assert.equal(entries[1].alive, false);
  assert.equal(entries[1].latencyMs, null);
});

test("probeEntries skips unparseable links", async () => {
  const server = await listen();
  const { port } = server.address();
  const entries = [
    {
      key: "a",
      link: `vless://11111111-2222-3333-4444-555555555555@127.0.0.1:${port}?security=tls&sni=a.com#a`,
      proto: "vless",
    },
    { key: "b", link: "hysteria2://nope@host:443", proto: "hysteria2" },
  ];
  const probe = await probeEntries(entries, { timeoutMs: 1000, concurrency: 2, attempts: 1 });
  server.close();
  assert.equal(probe.targets, 1);
  assert.equal(probe.alive, 1);
});
