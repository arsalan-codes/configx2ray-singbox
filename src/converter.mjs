import { readFileSync } from "node:fs";
import { webcrypto } from "node:crypto";
import { JSDOM, VirtualConsole } from "jsdom";
import { log } from "./util.mjs";

/**
 * Drives the offline NPVT converter (thelouismahdi.github.io/npvt-terminal-converter)
 * inside jsdom. The page is a single self-contained HTML file, so conversion stays
 * local: nothing is uploaded anywhere.
 */
export function createConverter(converterHtmlPath) {
  const html = readFileSync(converterHtmlPath, "utf8");

  const virtualConsole = new VirtualConsole();
  virtualConsole.on("jsdomError", (error) => log.debug(`converter runtime: ${error.message}`));

  const dom = new JSDOM(html, {
    runScripts: "dangerously",
    pretendToBeVisual: true,
    virtualConsole,
    url: "https://thelouismahdi.github.io/npvt-terminal-converter/Index.html",
    beforeParse(window) {
      Object.defineProperty(window, "crypto", { value: webcrypto, configurable: true });
      window.TextEncoder = TextEncoder;
      window.TextDecoder = TextDecoder;
      window.structuredClone = structuredClone;
      window.matchMedia = () => ({
        matches: false,
        addEventListener() {},
        removeEventListener() {},
        addListener() {},
        removeListener() {},
      });
    },
  });

  const { window } = dom;
  if (typeof window.smartRecognizeText !== "function") {
    throw new Error("converter page did not expose smartRecognizeText (vendor file corrupted?)");
  }

  return {
    /**
     * @returns {{kind:string,label:string,links:string[],notes:string[]}}
     */
    convert(text, name = "config") {
      const record = window.smartRecognizeText(text, name);
      return {
        kind: record.kind,
        label: record.label,
        links: Array.isArray(record.links) ? record.links.filter(Boolean) : [],
        notes: Array.isArray(record.notes) ? record.notes : [],
      };
    },
    close() {
      window.close();
    },
  };
}
