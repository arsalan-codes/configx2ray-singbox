import { readFileSync, readdirSync, statSync } from "node:fs";
import { basename, resolve } from "node:path";
import { loadConfig } from "./config.mjs";
import { fetchPosts } from "./source.mjs";
import { ingestLinks, isFileSeen, isUrlSeen, loadStore, markFileSeen, pruneStore, saveStore } from "./store.mjs";
import { freshRealDelay, freshSpeed, writeOutputs } from "./build.mjs";
import { createConverter } from "./converter.mjs";
import { applyProbeResults, probeEntries } from "./probe.mjs";
import { annotateCountries } from "./geo.mjs";
import { applyRealDelay, findSingboxBin, realDelayTest } from "./realdelay.mjs";
import { applySpeed, speedTest } from "./speed.mjs";
import { fetchBytes, log, setLogLevel, sha256Hex, sleep } from "./util.mjs";

const FILE_EXTENSIONS = /\.(npvt|npvs|nm|json|txt|conf|yaml|yml|ini|base64)$/i;
const LOCAL_EXTENSIONS = /\.(npvt|npvs|nm|json|txt|conf|yaml|yml|ini|base64)$/i;

function parseArgs(argv) {
  const args = { buildOnly: false, maxFiles: 40, prune: true, dryRun: false, noProbe: false, noGeo: false, noRealDelay: false, noSpeed: false, imports: [] };
  for (const raw of argv.slice(2)) {
    const eq = raw.indexOf("=");
    const flag = eq >= 0 ? raw.slice(0, eq) : raw;
    const value = eq >= 0 ? raw.slice(eq + 1) : "";
    switch (flag) {
      case "--build-only":
        args.buildOnly = true;
        break;
      case "--no-prune":
        args.prune = false;
        break;
      case "--no-probe":
        args.noProbe = true;
        break;
      case "--no-geo":
        args.noGeo = true;
        break;
      case "--no-real-delay":
        args.noRealDelay = true;
        break;
      case "--no-speed":
        args.noSpeed = true;
        break;
      case "--dry-run":
        args.dryRun = true;
        break;
      case "--max-files":
        args.maxFiles = Number.parseInt(value || "40", 10);
        break;
      case "--log-level":
        args.logLevel = value;
        break;
      case "--import":
        if (value) args.imports.push(value);
        break;
      default:
        break;
    }
  }
  return args;
}

function printableName(file) {
  try {
    return decodeURIComponent(file.name);
  } catch {
    return file.name;
  }
}

function expandLocalPaths(paths) {
  const files = [];
  for (const path of paths) {
    const absolute = resolve(path);
    let stats;
    try {
      stats = statSync(absolute);
    } catch {
      log.warn(`import path not found: ${path}`);
      continue;
    }
    if (stats.isDirectory()) {
      for (const name of readdirSync(absolute)) {
        if (LOCAL_EXTENSIONS.test(name)) files.push(resolve(absolute, name));
      }
    } else if (stats.isFile()) {
      files.push(absolute);
    }
  }
  return files;
}

/** Convert one file's bytes into stored links. Shared by the feed and --import paths. */
function convertBuffer(store, bytes, name, source, getConverter) {
  const hash = sha256Hex(bytes).slice(0, 16);
  if (isFileSeen(store, hash)) return { skipped: true, hash, links: 0, added: 0 };

  const text = new TextDecoder("utf-8", { fatal: false }).decode(bytes);
  const result = getConverter().convert(text, name);
  const merged = ingestLinks(store, result.links, source);
  markFileSeen(store, hash, source);
  return { skipped: false, hash, label: result.label, links: result.links.length, added: merged.added, duplicates: merged.duplicates };
}

async function processFeedFiles(config, store, posts, { maxFiles, getConverter }) {
  const queue = [];
  for (const post of posts) {
    for (const file of post.files) {
      if (!FILE_EXTENSIONS.test(file.url)) continue;
      queue.push({ post, file });
    }
  }
  if (!queue.length) {
    log.info("no attachments in the current feed window");
    return { processed: 0, added: 0, skipped: 0, failures: 0 };
  }

  log.info(`${queue.length} attachment(s) in the feed window, up to ${maxFiles} per run`);

  const summary = { processed: 0, added: 0, skipped: 0, failures: 0 };

  for (const { post, file } of queue) {
    if (summary.processed + summary.skipped >= maxFiles) break;
    const name = printableName(file);

    if (isUrlSeen(store, file.url)) {
      summary.skipped++;
      continue;
    }

    let bytes;
    try {
      bytes = await fetchBytes(file.url, { retries: 2, timeoutMs: 45000 });
    } catch (error) {
      summary.failures++;
      log.warn(`download failed (${name}): ${error.message}`);
      continue;
    }

    if (file.length && Math.abs(bytes.length - file.length) > 1024) {
      log.warn(`size mismatch for ${name}: got ${bytes.length}, feed said ${file.length}`);
    }

    try {
      const result = convertBuffer(store, bytes, name, { post: post.url, file: name, date: post.date, url: file.url }, getConverter);
      if (result.skipped) {
        summary.skipped++;
        continue;
      }
      summary.processed++;
      summary.added += result.added;
      log.info(`${name}: ${result.label} -> ${result.links} link(s), ${result.added} new, ${result.duplicates} duplicate`);
    } catch (error) {
      summary.failures++;
      log.warn(`conversion failed (${name}): ${error.message}`);
    }

    if (config.requestDelayMs) await sleep(config.requestDelayMs);
  }

  return summary;
}

function processLocalImports(store, paths, getConverter) {
  const files = expandLocalPaths(paths);
  const summary = { processed: 0, added: 0, skipped: 0, failures: 0 };
  log.info(`importing ${files.length} local file(s)`);

  for (const file of files) {
    const name = basename(file);
    try {
      const bytes = new Uint8Array(readFileSync(file));
      const result = convertBuffer(store, bytes, name, { post: "", file, date: new Date().toISOString() }, getConverter);
      if (result.skipped) {
        summary.skipped++;
        log.info(`${name}: already imported (identical content), skipped`);
        continue;
      }
      summary.processed++;
      summary.added += result.added;
      log.info(`${name}: ${result.label} -> ${result.links} link(s), ${result.added} new, ${result.duplicates} duplicate`);
    } catch (error) {
      summary.failures++;
      log.warn(`import failed (${name}): ${error.message}`);
    }
  }
  return summary;
}

function ingestTextLinks(store, posts) {
  let added = 0;
  let postsWithLinks = 0;
  for (const post of posts) {
    if (!post.links.length) continue;
    const merged = ingestLinks(store, post.links, { post: post.url, file: "", date: post.date });
    if (merged.added) {
      added += merged.added;
      postsWithLinks++;
      log.info(`post ${post.id}: ${merged.added} link(s) from message text`);
    }
  }
  return { added, postsWithLinks };
}

async function main() {
  const args = parseArgs(process.argv);
  const config = loadConfig(process.cwd());
  if (args.logLevel) config.logLevel = args.logLevel;
  setLogLevel(config.logLevel);

  const store = loadStore(config);
  log.info(`store: ${store.entries.length} known config(s)`);

  let converter = null;
  const getConverter = () => {
    if (!converter) converter = createConverter(resolve(config.root, "vendor/converter.html"));
    return converter;
  };

  const feed = { processed: 0, added: 0, skipped: 0, failures: 0 };
  let local = { processed: 0, added: 0, skipped: 0, failures: 0 };
  let text = { added: 0, postsWithLinks: 0 };

  try {
    if (!args.buildOnly) {
      if (args.imports.length) {
        local = processLocalImports(store, args.imports, getConverter);
      } else {
        const { posts, failedChannels } = await fetchPosts(config);
        text = ingestTextLinks(store, posts);
        Object.assign(feed, await processFeedFiles(config, store, posts, { maxFiles: args.maxFiles, getConverter }));
        if (failedChannels.length) {
          // A channel we could not read may own entries that simply look old.
          log.warn("skipping the retention prune because a channel feed failed this run");
        } else if (args.prune) {
          const { removed, truncated } = pruneStore(store, config);
          if (removed || truncated) {
            log.info(`pruned ${removed} stale and ${truncated} overflow config(s)`);
          }
        }
        if (config.probe.enabled && !args.noProbe) {
          const probe = await probeEntries(store.entries, config.probe);
          const applied = applyProbeResults(store.entries, probe, config.probe);
          if (applied.applied) {
            log.info(`liveness check: ${applied.alive} reachable, ${applied.dead} unreachable (dropped from the profile)`);
          }
        }
        if (config.geo.enabled && !args.noGeo) {
          await annotateCountries(store.entries, config.geo, resolve(config.dataPath, "geo-cache.json"));
        }
        if (config.realDelay?.enabled && !args.noRealDelay) {
          const bin = findSingboxBin(config);
          if (!bin) {
            log.warn("real-delay skipped: sing-box binary not found (set SINGBOX_BIN or drop it in ./bin)");
          } else {
            const candidates = store.entries.filter((entry) => entry.alive !== false);
            const chunkSize = config.realDelay.chunkSize ?? 60;
            const results = new Map();
            const samples = new Map();
            const startedAt = new Date().toISOString();
            for (let index = 0; index < candidates.length; index += chunkSize) {
              const chunk = candidates.slice(index, index + chunkSize);
              // A chunk with one broken node fails to start: keep the rest usable.
              const measured = await realDelayTest(chunk, {
                ...config.realDelay,
                bin,
                apiPort: (config.realDelay.apiPort ?? 19090) + index / chunkSize,
              });
              for (const [key, value] of measured.results) results.set(key, value);
              for (const [key, value] of measured.samples ?? []) samples.set(key, value);
            }
            const applied = applyRealDelay(store.entries, { results, samples, startedAt }, config.realDelay);
            if (applied.applied) {
              log.info(`real-delay: ${applied.passed} passed, ${applied.failed} failed (failures dropped from the profile)`);
            }
          }
        }
        if (config.speed?.enabled && !args.noSpeed) {
          const bin = findSingboxBin(config);
          if (!bin) {
            log.warn("speed test skipped: sing-box binary not found (set SINGBOX_BIN or drop it in ./bin)");
          } else {
            // Only tunnels that are known to carry traffic. Positive results
            // live for the TTL; nodes that failed are retried every run so a
            // transient timeout doesn't hide a good node for hours.
            const candidates = store.entries.filter((entry) => {
              if (entry.alive === false || freshRealDelay(entry) === null) return false;
              const speed = freshSpeed(entry);
              return speed == null || speed < config.speed.minMbps ||
                (entry.realDelay?.reliability < 0.85 && Date.now() - Date.parse(entry.speed.at) > 3600000);
            });
            if (!candidates.length) {
              log.info("speed: every usable node already has a fresh measurement");
            } else {
              const chunkSize = config.speed.chunkSize ?? 60;
              const speedResults = new Map();
              const startedAt = new Date().toISOString();
              for (let index = 0; index < candidates.length; index += chunkSize) {
                const chunk = candidates.slice(index, index + chunkSize);
                const measured = await speedTest(chunk, {
                  ...config.speed,
                  bin,
                  portBase: (config.speed.portBase ?? 20000) + index,
                });
                for (const [key, value] of measured.results) speedResults.set(key, value);
              }
              const applied = applySpeed(store.entries, { results: speedResults, startedAt }, config.speed);
              if (applied.applied) {
                log.info(
                  `speed: ${applied.passed} node(s) >= ${config.speed.minMbps} Mbps, ${applied.failed} unusably slow ` +
                    `(median ${applied.median} Mbps; slow ones dropped from the profile)`
                );
              } else if (!speedResults.size) {
                log.warn("speed: no node could be measured; keeping the existing measurements");
              }
            }
          }
        }
      }
      if (!args.dryRun) saveStore(config, store);
    } else {
      log.info("build-only mode: skipping the channel fetch");
    }
  } finally {
    if (converter) converter.close();
  }

  if (args.dryRun) {
    log.info("dry run: dist files were not written");
    return;
  }

  const stats = writeOutputs(config, store.entries);
  log.info(
    `wrote ${stats.totalOutbounds} outbound(s) ${JSON.stringify(stats.byProtocol)} -> ${config.outputDir}/singbox.json`
  );

  if (stats.urls) {
    log.info(`sing-box profile URL : ${stats.urls.singbox}`);
    log.info(`generic subscription : ${stats.urls.subscription}`);
  } else {
    log.info('set "repo": "owner/name" in config.json (or run in GitHub Actions) to print subscription URLs');
  }

  const totalAdded = feed.added + local.added + text.added;
  log.info(
    `done: ${feed.processed + local.processed} file(s) converted, ${totalAdded} new config(s) added, ${
      feed.failures + local.failures
    } failure(s)`
  );
}

main().catch((error) => {
  log.error(error.stack || error.message);
  process.exitCode = 1;
});
