import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { toInt } from "./util.mjs";

const DEFAULTS = {
  channel: "ConfigX2ray",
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
  probe: {
    enabled: true,
    timeoutMs: 3500,
    concurrency: 32,
    attempts: 2,
    minSuccessRate: 0.15,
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

  // Environment overrides (handy for GitHub Actions).
  const env = process.env;
  if (env.CONFIG_CHANNEL) config.channel = env.CONFIG_CHANNEL;
  if (env.CONFIG_KEEP_DAYS) config.keepDays = toInt(env.CONFIG_KEEP_DAYS, config.keepDays);
  if (env.CONFIG_MAX_ENTRIES) config.maxEntries = toInt(env.CONFIG_MAX_ENTRIES, config.maxEntries);
  if (env.CONFIG_RSS_LIMIT) config.rssLimit = toInt(env.CONFIG_RSS_LIMIT, config.rssLimit);
  if (env.CONFIG_LOG_LEVEL) config.logLevel = env.CONFIG_LOG_LEVEL;
  if (env.CONFIG_PROBE) config.probe.enabled = /^(1|true|on|yes)$/i.test(env.CONFIG_PROBE);
  if (env.CONFIG_PROBE_TIMEOUT) config.probe.timeoutMs = toInt(env.CONFIG_PROBE_TIMEOUT, config.probe.timeoutMs);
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
