import { decodeBase64, isTruthyFlag, safeDecodeUri } from "./util.mjs";

export const SUPPORTED_PROTOCOLS = ["vless", "vmess", "trojan", "ss", "socks", "wireguard"];

// Methods sing-box actually implements. Legacy names such as "chacha20-poly1305"
// are emitted by some channels but rejected by sing-box check, which used to
// break the whole update workflow once one such link entered the profile.
export const SUPPORTED_SHADOWSOCKS_METHODS = [
  "aes-128-gcm",
  "aes-192-gcm",
  "aes-256-gcm",
  "chacha20-ietf-poly1305",
  "xchacha20-ietf-poly1305",
  "2022-blake3-aes-128-gcm",
  "2022-blake3-aes-256-gcm",
  "2022-blake3-chacha20-poly1305",
];

function parseHostPort(authority) {
  if (!authority) throw new Error("missing host");
  if (authority.startsWith("[")) {
    const end = authority.indexOf("]");
    if (end < 0) throw new Error("malformed IPv6 host");
    const host = authority.slice(1, end);
    const portPart = authority.slice(end + 1).replace(/^:/, "");
    return { host, port: Number.parseInt(portPart || "443", 10) };
  }
  const idx = authority.lastIndexOf(":");
  if (idx < 0) return { host: authority, port: 443 };
  return { host: authority.slice(0, idx), port: Number.parseInt(authority.slice(idx + 1) || "443", 10) };
}

function splitUri(link) {
  const schemeEnd = link.indexOf("://");
  if (schemeEnd <= 0) throw new Error("not a share link");
  const proto = link.slice(0, schemeEnd).toLowerCase();
  let rest = link.slice(schemeEnd + 3);
  let name = "";

  const hashAt = rest.indexOf("#");
  if (hashAt >= 0) {
    name = safeDecodeUri(rest.slice(hashAt + 1)).trim();
    rest = rest.slice(0, hashAt);
  }

  let query = "";
  const queryAt = rest.indexOf("?");
  if (queryAt >= 0) {
    query = rest.slice(queryAt + 1);
    rest = rest.slice(0, queryAt);
  }

  let userinfo = "";
  const at = rest.lastIndexOf("@");
  if (at >= 0) {
    userinfo = rest.slice(0, at);
    rest = rest.slice(at + 1);
  }

  const slash = rest.indexOf("/");
  const authority = slash >= 0 ? rest.slice(0, slash) : rest;
  const { host, port } = parseHostPort(authority);
  if (!host) throw new Error("missing host");
  if (!Number.isFinite(port) || port <= 0 || port > 65535) throw new Error(`invalid port: ${port}`);

  return { proto, userinfo, host, port, params: new URLSearchParams(query), name };
}

function splitList(value) {
  return String(value ?? "")
    .split(",")
    .map((item) => item.trim())
    .filter(Boolean);
}

function buildTls(params, security) {
  const tls = { enabled: true };
  const sni = params.get("sni") || params.get("peer") || params.get("host");
  if (sni) tls.server_name = sni;
  const alpn = splitList(params.get("alpn"));
  if (alpn.length) tls.alpn = alpn;
  const fingerprint = (params.get("fp") || params.get("fingerprint") || "").trim();
  if (fingerprint) tls.utls = { enabled: true, fingerprint };
  if (isTruthyFlag(params.get("allowInsecure") ?? params.get("insecure") ?? params.get("allow_insecure"))) {
    tls.insecure = true;
  }
  if (security === "reality") {
    const publicKey = (params.get("pbk") || params.get("publicKey") || "").trim();
    if (!publicKey) throw new Error("reality link without public key (pbk)");
    if (!tls.server_name) throw new Error("reality link without sni/server_name");
    // sing-box refuses a reality outbound without a uTLS fingerprint.
    if (!tls.utls) tls.utls = { enabled: true, fingerprint: "chrome" };
    tls.reality = {
      enabled: true,
      public_key: publicKey,
      short_id: (params.get("sid") || params.get("shortId") || "").trim(),
    };
  }
  return tls;
}

function buildTransport(params) {
  const type = (params.get("type") || params.get("net") || "tcp").toLowerCase();
  const path = params.get("path") || "";
  const host = params.get("host") || "";
  const headerType = (params.get("headerType") || "").toLowerCase();

  if (type === "ws" || type === "websocket") {
    const transport = { type: "ws", path: path || "/" };
    if (host) transport.headers = { Host: host };
    return transport;
  }
  if (type === "grpc") {
    return { type: "grpc", service_name: params.get("serviceName") || path.replace(/^\//, "") };
  }
  if (type === "httpupgrade") {
    const transport = { type: "httpupgrade", path: path || "/" };
    if (host) transport.host = host;
    return transport;
  }
  if (type === "http" || type === "h2") {
    const transport = { type: "http", path: path || "/" };
    if (host) transport.host = splitList(host);
    return transport;
  }
  if (type === "tcp" || type === "raw" || type === "none") {
    return headerType === "http" ? { type: "http", path: path || "/" } : null;
  }
  throw new Error(`unsupported transport: ${type}`);
}

function parseVless(api, link) {
  const uuid = safeDecodeUri(api.userinfo).trim();
  if (!uuid) throw new Error("vless link without uuid");
  const encryption = (api.params.get("encryption") || "none").toLowerCase();
  if (encryption !== "none" && encryption !== "auto") {
    throw new Error("vless post-quantum encryption is not supported by sing-box");
  }
  const security = (api.params.get("security") || "none").toLowerCase();
  const outbound = { type: "vless", server: api.host, server_port: api.port, uuid };
  if (security === "tls" || security === "reality") outbound.tls = buildTls(api.params, security);
  // sing-box rejects vision flow on plaintext transports.
  const flow = (api.params.get("flow") || "").trim();
  if (flow === "xtls-rprx-vision" && outbound.tls) outbound.flow = flow;
  const transport = buildTransport(api.params);
  if (transport) outbound.transport = transport;
  return outbound;
}

function parseVmess(api, rawLink) {
  let payload;
  try {
    payload = JSON.parse(decodeBase64(api.userinfo || rawLink.slice("vmess://".length).split("#")[0].trim()));
  } catch {
    throw new Error("vmess link is not valid Base64 JSON");
  }
  const server = String(payload.add || "").trim();
  const port = Number.parseInt(String(payload.port ?? ""), 10);
  const uuid = String(payload.id || "").trim();
  if (!server || !Number.isFinite(port) || !uuid) throw new Error("vmess link is missing server/port/id");

  const outbound = {
    type: "vmess",
    server,
    server_port: port,
    uuid,
    security: String(payload.scy || payload.security || "auto").toLowerCase() || "auto",
  };
  const alterId = Number.parseInt(String(payload.aid ?? 0), 10);
  if (Number.isFinite(alterId) && alterId > 0) outbound.alter_id = alterId;

  const net = String(payload.net || "tcp").toLowerCase();
  const tlsEnabled = /^(tls|reality|xtls)$/i.test(String(payload.tls || ""));
  if (tlsEnabled) {
    const params = new URLSearchParams();
    if (payload.sni) params.set("sni", payload.sni);
    if (payload.host && !payload.sni) params.set("sni", payload.host);
    if (payload.alpn) params.set("alpn", String(payload.alpn));
    if (payload.fp) params.set("fp", String(payload.fp));
    if (payload.insecure) params.set("allowInsecure", "1");
    outbound.tls = buildTls(params, /reality/i.test(String(payload.tls)) ? "reality" : "tls");
  }

  const path = String(payload.path || "");
  const host = String(payload.host || "");
  if (net === "ws") {
    outbound.transport = { type: "ws", path: path || "/" };
    if (host) outbound.transport.headers = { Host: host };
  } else if (net === "grpc") {
    outbound.transport = { type: "grpc", service_name: path.replace(/^\//, "") };
  } else if (net === "httpupgrade") {
    outbound.transport = { type: "httpupgrade", path: path || "/" };
    if (host) outbound.transport.host = host;
  } else if (net === "h2" || net === "http") {
    outbound.transport = { type: "http", path: path || "/" };
    if (host) outbound.transport.host = splitList(host);
  } else if (net !== "tcp") {
    throw new Error(`unsupported transport: ${net}`);
  }

  return { outbound, name: String(payload.ps || api.name || "").trim() };
}

function parseTrojan(api) {
  const password = safeDecodeUri(api.userinfo).trim();
  if (!password) throw new Error("trojan link without password");
  const security = (api.params.get("security") || "tls").toLowerCase();
  const outbound = { type: "trojan", server: api.host, server_port: api.port, password };
  if (security !== "none") outbound.tls = buildTls(api.params, security);
  const transport = buildTransport(api.params);
  if (transport) outbound.transport = transport;
  return outbound;
}

function parseShadowsocks(api, rawLink) {
  const body = rawLink.slice("ss://".length).split("#")[0].split("?")[0];
  const queryAt = rawLink.indexOf("?");
  const hashAt = rawLink.indexOf("#");
  const query = queryAt >= 0 ? rawLink.slice(queryAt + 1, hashAt >= 0 ? hashAt : undefined) : "";

  let method = "";
  let password = "";
  let server = "";
  let port = 0;

  if (body.includes("@")) {
    const at = body.lastIndexOf("@");
    const userinfo = body.slice(0, at);
    const authority = body.slice(at + 1);
    const parsedHost = parseHostPort(authority.replace(/\/.*$/, ""));
    server = parsedHost.host;
    port = parsedHost.port;
    const plain = safeDecodeUri(userinfo);
    const credentials = plain.includes(":") ? plain : decodeBase64(userinfo);
    const sep = credentials.indexOf(":");
    if (sep < 0) throw new Error("ss link has malformed credentials");
    method = credentials.slice(0, sep).trim();
    password = credentials.slice(sep + 1);
  } else {
    const decoded = decodeBase64(body);
    const at = decoded.lastIndexOf("@");
    if (at < 0) throw new Error("ss link has malformed payload");
    const credentials = decoded.slice(0, at);
    const parsedHost = parseHostPort(decoded.slice(at + 1).replace(/\/.*$/, ""));
    server = parsedHost.host;
    port = parsedHost.port;
    const sep = credentials.indexOf(":");
    if (sep < 0) throw new Error("ss link has malformed credentials");
    method = credentials.slice(0, sep).trim();
    password = credentials.slice(sep + 1);
  }

  if (!method || !server) throw new Error("ss link is missing method/server");
  method = method.trim().toLowerCase();
  if (!SUPPORTED_SHADOWSOCKS_METHODS.includes(method)) {
    throw new Error(`unsupported shadowsocks method: ${method}`);
  }
  const outbound = { type: "shadowsocks", server, server_port: port, method, password };

  if (query) {
    const params = new URLSearchParams(query);
    const plugin = params.get("plugin");
    if (plugin) {
      const [pluginName, ...options] = plugin.split(";");
      if (!/^(obfs-local|simple-obfs|v2ray-plugin|shadow-tls)$/i.test(pluginName)) {
        throw new Error(`unsupported shadowsocks plugin: ${pluginName}`);
      }
      outbound.plugin = /simple-obfs|obfs-local/i.test(pluginName) ? "obfs-local" : pluginName;
      if (options.length) outbound.plugin_opts = options.join(";");
    }
  }
  return outbound;
}

/**
 * WireGuard / Cloudflare WARP share link (what the freewireguard channel posts):
 * wireguard://<private-key>@<host>:<port>?address=172.16.0.2/32&publickey=…&reserved=1,2,3
 * sing-box 1.11+ models WireGuard as an endpoint, not an outbound.
 * AmneziaWG noise options (wnoise*, wpayloadsize) have no sing-box equivalent and are dropped.
 */
function parseWireguard(api, rawLink) {
  const privateKey = safeDecodeUri(api.userinfo).trim();
  if (!privateKey) throw new Error("wireguard link without private key");

  // Keep '+' as a literal (base64) instead of letting URLSearchParams turn it into a space.
  const queryAt = rawLink.indexOf("?");
  const hashAt = rawLink.indexOf("#");
  const rawQuery = queryAt >= 0 ? rawLink.slice(queryAt + 1, hashAt >= 0 ? hashAt : undefined) : "";
  const params = new URLSearchParams(rawQuery.replace(/\+/g, "%2B"));

  const publicKey = (params.get("publickey") || params.get("public_key") || "").trim();
  if (!publicKey) throw new Error("wireguard link without public key");

  const addressParam = params.get("address") || params.get("ip") || "";
  const addresses = addressParam
    .split(",")
    .map((item) => safeDecodeUri(item).trim())
    .filter(Boolean);
  if (!addresses.length) throw new Error("wireguard link without address");

  const peer = {
    address: api.host,
    port: api.port,
    public_key: publicKey,
    allowed_ips: ["0.0.0.0/0", "::/0"],
  };

  const keepalive = Number.parseInt(params.get("keepalive") || params.get("persistent_keepalive") || "", 10);
  if (Number.isFinite(keepalive) && keepalive > 0) peer.persistent_keepalive_interval = keepalive;

  const reserved = (params.get("reserved") || "")
    .split(",")
    .map((item) => Number.parseInt(item.trim(), 10))
    .filter((value) => Number.isInteger(value) && value >= 0 && value <= 255);
  if (reserved.length === 3) peer.reserved = reserved;

  const preshared = (params.get("presharedkey") || params.get("pre_shared_key") || "").trim();
  if (preshared) peer.pre_shared_key = preshared;

  const mtu = Number.parseInt(params.get("mtu") || "", 10);
  const endpoint = {
    type: "wireguard",
    system: false,
    mtu: Number.isFinite(mtu) && mtu >= 576 ? mtu : 1408,
    address: addresses,
    private_key: privateKey,
    peers: [peer],
  };

  return endpoint;
}

function parseSocks(api) {
  const raw = safeDecodeUri(api.userinfo || "");
  const decoded = raw.includes(":") ? raw : (() => {
    try {
      return decodeBase64(api.userinfo);
    } catch {
      return "";
    }
  })();
  const separator = decoded.indexOf(":");
  const username = separator >= 0 ? decoded.slice(0, separator) : decoded;
  const password = separator >= 0 ? decoded.slice(separator + 1) : "";
  const outbound = { type: "socks", server: api.host, server_port: api.port, version: "5" };
  if (username) outbound.username = username;
  if (password) outbound.password = password;
  return outbound;
}

/**
 * Convert a proxy share link into a sing-box object (without a tag).
 * @returns {{outbound:object, name:string, kind:"outbound"|"endpoint", server:string, port:number}}
 */
export function linkToSingboxOutbound(link) {
  const api = splitUri(link);
  const wrap = (outbound, name, kind = "outbound") => ({
    outbound,
    name,
    kind,
    server: outbound.server ?? outbound.peers?.[0]?.address ?? api.host,
    port: outbound.server_port ?? outbound.peers?.[0]?.port ?? api.port,
  });

  switch (api.proto) {
    case "vless":
      return wrap(parseVless(api, link), api.name);
    case "vmess": {
      const parsed = parseVmess(api, link);
      return wrap(parsed.outbound, parsed.name);
    }
    case "trojan":
      return wrap(parseTrojan(api), api.name);
    case "ss":
      return wrap(parseShadowsocks(api, link), api.name);
    case "socks":
    case "socks5":
      return wrap(parseSocks(api), api.name);
    case "wireguard":
    case "wg":
      return wrap(parseWireguard(api, link), api.name, "endpoint");
    default:
      throw new Error(`unsupported protocol: ${api.proto}`);
  }
}
