// Screenshots the simulator's HTML pages with Playwright (Chromium), deviceScaleFactor 2.
//   NODE_PATH=/opt/node-tools/node_modules node tools/uisim/capture.js <manifest.json>
// manifest: [{ "html": "abs/path.html", "png": "abs/path.png", "w": 844, "h": 390 }, ...]
const fs = require("fs");
const { chromium } = require("playwright");

(async () => {
  let list = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
  if (!Array.isArray(list)) list = Object.values(list);
  const browser = await chromium.launch();
  const contexts = {};
  let n = 0;
  for (const item of list) {
    const key = `${item.w}x${item.h}`;
    if (!contexts[key]) contexts[key] = await browser.newContext({ viewport: { width: item.w, height: item.h }, deviceScaleFactor: item.dsf || 2 });
    const page = await contexts[key].newPage();
    await page.goto("file://" + item.html);
    await page.evaluate(() => document.fonts.ready);
    await page.screenshot({ path: item.png, clip: { x: 0, y: 0, width: item.w, height: item.h } });
    await page.close();
    n++;
  }
  await browser.close();
  console.log(`captured ${n} screenshots`);
})().catch((e) => { console.error(e); process.exit(1); });
