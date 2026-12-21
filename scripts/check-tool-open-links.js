#!/usr/bin/env node
// Real-browser check that a tool page's "Open" links carry the page's address
// fragment (issue #5921). A tool such as the Claude Memory Map keeps its state in
// the fragment and mirrors it into this page's address with history.replaceState,
// so a link shared from a desktop must reopen the same state on a phone, where the
// frame is hidden and .tool-open-phone is the only way in. Not a CI lane: this repo
// vendors no Node toolchain, so Playwright comes from the platform harness checkout
// (or any install that ships a browser).
//
//   bundle exec jekyll build -d /tmp/site          # then serve /tmp/site
//   PLAYWRIGHT_MODULE=<harness>/e2e/node_modules/playwright \
//     node scripts/check-tool-open-links.js http://127.0.0.1:<port>
// BROWSER_ENGINE=webkit (or firefox) picks another engine; the default is chromium.
"use strict";

const base = (process.argv[2] || "").replace(/\/$/, "");
if (!base) {
  console.error("usage: check-tool-open-links.js <site base URL>");
  process.exit(2);
}
const playwright = require(process.env.PLAYWRIGHT_MODULE || "playwright");
const engine = playwright[process.env.BROWSER_ENGINE || "chromium"];

const TOOL = "/tools/claude-memory-map/";
const ASSET = "/assets/tools/claude-memory-map/";
const failures = [];
let checks = 0;
function expect(cond, msg) {
  checks += 1;
  console.log(`  ${cond ? "ok  " : "FAIL"} ${msg}`);
  if (!cond) failures.push(msg);
}

(async () => {
  const browser = await engine.launch();
  try {
    // Phone: the frame is hidden; the prominent link is the only way in.
    {
      console.log("phone 393x852");
      const ctx = await browser.newContext({ viewport: { width: 393, height: 852 } });
      const page = await ctx.newPage();
      const shared = "#mode=sources&src=agents_md";
      await page.goto(base + TOOL + shared);
      const link = page.locator("a.tool-open-phone");
      expect(await link.isVisible(), "the phone open link is visible");
      await Promise.all([page.waitForURL((u) => u.pathname === ASSET), link.click()]);
      const u = new URL(page.url());
      expect(u.pathname === ASSET, `tapping it opens ${ASSET} (got ${u.pathname})`);
      expect(u.hash === shared, `the shared fragment survives the tap (got ${JSON.stringify(u.hash)})`);

      // No fragment on the page means none on the link either.
      await page.goto(base + TOOL);
      await Promise.all([page.waitForURL((v) => v.pathname === ASSET), page.locator("a.tool-open-phone").click()]);
      expect(new URL(page.url()).hash === "", "a page with no fragment opens the asset with none");
      await ctx.close();
    }

    // Desktop: the frame mirrors every change into this page's address with
    // replaceState, which fires no hashchange, so the link must read the fragment
    // when it is used, not at load.
    {
      console.log("desktop 1920x1080");
      const ctx = await browser.newContext({ viewport: { width: 1920, height: 1080 } });
      const page = await ctx.newPage();
      const shared = "#mode=sources&src=agents_md";
      await page.goto(base + TOOL + shared);
      const frame = await (await page.waitForSelector(".tool-embed iframe")).contentFrame();
      await frame.waitForFunction(
        () => location.pathname.endsWith("/claude-memory-map/") && document.body?.dataset.ready === "1");
      expect((await page.evaluate(() => location.hash)) === shared,
        "the framed tool keeps the shared fragment in the page's address");
      const full = page.locator("a.tool-open-full");
      expect(await full.isVisible(), "the full-screen link is visible");
      const [popup] = await Promise.all([ctx.waitForEvent("page"), full.click()]);
      await popup.waitForURL((u) => u.pathname === ASSET);
      const got = new URL(popup.url());
      expect(got.hash === shared,
        `"Open full screen" by click carries the shared fragment (got ${JSON.stringify(got.hash)})`);
      await popup.close();

      // A pick made inside the frame after load reaches the link.
      await frame.evaluate(() => window.MM.setView("constellation"));
      const later = await page.evaluate(() => location.hash);
      expect(later.includes("view=constellation"), `the frame mirrored its new view (${later})`);
      await full.focus();
      const [popup2] = await Promise.all([ctx.waitForEvent("page"), page.keyboard.press("Enter")]);
      await popup2.waitForURL((u) => u.pathname === ASSET);
      const got2 = new URL(popup2.url());
      expect(got2.hash === later,
        `"Open full screen" by keyboard carries the newest fragment (got ${JSON.stringify(got2.hash)})`);
      await ctx.close();
    }
  } finally {
    await browser.close();
  }
  console.log(`${checks - failures.length}/${checks} checks passed`);
  process.exit(failures.length ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
