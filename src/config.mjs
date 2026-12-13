import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { toInt } from "./util.mjs";

const DEFAULTS = {
  channel: "ConfigX2ray",
  channels: ["ConfigX2ray"],
  mirror: "https://tg.i-c-a.su/rss/{channel}",
  rssLimit: 60,
  keepDays: 3,
  maxEntries: 400,
  maxFileBytes: 1048576,
  requestDelayMs: 350,
  dataDir: "data",
  outputDir: "dist",
  repo: "",
  branch: "main",
  subUrlBase: "",
  logLevel: "info",
  profileName: "arsalanConfs",
  files: {
    singbox: "arsalanConfs.json",
    subscription: "arsalanConfs.txt",
    links: "links.txt",
  },
  naming: {
    scheme: "country-index",
    prefix: "arsalanConfs",
    pad: 2,
    order: "quality",
    includeServer: false,
    overridesPath: "data/names.json",
  },
  geo: {
    enabled: true,
    concurrency: 16,
    domesticCountries: ["IR"],
    blockedCountries: ["IR", "RU", "CN", "KP", "SY", "CU", "BY", "MM", "SD", "SS", "VE", "YE", "AF", "TM"],
    aiDomains: [
      "google.com",
      "googleapis.com",
      "gstatic.com",
      "googleusercontent.com",
      "ggpht.com",
      "googlesyndication.com",
      "google-analytics.com",
      "youtube.com",
      "googlevideo.com",
      "ytimg.com",
      "withgoogle.com",
      "gemini.google.com",
      "openai.com",
      "chatgpt.com",
      "oaistatic.com",
      "oaiusercontent.com",
      "anthropic.com",
      "claude.ai",
      "x.ai",
      "perplexity.ai",
    ],
  },
  probe: {
    enabled: true,
    timeoutMs: 2500,
    concurrency: 64,
    attempts: 2,
    minSuccessRate: 0.15,
  },
  realDelay: {
    enabled: true,
    bin: "",
    url: "https://www.gstatic.com/generate_204",
    "secondaryUrl": "https://cp.cloudflare.com/generate_204",
    "samples": 3,
    timeoutMs: 6000,
    concurrency: 16,
    chunkSize: 60,
    apiPort: 19090,
    startupTimeoutMs: 15000,
    minPassRate: 0.15,
  },
  speed: {
    enabled: true,
    url: "https://speed.cloudflare.com/__down?bytes=524288",
    targetBytes: 524288,
    minBytes: 16384,
    timeoutMs: 12000,
    concurrency: 8,
    chunkSize: 60,
    portBase: 20000,
    startupTimeoutMs: 15000,
    minMbps: 0.4,
    fastMbps: 3,
    minPassRate: 0.1,
  },
};

function readFileConfig(path) {
  try {
    return JSON.parse(readFileSync(path, "utf8"));
  } catch {
    return {};
  }
}

export function loadConfig(root = process.cwd()) {
  const fileConfig = readFileConfig(resolve(root, "config.json"));
  const config = { ...DEFAULTS, ...fileConfig };
  config.probe = { ...DEFAULTS.probe, ...(fileConfig.probe ?? {}) };
  config.realDelay = { ...DEFAULTS.realDelay, ...(fileConfig.realDelay ?? {}) };
  config.speed = { ...DEFAULTS.speed, ...(fileConfig.speed ?? {}) };
  config.geo = { ...DEFAULTS.geo, ...(fileConfig.geo ?? {}) };
  config.naming = { ...DEFAULTS.naming, ...(fileConfig.naming ?? {}) };
  config.files = { ...DEFAULTS.files, ...(fileConfig.files ?? {}) };

  // Environment overrides (handy for GitHub Actions).
  const env = process.env;
  if (env.CONFIG_CHANNELS) {
    const list = env.CONFIG_CHANNELS.split(",").map((item) => item.trim()).filter(Boolean);
    if (list.length) config.channels = list;
  }
  if (env.CONFIG_CHANNEL) config.channels = [env.CONFIG_CHANNEL];
  config.channels = Array.isArray(config.channels) && config.channels.length ? config.channels : [config.channel];
  config.channel = config.channels[0];
  if (env.CONFIG_KEEP_DAYS) config.keepDays = toInt(env.CONFIG_KEEP_DAYS, config.keepDays);
  if (env.CONFIG_MAX_ENTRIES) config.maxEntries = toInt(env.CONFIG_MAX_ENTRIES, config.maxEntries);
  if (env.CONFIG_RSS_LIMIT) config.rssLimit = toInt(env.CONFIG_RSS_LIMIT, config.rssLimit);
  if (env.CONFIG_LOG_LEVEL) config.logLevel = env.CONFIG_LOG_LEVEL;
  if (env.CONFIG_PROBE) config.probe.enabled = /^(1|true|on|yes)$/i.test(env.CONFIG_PROBE);
  if (env.CONFIG_PROBE_TIMEOUT) config.probe.timeoutMs = toInt(env.CONFIG_PROBE_TIMEOUT, config.probe.timeoutMs);
  if (env.CONFIG_SPEED) config.speed.enabled = /^(1|true|on|yes)$/i.test(env.CONFIG_SPEED);
  if (env.GITHUB_REPOSITORY) config.repo = env.GITHUB_REPOSITORY;
  if (env.GITHUB_REF_NAME) config.branch = env.GITHUB_REF_NAME;

  config.root = root;
  config.dataPath = resolve(root, config.dataDir);
  config.outputPath = resolve(root, config.outputDir);
  config.mirrorUrl = config.mirror.replace("{channel}", config.channel);
  if (!config.subUrlBase && config.repo) {
    config.subUrlBase = `https://raw.githubusercontent.com/${config.repo}/${config.branch}`;
  }
  return config;
}
