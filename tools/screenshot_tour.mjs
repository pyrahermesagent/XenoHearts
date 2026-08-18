#!/usr/bin/env node
// Visual tour of the exported build: opens every pause page and teleports the
// hero to the world's set pieces, saving a screenshot of each.
//
// Usage: node tools/screenshot_tour.mjs <build_dir> <out_dir> [seed]
//
// This is the counterpart to browser_test.mjs. That one asserts the build boots
// and holds 60 fps; this one produces the pictures a human has to look at,
// because "no console errors" says nothing about whether the crafting screen is
// readable or whether a dungeon looks like a dungeon.

import http from "node:http";
import { readFile, mkdir } from "node:fs/promises";
import path from "node:path";
import { createRequire } from "node:module";

const require = createRequire(
  process.env.PLAYWRIGHT_DIR
    ? path.join(process.env.PLAYWRIGHT_DIR, "package.json")
    : import.meta.url,
);
const { chromium } = require("playwright");

const buildDir = process.argv[2];
const outDir = process.argv[3];
const seed = process.argv[4] ?? "20260818";
if (!buildDir || !outDir) {
  console.error("usage: node tools/screenshot_tour.mjs <build_dir> <out_dir> [seed]");
  process.exit(2);
}
await mkdir(outDir, { recursive: true });

const MIME = {
  ".html": "text/html",
  ".js": "text/javascript",
  ".wasm": "application/wasm",
  ".pck": "application/octet-stream",
  ".png": "image/png",
};

const server = http.createServer(async (req, res) => {
  const urlPath = req.url.split("?")[0];
  const file = path.join(buildDir, urlPath === "/" ? "index.html" : urlPath);
  try {
    const data = await readFile(file);
    res.writeHead(200, { "Content-Type": MIME[path.extname(file)] ?? "application/octet-stream" });
    res.end(data);
  } catch {
    res.writeHead(404);
    res.end("not found");
  }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const base = `http://127.0.0.1:${server.address().port}/`;

const browser = await chromium.launch({
  args: [
    "--use-angle=vulkan",
    "--enable-features=Vulkan",
    "--ignore-gpu-blocklist",
    "--enable-unsafe-swiftshader",
  ],
});

const errors = [];
async function open(query) {
  const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
  page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
  page.on("pageerror", (e) => errors.push(String(e)));
  await page.goto(base + query);
  await page.waitForFunction("window.__xh_booted === true", null, { timeout: 60000 });
  await page.waitForTimeout(2500);
  return page;
}

// The world's set pieces, resolved by the feature finder so the tour always
// lands on something real rather than on a guessed coordinate.
const places = JSON.parse(process.env.XH_PLACES ?? "{}");

async function shot(page, name) {
  await page.screenshot({ path: path.join(outDir, `${name}.png`) });
  console.log(`  ${name}.png`);
}

// --- 1. The pause pages ------------------------------------------------------
{
  const page = await open(`?seed=${seed}`);
  // Give the hero something to look at on every page.
  await page.waitForTimeout(6000);
  await page.keyboard.press("KeyP");
  await page.waitForTimeout(600);
  await shot(page, "01-pause");

  // The four radial buttons sit at +-168px from screen centre, and the hero
  // portrait is the fifth affordance in the middle.
  const centre = { x: 640, y: 360 };
  const pages = [
    ["02-character", centre],
    ["03-inventory", { x: centre.x - 168, y: centre.y - 104 }],
    ["04-crafting", { x: centre.x + 168, y: centre.y - 104 }],
    ["05-equipment", { x: centre.x - 168, y: centre.y + 104 }],
    ["06-quests", { x: centre.x + 168, y: centre.y + 104 }],
  ];
  for (const [name, at] of pages) {
    await page.mouse.click(at.x, at.y);
    await page.waitForTimeout(900);
    await shot(page, name);
    // Close via the pause key rather than the Close button: the button's y
    // position depends on how tall the page's content is, so clicking a fixed
    // spot silently misses and the next screenshot shows the previous page.
    await page.keyboard.press("KeyP"); // closes the page and resumes
    await page.waitForTimeout(400);
    await page.keyboard.press("KeyP"); // back to the radial menu
    await page.waitForTimeout(500);
  }
  await page.close();
}

// --- 2. The set pieces -------------------------------------------------------
for (const [name, pos] of Object.entries(places)) {
  const page = await open(`?seed=${seed}&goto=${pos}`);
  await page.waitForTimeout(2500);
  await shot(page, name);
  await page.close();
}

await browser.close();
server.close();
if (errors.length) {
  console.error(`\nconsole errors during the tour:\n${errors.slice(0, 8).join("\n")}`);
  process.exit(1);
}
console.log("\ntour complete, no console errors");
