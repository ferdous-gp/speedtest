import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { beforeEach, mock, test } from "node:test";

const require = createRequire(import.meta.url);
const status = require("../../docker/nginx/page/status.js");

const GOOD = {
  testState: 4,
  dlStatus: "180.12",
  ulStatus: "55.10",
  pingStatus: "12.00",
  jitterStatus: "0.00",
  clientIp: "203.0.113.10",
};

// Stands in for the parts of the browser page that status.js uses.
function fakeDocument() {
  const box = { textContent: "", hidden: true };
  const classes = new Set();
  return {
    box,
    classes,
    getElementById: () => box,
    documentElement: { classList: { add: (c) => classes.add(c), remove: (c) => classes.delete(c) } },
  };
}

// Has the same start, abort and callback behaviour as LibreSpeed's Speedtest.
function fakeSpeedtest() {
  function Speedtest() {
    this.settings = {};
    this.state = 0;
  }
  Speedtest.prototype = {
    getState() {
      return this.state;
    },
    setParameter(name, value) {
      this.settings[name] = value;
    },
    start() {
      if (this.state === 3) throw "Test already running";
      this.state = 3;
      this.worker = {
        listeners: {},
        addEventListener(name, listener) {
          this.listeners[name] = listener;
        },
      };
    },
    abort() {
      this.finish(true);
    },
    finish(aborted) {
      if (this.state !== 3) return;
      this.state = 4;
      this.onend(aborted);
    },
    report(data) {
      this.worker.listeners.message?.({});
      this.onupdate(data);
      if (data.testState >= 4) this.finish(data.testState === 5);
    },
  };
  return Speedtest;
}

let document;
let speedtest;
let updates;
let ends;
let pageHidden;

beforeEach(() => {
  mock.timers.reset();
  mock.timers.enable({ apis: ["setTimeout"] });
  document = fakeDocument();
  pageHidden = false;
  const Speedtest = fakeSpeedtest();
  status.guardSpeedtest(Speedtest, status.createView(document), () => pageHidden);
  speedtest = new Speedtest();
  updates = [];
  ends = [];
  speedtest.onupdate = (data) => updates.push(data);
  speedtest.onend = (aborted) => ends.push(aborted);
});

const numbersShown = (list) => list.some((data) => Number(data.dlStatus) > 0);

test("normal results reach the page unchanged and no message appears", () => {
  speedtest.start();
  speedtest.report({ ...GOOD, testState: 1, ulStatus: "", pingStatus: "", jitterStatus: "" });
  speedtest.report(GOOD);
  assert.deepEqual(updates.at(-1), GOOD);
  assert.deepEqual(ends, [false]);
  assert.equal(document.box.hidden, true);
  assert.equal(document.classes.has("speedtest-failed"), false);
});

for (const field of ["dlStatus", "ulStatus", "pingStatus"]) {
  for (const value of ["Fail", "0.00", "", "abc"]) {
    test(`${field} "${value}" at the end shows an error and no numbers`, () => {
      speedtest.start();
      speedtest.report({ ...GOOD, [field]: value });
      assert.equal(document.box.textContent, status.MESSAGES.unreachable);
      assert.equal(document.box.hidden, false);
      assert.equal(document.classes.has("speedtest-failed"), true);
      assert.equal(numbersShown(updates), false);
      assert.deepEqual(ends, [true]);
    });
  }
}

test("a failure in the middle stops the test at once", () => {
  speedtest.start();
  speedtest.report({ ...GOOD, testState: 1, dlStatus: "Fail", ulStatus: "" });
  assert.equal(speedtest.getState(), 4);
  assert.equal(document.box.hidden, false);
});

test("a rate-limited visitor gets a different message", () => {
  speedtest.start();
  speedtest.report({ ...GOOD, testState: 3, ulStatus: "Fail", failure: "rate-limited" });
  assert.equal(document.box.textContent, status.MESSAGES["rate-limited"]);
  assert.notEqual(status.MESSAGES["rate-limited"], status.MESSAGES.unreachable);
});

test("a failed address lookup alone does not spoil good results", () => {
  speedtest.start();
  speedtest.report({ ...GOOD, clientIp: "", failure: "unreachable" });
  assert.equal(document.box.hidden, true);
  assert.deepEqual(ends, [false]);
});

test("a new test clears the message and works again", () => {
  speedtest.start();
  speedtest.report({ ...GOOD, dlStatus: "Fail" });
  speedtest.start();
  assert.equal(document.box.hidden, true);
  assert.equal(document.box.textContent, "");
  assert.equal(document.classes.has("speedtest-failed"), false);
  speedtest.report(GOOD);
  assert.deepEqual(updates.at(-1), GOOD);
  assert.deepEqual(ends, [true, false]);
});

test("a worker that cannot be loaded shows an error", () => {
  speedtest.start();
  speedtest.worker.listeners.error({});
  assert.equal(document.box.textContent, status.MESSAGES.unreachable);
  assert.deepEqual(ends, [true]);
});

test("a worker that stops reporting shows an error, except in a background tab", () => {
  speedtest.start();
  speedtest.report({ ...GOOD, testState: 1 });
  speedtest.worker.listeners.error({});
  assert.equal(document.box.hidden, true, "an error after the first report is LibreSpeed's to handle");
  pageHidden = true;
  mock.timers.tick(status.WORKER_SILENCE_LIMIT_MS);
  assert.equal(document.box.hidden, true);
  pageHidden = false;
  mock.timers.tick(status.WORKER_SILENCE_LIMIT_MS);
  assert.equal(document.box.hidden, false);
});

test("starting twice is still LibreSpeed's own error", () => {
  speedtest.start();
  assert.throws(() => speedtest.start(), (error) => error === "Test already running");
});

test("the settings that matter are applied even if settings.json did not load", () => {
  speedtest.start();
  assert.deepEqual(speedtest.settings, status.REQUIRED_SETTINGS);
  const file = JSON.parse(readFileSync(new URL("../../docker/nginx/page/settings.json", import.meta.url)));
  for (const [name, value] of Object.entries(status.REQUIRED_SETTINGS)) {
    assert.equal(file[name], value, `${name} differs between status.js and settings.json`);
  }
});
