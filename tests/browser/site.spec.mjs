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
