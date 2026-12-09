import assert from "node:assert/strict";
import { test } from "node:test";
import { linkToSingboxOutbound } from "../src/parse-link.mjs";

const vmessPayload = {
  v: "2",
  ps: "vmess-node",
  add: "203.0.113.7",
  port: "443",
  id: "b831381d-6324-4d53-ad4f-8cda48b30811",
  aid: "0",
  scy: "auto",
  net: "ws",
  host: "example.com",
  path: "/ws",
  tls: "tls",
  sni: "example.com",
  alpn: "h2,http/1.1",
  fp: "chrome",
};

test("vless reality + ws", () => {
  const link =
    "vless://03fcc618-b93d-6796-6aed-8a38c975d581@216.106.187.170:443?type=ws&encryption=none&security=reality&flow=xtls-rprx-vision&sni=yahoo.com&fp=ios&pbk=e2RLf57Li_-MDZGE9ss1BWPgP54mqRb5PfXhW2jcVVg&sid=c39cc7310a&allowInsecure=1&host=cdn.example.com&path=%2Fray#Node%201";
  const { outbound, name } = linkToSingboxOutbound(link);
  assert.equal(outbound.type, "vless");
  assert.equal(outbound.server, "216.106.187.170");
  assert.equal(outbound.server_port, 443);
  assert.equal(outbound.flow, "xtls-rprx-vision");
  assert.equal(outbound.tls.reality.enabled, true);
  assert.equal(outbound.tls.reality.public_key, "e2RLf57Li_-MDZGE9ss1BWPgP54mqRb5PfXhW2jcVVg");
  assert.deepEqual(outbound.tls.utls, { enabled: true, fingerprint: "ios" });
  assert.equal(outbound.tls.insecure, true);
  assert.deepEqual(outbound.transport, { type: "ws", path: "/ray", headers: { Host: "cdn.example.com" } });
  assert.equal(name, "Node 1");
});

test("vless plain tcp without tls", () => {
  const link = "vless://11111111-2222-3333-4444-555555555555@198.51.100.9:8080?type=tcp&encryption=none&security=none";
  const { outbound } = linkToSingboxOutbound(link);
  assert.equal(outbound.tls, undefined);
  assert.equal(outbound.transport, undefined);
});

test("vmess base64 json", () => {
  const link = `vmess://${Buffer.from(JSON.stringify(vmessPayload), "utf8").toString("base64")}`;
  const { outbound, name } = linkToSingboxOutbound(link);
  assert.equal(outbound.type, "vmess");
  assert.equal(outbound.server, "203.0.113.7");
  assert.equal(outbound.security, "auto");
  assert.equal(outbound.tls.server_name, "example.com");
  assert.deepEqual(outbound.tls.alpn, ["h2", "http/1.1"]);
  assert.equal(outbound.transport.type, "ws");
  assert.equal(outbound.transport.path, "/ws");
  assert.equal(name, "vmess-node");
});

test("trojan with grpc", () => {
  const link = "trojan://secret@198.51.100.4:443?security=tls&sni=t.example.com&type=grpc&serviceName=svc#tj";
  const { outbound } = linkToSingboxOutbound(link);
  assert.equal(outbound.type, "trojan");
  assert.equal(outbound.password, "secret");
  assert.deepEqual(outbound.transport, { type: "grpc", service_name: "svc" });
});

test("shadowsocks sip002", () => {
  const credentials = Buffer.from("aes-256-gcm:p@ss:word", "utf8").toString("base64");
  const link = `ss://${credentials}@198.51.100.5:8388#ss%20node`;
  const { outbound, name } = linkToSingboxOutbound(link);
  assert.equal(outbound.type, "shadowsocks");
  assert.equal(outbound.method, "aes-256-gcm");
  assert.equal(outbound.password, "p@ss:word");
  assert.equal(name, "ss node");
});

test("shadowsocks legacy base64 body", () => {
  const body = Buffer.from("chacha20-ietf-poly1305:pw@198.51.100.6:8389", "utf8").toString("base64");
  const { outbound } = linkToSingboxOutbound(`ss://${body}#legacy`);
  assert.equal(outbound.method, "chacha20-ietf-poly1305");
  assert.equal(outbound.server, "198.51.100.6");
  assert.equal(outbound.server_port, 8389);
});

test("socks with base64 credentials", () => {
  const credentials = Buffer.from("user:pass", "utf8").toString("base64");
  const { outbound } = linkToSingboxOutbound(`socks://${credentials}@198.51.100.8:1080#s`);
  assert.equal(outbound.type, "socks");
  assert.equal(outbound.version, "5");
  assert.equal(outbound.username, "user");
  assert.equal(outbound.password, "pass");
});

test("vless vision flow without tls is dropped", () => {
  const link =
    "vless://11111111-2222-3333-4444-555555555555@198.51.100.9:80?type=tcp&security=none&flow=xtls-rprx-vision";
  const { outbound } = linkToSingboxOutbound(link);
  assert.equal(outbound.flow, undefined);
  assert.equal(outbound.tls, undefined);
});

test("unsupported protocol throws", () => {
  assert.throws(() => linkToSingboxOutbound("hysteria2://x@host:443"), /unsupported protocol/);
});

test("reality without pbk throws", () => {
  const link = "vless://11111111-2222-3333-4444-555555555555@198.51.100.9:443?security=reality&sni=a.com&type=tcp";
  assert.throws(() => linkToSingboxOutbound(link), /public key/);
});

test("reality without an explicit fingerprint falls back to chrome uTLS", () => {
  const link =
    "vless://11111111-2222-3333-4444-555555555555@198.51.100.9:443?security=reality&sni=a.com&pbk=abcDEF123&sid=0a1b2c&type=tcp";
  const { outbound } = linkToSingboxOutbound(link);
  assert.deepEqual(outbound.tls.utls, { enabled: true, fingerprint: "chrome" });
});
