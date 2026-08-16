#!/usr/bin/env node
// Boot + smoke + performance test for the exported XenoHeart web build.
//
// Usage: node tools/browser_test.mjs <build_dir> [--screens <dir>]
//   1. Serves <build_dir> over HTTP with correct MIME types.
//   2. Boot check: page loads with zero console errors and window.__xh_booted.
//   3. Gameplay smoke: simulated input (rotate / pause) works.
//   4. Perf check: ?perftest=1 spawns 20 enemies; FPS must average >= 55.
//
// Requires playwright to be importable (PLAYWRIGHT_DIR env or node_modules).

import http from "node:http";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { createRequire } from "node:module";

const require = createRequire(
  process.env.PLAYWRIGHT_DIR
    ? path.join(process.env.PLAYWRIGHT_DIR, "package.json")
    : import.meta.url,
);
const { chromium } = require("playwright");

const buildDir = process.argv[2];
if (!buildDir) {
  console.error("usage: node tools/browser_test.mjs <build_dir> [--screens <dir>]");
  process.exit(2);
}
const screensIdx = process.argv.indexOf("--screens");
const screensDir = screensIdx > 0 ? process.argv[screensIdx + 1] : null;
// CI runners without a GPU fall back to SwiftShader software rendering where
// FPS numbers are meaningless — pass --min-fps 0 there (boot/error/persistence
// checks still run at full strength). Local default assumes real hardware.
const minFpsIdx = process.argv.indexOf("--min-fps");
const minFps = minFpsIdx > 0 ? Number(process.argv[minFpsIdx + 1]) : 55;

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
const port = server.address().port;
const base = `http://127.0.0.1:${port}/`;
console.log(`serving ${buildDir} at ${base}`);

// Prefer real-GPU WebGL (ANGLE/Vulkan) so the FPS check reflects actual
// hardware; --enable-unsafe-swiftshader keeps a software fallback working
// on machines without a GPU (there the FPS bar is meaningless — see docs).
const browser = await chromium.launch({
  args: [
    "--use-angle=vulkan",
    "--enable-features=Vulkan",
    "--ignore-gpu-blocklist",
    "--enable-unsafe-swiftshader",
  ],
});
let failures = 0;
const fail = (msg) => {
  failures++;
  console.error(`FAIL: ${msg}`);
};
const pass = (msg) => console.log(`ok: ${msg}`);

async function openPage(url) {
  const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
  const errors = [];
  page.on("console", (msg) => {
    if (msg.type() === "error") errors.push(msg.text());
  });
  page.on("pageerror", (err) => errors.push(String(err)));
  await page.goto(url);
  return { page, errors };
}

// --- 1. Boot check -----------------------------------------------------------
{
  const { page, errors } = await openPage(base);
  try {
    await page.waitForFunction("window.__xh_booted === true", null, { timeout: 60000 });
    pass("game booted (window.__xh_booted)");
  } catch {
    fail("game did not boot within 60s");
  }
  // Let a few ticks run so runtime errors would surface.
  await page.waitForTimeout(4000);
  if (errors.length === 0) pass("zero console errors during boot + first ticks");
  else fail(`console errors: ${JSON.stringify(errors.slice(0, 5), null, 2)}`);

  // --- 2. Input smoke: rotation + pause keys must not throw ---------------
  await page.keyboard.press("KeyD");
  await page.keyboard.press("KeyA");
  await page.keyboard.press("KeyP");
  await page.waitForTimeout(700);
  await page.keyboard.press("KeyP");
  await page.waitForTimeout(1500);
  if (errors.length === 0) pass("input smoke (rotate/pause) clean");
  else fail(`console errors after input: ${JSON.stringify(errors.slice(0, 5))}`);

  if (screensDir) {
    await page.screenshot({ path: path.join(screensDir, "boot.png") });
    await page.keyboard.press("KeyP");
    await page.waitForTimeout(500);
    await page.screenshot({ path: path.join(screensDir, "paused.png") });
    console.log(`screenshots saved to ${screensDir}`);
  }
  await page.close();
}

// --- 3. Save persistence across reloads (localStorage backend) ---------------
{
  const { page, errors } = await openPage(base);
  try {
    await page.waitForFunction("window.__xh_booted === true", null, { timeout: 60000 });
    const seedBefore = await page.evaluate("window.__xh_seed");
    await page.waitForTimeout(1500);
    await page.keyboard.press("KeyP"); // pausing saves the game
    await page.waitForTimeout(500);
    const stored = await page.evaluate("localStorage.getItem('xenoheart_save_v1')");
    if (stored && stored.startsWith("b64:")) pass("save written to localStorage on pause");
    else fail(`localStorage save missing/malformed: ${String(stored).slice(0, 40)}`);
    await page.reload();
    await page.waitForFunction("window.__xh_booted === true", null, { timeout: 60000 });
    const seedAfter = await page.evaluate("window.__xh_seed");
    if (seedBefore === seedAfter) pass(`same world after reload (seed ${seedAfter})`);
    else fail(`world seed changed after reload: ${seedBefore} -> ${seedAfter}`);
    if (errors.length > 0) fail(`persistence console errors: ${JSON.stringify(errors.slice(0, 5))}`);
  } catch (e) {
    fail(`persistence check crashed: ${e}`);
  }
  await page.close();
}

// --- 4. Performance with 20 enemies -----------------------------------------
{
  const { page, errors } = await openPage(base + "?perftest=1");
  try {
    await page.waitForFunction("window.__xh_booted === true", null, { timeout: 60000 });
  } catch {
    fail("perftest page did not boot");
  }
  await page.waitForTimeout(3000); // warm-up
  const samples = [];
  for (let i = 0; i < 10; i++) {
    await page.waitForTimeout(500);
    samples.push(await page.evaluate("window.__xh_fps ?? 0"));
  }
  const enemies = await page.evaluate("window.__xh_enemies ?? 0");
  const avg = samples.reduce((a, b) => a + b, 0) / samples.length;
  console.log(`fps samples: ${samples.join(", ")} (avg ${avg.toFixed(1)}), enemies: ${enemies}`);
  if (enemies >= 20) pass(`${enemies} enemies active`);
  else fail(`expected >= 20 enemies, got ${enemies}`);
  if (avg >= minFps) pass(`average FPS ${avg.toFixed(1)} >= ${minFps} with ${enemies} enemies`);
  else fail(`average FPS ${avg.toFixed(1)} < ${minFps}`);
  if (screensDir) {
    await page.screenshot({ path: path.join(screensDir, "perftest.png") });
  }
  if (errors.length > 0) fail(`perftest console errors: ${JSON.stringify(errors.slice(0, 5))}`);
  await page.close();
}

await browser.close();
server.close();
if (failures > 0) {
  console.error(`\n${failures} browser check(s) FAILED`);
  process.exit(1);
}
console.log("\nALL BROWSER CHECKS PASSED");
