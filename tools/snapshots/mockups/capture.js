// Captures every mockup with Playwright (Chromium) at phone sizes, deviceScaleFactor 2.
//   node tools/snapshots/mockups/capture.js [outDir]   (default docs/snapshots/screens)
const path = require("path");
const fs = require("fs");
const { chromium } = require("playwright");

const OUT = process.argv[2] || "docs/snapshots/screens";
const PAGE = "file://" + path.resolve(__dirname, "index.html");
const SHOTS = [
  ["build", "landscape"], ["build", "portrait"],
  ["select", "landscape"], ["select", "portrait"],
  ["studio", "landscape"], ["studio", "portrait"],
  ["vote", "landscape"], ["vote", "portrait"],
  ["briefing", "landscape"], ["briefing", "portrait"],
  ["twist", "landscape"], ["twist", "portrait"],
  ["tour", "landscape"], ["tour", "portrait"],
  ["results", "landscape"], ["results", "portrait"], ["results", "landscape", "scroll=250", "results_scrolled"],
  ["standings", "landscape"], ["standings", "portrait"],
  ["preview", "landscape"],
];
(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  const browser = await chromium.launch();
  for (const [s, o, extra, name] of SHOTS) {
    const vp = o === "portrait" ? { width: 390, height: 844 } : { width: 844, height: 390 };
    const ctx = await browser.newContext({ viewport: vp, deviceScaleFactor: 2 });
    const page = await ctx.newPage();
    const errors = [];
    page.on("pageerror", (e) => errors.push(String(e)));
    await page.goto(`${PAGE}?s=${s}&o=${o}${extra ? "&" + extra : ""}`);
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(300);
    const file = path.join(OUT, `${name || s}_${o}.png`);
    await page.screenshot({ path: file });
    console.log(file, errors.length ? "ERRORS: " + errors.join("; ") : "");
    await ctx.close();
  }
  await browser.close();
})();
