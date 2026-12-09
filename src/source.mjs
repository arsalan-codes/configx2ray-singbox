import { fetchText, log, safeDecodeUri } from "./util.mjs";

const SHARE_LINK_RE =
  /(?:vless|vmess|trojan|ssr|ss|socks5|socks|hysteria2\+realm|hysteria2|hysteria|hy2|tuic|anytls):\/\/[^\s<>"'`\\]+/gi;

const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };

export function decodeEntities(value) {
  return String(value)
    .replace(/&#x([0-9a-f]+);/gi, (_, hex) => String.fromCodePoint(Number.parseInt(hex, 16)))
    .replace(/&#(\d+);/g, (_, dec) => String.fromCodePoint(Number.parseInt(dec, 10)))
    .replace(/&([a-z]+);/gi, (match, name) => ENTITIES[name.toLowerCase()] ?? match);
}

function htmlToText(html) {
  return decodeEntities(
    String(html)
      .replace(/<br\s*\/?>/gi, "\n")
      .replace(/<\/(?:p|div|tg-emoji)>/gi, "\n")
      .replace(/<[^>]+>/g, "")
  )
    .replace(/\r/g, "")
    .replace(/[ \t]+\n/g, "\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

export function extractShareLinks(text) {
  const found = String(text ?? "").match(SHARE_LINK_RE) ?? [];
  const seen = new Set();
  const links = [];
  for (const raw of found) {
    const link = raw.replace(/[.,;:!?)\]}>]+$/, "");
    if (link.length < 20) continue;
    if (seen.has(link)) continue;
    seen.add(link);
    links.push(link);
  }
  return links;
}

function firstTag(block, tag) {
  const match = block.match(new RegExp(`<${tag}[^>]*>([\\s\\S]*?)</${tag}>`, "i"));
  return match ? match[1] : "";
}

function parseItems(xml) {
  const blocks = xml.match(/<item>[\s\S]*?<\/item>/gi) ?? [];
  return blocks.map((block) => {
    const link = decodeEntities(firstTag(block, "link")).trim();
    const title = htmlToText(firstTag(block, "title"));
    const rawDescription = firstTag(block, "description");
    const description = htmlToText(rawDescription);
    const pubDate = decodeEntities(firstTag(block, "pubDate")).trim();

    const files = [];
    const enclosureRe = /<enclosure\b([^>]*)\/?>/gi;
    let match;
    while ((match = enclosureRe.exec(block)) !== null) {
      const attrs = match[1];
      const url = /\burl="([^"]+)"/i.exec(attrs)?.[1];
      if (!url) continue;
      const length = /\blength="(\d+)"/i.exec(attrs)?.[1];
      const type = /\btype="([^"]*)"/i.exec(attrs)?.[1] ?? "";
      files.push({
        url: decodeEntities(url).trim(),
        length: length ? Number.parseInt(length, 10) : 0,
        type,
        name: safeDecodeUri(decodeURIComponent(url.split("/").pop() ?? "file")),
      });
    }

    const postId = Number.parseInt(link.split("/").pop() ?? "", 10);
    const date = Number.isNaN(Date.parse(pubDate)) ? new Date().toISOString() : new Date(pubDate).toISOString();

    return {
      id: Number.isFinite(postId) ? postId : 0,
      url: link,
      title,
      date,
      text: description,
      links: extractShareLinks(description),
      files: files.filter((f) => f.url.startsWith("http")),
    };
  });
}

/**
 * Pull the channel timeline from the RSS mirror (the public t.me/s preview
 * does not expose downloadable document URLs, the mirror does).
 */
export async function fetchPosts(config) {
  const url = `${config.mirrorUrl}?limit=${config.rssLimit}`;
  log.info(`fetching channel feed: ${url}`);
  const xml = await fetchText(url, { retries: 3, timeoutMs: 45000 });
  const posts = parseItems(xml)
    .filter((post) => post.url.includes("t.me"))
    .sort((a, b) => a.id - b.id);
  const withFiles = posts.filter((p) => p.files.length).length;
  const withLinks = posts.filter((p) => p.links.length).length;
  log.info(`feed returned ${posts.length} posts (${withFiles} with attachments, ${withLinks} with text links)`);
  return posts;
}
