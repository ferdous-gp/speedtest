// The page in real browsers. tests/integration/browser.sh runs one tag at a time
// and puts the servers in the state that each tag needs.
import { expect, test } from "@playwright/test";

const TEST_LENGTH_MS = 60_000;
const UNREACHABLE = "could not be reached or stopped answering";
const RATE_LIMITED = "Too many tests from your address";

const startButton = (page) => page.locator("#start-button");
const message = (page) => page.getByTestId("speedtest-status-message");
const gauges = (page) => page.locator(".gauge-layout");

async function openPage(page) {
  await page.goto("/");
  await expect(startButton(page)).toHaveText("Let's start");
}

async function screenshot(page, info, name) {
  await page.screenshot({ path: `/reports/${name}-${info.project.name}.png`, fullPage: true });
}

async function expectErrorWithoutNumbers(page, info, text, name) {
  await expect(message(page)).toBeVisible({ timeout: TEST_LENGTH_MS });
  await expect(message(page)).toContainText(text);
  await expect(gauges(page)).toBeHidden();
  // The visitor can try again.
  await expect(startButton(page)).toHaveText("Let's start");
  await expect(gauges(page)).toBeHidden();
  await screenshot(page, info, name);
}

test("a full test shows four results and is never refused @normal", async ({ page, context }, info) => {
  const refused = [];
  page.on("response", (response) => {
    if (response.status() === 429) refused.push(response.url());
  });
  await openPage(page);
  await expect(page.getByTestId("site-note")).toContainText("200 Mbit/s");
  await expect(page.getByTestId("site-note")).toContainText("14 days");
  await expect(page.locator('a[href*="stability"]')).toHaveCount(0);

  await startButton(page).click();
  await expect(startButton(page)).toHaveText("Restart", { timeout: TEST_LENGTH_MS });

  await expect(message(page)).toBeHidden();
  const results = {};
  for (const id of ["download-speed", "upload-speed", "ping", "jitter"]) {
    const value = page.locator(`#${id}`);
    await expect(value).toBeVisible();
    results[id] = Number(await value.textContent());
  }
  console.log(`${info.project.name}: ${JSON.stringify(results)}`);
  expect(results["download-speed"]).toBeGreaterThan(0);
  // LibreSpeed adds 6 percent for network overhead to what it counts.
  expect(results["download-speed"]).toBeLessThan(225);
  expect(results["upload-speed"]).toBeGreaterThan(0);
  expect(results.ping).toBeGreaterThan(0);
  expect(results.jitter).toBeGreaterThanOrEqual(0);
  await expect(page.locator("#share-results")).toBeHidden();
  expect(refused).toEqual([]);
  await screenshot(page, info, "normal");

  await page.reload();
  await expect(startButton(page)).toHaveText("Let's start");
  await expect(page.locator("#download-speed")).toHaveText("00");
  await expect(page.locator("#upload-speed")).toHaveText("00");
  await expect(page.locator("#ping")).toBeHidden();
  const stored = await page.evaluate(() => localStorage.length + sessionStorage.length);
  expect(stored).toBe(0);
  expect(await context.cookies()).toEqual([]);
});

// Lowest contrast of all visible text, by the WCAG formula. 4.5 is the usual minimum.
function weakestText() {
  const parse = (color) => {
    const [r, g, b, a = 1] = color.match(/[\d.]+/g).map(Number);
    return { rgb: [r, g, b], a };
  };
  const luminance = (rgb) => {
    const [r, g, b] = rgb.map((v) => (v / 255 <= 0.04045 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4));
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  };
  const contrast = (one, two) => {
    const [dark, light] = [luminance(one), luminance(two)].sort((x, y) => x - y);
    return (light + 0.05) / (dark + 0.05);
  };
  // Every colour that can be behind the text; a gradient has several.
  const backgrounds = (element) => {
    for (let e = element; e; e = e.parentElement) {
      const style = getComputedStyle(e);
      const stops = style.backgroundImage.match(/rgba?\([^)]+\)/g);
      if (stops) return stops.map((stop) => parse(stop).rgb);
      if (style.backgroundImage !== "none") return [[127, 127, 127]];
      if (parse(style.backgroundColor).a === 1) return [parse(style.backgroundColor).rgb];
    }
    return [[255, 255, 255]];
  };
  let weakest = { ratio: 21, text: "", count: 0 };
  for (const element of document.querySelectorAll("body *")) {
    const text = [...element.childNodes].filter((n) => n.nodeType === 3).map((n) => n.textContent.trim()).join("");
    if (!text || !element.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })) continue;
    let opacity = 1;
    for (let e = element; e; e = e.parentElement) opacity *= Number(getComputedStyle(e).opacity);
    const color = parse(getComputedStyle(element).color);
    const alpha = color.a * opacity;
    for (const behind of backgrounds(element)) {
      const seen = color.rgb.map((v, i) => v * alpha + behind[i] * (1 - alpha));
      const ratio = contrast(seen, behind);
      if (ratio < weakest.ratio) weakest = { ...weakest, ratio, text: text.slice(0, 40) };
    }
    weakest.count += 1;
  }
  return weakest;
}

test("all text is readable, on a computer and a phone @theme", async ({ page }, info) => {
  for (const [name, size] of [["computer", { width: 1280, height: 800 }], ["phone", { width: 390, height: 844 }]]) {
    await page.setViewportSize(size);
    await openPage(page);
    await expect(page).toHaveTitle("Speedtest");
    await expect(page.locator("header")).toHaveText("Speedtest");
    expect(await page.content()).not.toContain("Free and Open Source Speedtest");
    expect(await page.content()).not.toContain("No Flash");
    expect(await page.locator("header img").evaluate((image) => image.naturalWidth)).toBeGreaterThan(0);
    await expect(page.getByRole("link", { name: "Powered by LibreSpeed" })).toBeVisible();
    await expect(page.locator("html")).toHaveCSS("background-image", "none");
    // The button fades in and the page only then has all its text.
    await page.waitForTimeout(500);
    const idle = await page.evaluate(weakestText);
    console.log(`${info.project.name}, ${name}: ${JSON.stringify(idle)}`);
    expect(idle.count).toBeGreaterThan(5);
    expect(idle.ratio, idle.text).toBeGreaterThanOrEqual(4.5);
    expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(1);
    const arcs = await page.evaluate(() =>
      ["download", "upload"].map((id) => {
        const gauge = document.getElementById(`${id}-gauge`);
        const wasEnabled = gauge.classList.contains("enabled");
        gauge.classList.add("enabled");
        const color = getComputedStyle(gauge.querySelector(".progress"), "::after").borderTopColor;
        gauge.classList.toggle("enabled", wasEnabled);
        return color;
      }),
    );
    expect(arcs).toEqual(["rgb(0, 120, 207)", "rgb(25, 170, 248)"]);
    // Nothing invisible may push the button away from the site's name.
    const siteName = await page.locator(".site-name").boundingBox();
    const button = await startButton(page).boundingBox();
    expect(button.y - (siteName.y + siteName.height)).toBeLessThanOrEqual(80);
    await screenshot(page, info, `theme-${name}`);
  }
  await startButton(page).click();
  await expect(page.locator("#download-speed")).not.toHaveText("00", { timeout: 10_000 });
  const running = await page.evaluate(weakestText);
  console.log(`${info.project.name}, running: ${JSON.stringify(running)}`);
  expect(running.ratio, running.text).toBeGreaterThanOrEqual(4.5);
  await startButton(page).click();
});

test("a slow upload over a long distance is not mistaken for a dead server @slowupload", async ({ page }, info) => {
  await openPage(page);
  await startButton(page).click();
  await expect(startButton(page)).toHaveText("Abort");
  // Either end of the test, so that a failure shows its message and not a timeout.
  await expect(startButton(page)).not.toHaveText("Abort", { timeout: TEST_LENGTH_MS });
  await expect(message(page)).toBeHidden();
  await expect(startButton(page)).toHaveText("Restart");
  const upload = Number(await page.locator("#upload-speed").textContent());
  const ping = Number(await page.locator("#ping").textContent());
  console.log(`${info.project.name}: upload ${upload} Mbit/s, ping ${ping} ms`);
  expect(upload).toBeGreaterThan(0);
  expect(ping).toBeGreaterThan(200);
});

test("a test can be stopped and started again @abort", async ({ page }) => {
  await openPage(page);
  await startButton(page).click();
  await expect(startButton(page)).toHaveText("Abort");
  await expect(page.locator("#download-speed")).not.toHaveText("00", { timeout: 10_000 });
  await startButton(page).click();
  await expect(startButton(page)).toHaveText("Let's start");
  await expect(message(page)).toBeHidden();
  await startButton(page).click();
  await expect(startButton(page)).toHaveText("Abort");
});

test("a rate-limited visitor sees why @limited", async ({ page, request }, info) => {
  await openPage(page);
  const statuses = [];
  for (let n = 0; n < 20; n += 1) {
    statuses.push((await request.head(`/backend/garbage.php?n=${n}`)).status());
  }
  expect(statuses).toContain(429);
  await startButton(page).click();
  await expectErrorWithoutNumbers(page, info, RATE_LIMITED, "limited");
});

test("an unreachable backend shows an error @unreachable", async ({ page }, info) => {
  await openPage(page);
  await startButton(page).click();
  await expectErrorWithoutNumbers(page, info, UNREACHABLE, "unreachable");
});

test("a lost connection shows an error @unreachable", async ({ page, context }, info) => {
  await openPage(page);
  await context.setOffline(true);
  await startButton(page).click();
  await expectErrorWithoutNumbers(page, info, UNREACHABLE, "offline");
});

test("a backend that never answers shows an error @stalled", async ({ page }, info) => {
  await openPage(page);
  await startButton(page).click();
  const started = Date.now();
  await expect(message(page)).toBeVisible({ timeout: 20_000 });
  // A quick error would mean that the backend was not silent, so nothing was tested.
  expect(Date.now() - started).toBeGreaterThan(5_000);
  await expectErrorWithoutNumbers(page, info, UNREACHABLE, "stalled");
});

test("the page loads in under 2 seconds at 50 Mbit/s @pagespeed", async ({ page }, info) => {
  await page.goto("/", { waitUntil: "load" });
  const milliseconds = await page.evaluate(
    () => performance.getEntriesByType("navigation")[0].loadEventStart,
  );
  console.log(`${info.project.name}: page loaded in ${Math.round(milliseconds)} ms`);
  expect(milliseconds).toBeGreaterThan(0);
  expect(milliseconds).toBeLessThan(2000);
});
