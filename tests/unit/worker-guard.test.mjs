import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { beforeEach, mock, test } from "node:test";

const require = createRequire(import.meta.url);
const { SILENCE_LIMIT_MS, AFTER_UPLOAD_SILENCE_LIMIT_MS, createGuardedRequest, install } = require("../../docker/nginx/page/worker-guard.js");

// Stands in for the browser's XMLHttpRequest. Tests drive it with reply().
class FakeRequest {
  static last = null;
  constructor() {
    this.status = 0;
    this.upload = {};
    this.responseType = "";
    this.responseText = "";
    this.headers = {};
    this.wasAborted = false;
    FakeRequest.last = this;
  }
  open(method, url) {
    this.opened = { method, url };
  }
  setRequestHeader(name, value) {
    this.headers[name] = value;
  }
  send(body) {
    this.sent = body;
  }
  abort() {
    this.wasAborted = true;
  }
  reply(status, bytes = 0) {
    this.status = status;
    if (bytes > 0) this.onprogress({ loaded: bytes });
    this.onload({});
  }
}

let failures;
let events;
let request;
let native;

beforeEach(() => {
  mock.timers.reset();
  mock.timers.enable({ apis: ["setTimeout"] });
  failures = [];
  events = [];
  const GuardedRequest = createGuardedRequest(FakeRequest, (kind) => failures.push(kind));
  request = new GuardedRequest();
  native = FakeRequest.last;
  request.onload = () => events.push("load");
  request.onerror = () => events.push("error");
  request.onprogress = (event) => events.push(`progress ${event.loaded}`);
  request.open("GET", "backend/garbage.php");
  request.responseType = "arraybuffer";
  request.send();
});

test("a 200 reply passes through, with its data", () => {
  native.responseText = "answer";
  native.reply(200, 5000);
  assert.deepEqual(events, ["progress 5000", "load"]);
  assert.deepEqual(failures, []);
  assert.equal(request.status, 200);
  assert.equal(request.responseText, "answer");
  assert.equal(native.responseType, "arraybuffer");
  assert.equal(request.responseType, "arraybuffer");
  assert.deepEqual(native.opened, { method: "GET", url: "backend/garbage.php" });
});

for (const [status, kind] of [
  [429, "rate-limited"],
  [502, "unreachable"],
  [504, "unreachable"],
]) {
  test(`a ${status} reply is a failure and its bytes are not counted`, () => {
    native.reply(status, 170);
    assert.deepEqual(events, ["error"]);
    assert.deepEqual(failures, [kind]);
  });
}

test("a network error is reported once", () => {
  native.onerror();
  native.onerror();
  assert.deepEqual(events, ["error"]);
  assert.deepEqual(failures, ["unreachable"]);
});

test("a request that goes silent is aborted and reported", () => {
  mock.timers.tick(SILENCE_LIMIT_MS - 1);
  assert.deepEqual(events, []);
  mock.timers.tick(1);
  assert.deepEqual(events, ["error"]);
  assert.deepEqual(failures, ["unreachable"]);
  assert.equal(native.wasAborted, true);
});

test("a slow request that keeps moving is not a failure", () => {
  native.status = 200;
  for (let loaded = 1; loaded <= 5; loaded += 1) {
    mock.timers.tick(SILENCE_LIMIT_MS - 1);
    native.onprogress({ loaded });
  }
  native.onload({});
  mock.timers.tick(SILENCE_LIMIT_MS * 2);
  assert.equal(events.at(-1), "load");
  assert.deepEqual(failures, []);
});

test("an aborted request reports nothing afterwards", () => {
  request.abort();
  native.status = 200;
  native.onprogress({ loaded: 10 });
  native.upload.onprogress({ loaded: 10 });
  native.upload.onload({});
  native.onload({});
  native.onerror();
  mock.timers.tick(SILENCE_LIMIT_MS * 2);
  assert.deepEqual(events, []);
  assert.deepEqual(failures, []);
  assert.equal(native.wasAborted, true);
});

test("an upload reports progress, and its failure reaches the upload handler", () => {
  request.onerror = null;
  request.upload.onprogress = (event) => events.push(`upload ${event.loaded}`);
  request.upload.onload = () => events.push("uploaded");
  request.upload.onerror = () => events.push("upload error");
  request.setRequestHeader("Content-Encoding", "identity");
  native.upload.onprogress({ loaded: 300 });
  native.upload.onload({});
  native.reply(429);
  assert.deepEqual(events, ["upload 300", "uploaded", "upload error"]);
  assert.deepEqual(failures, ["rate-limited"]);
  assert.deepEqual(native.headers, { "Content-Encoding": "identity" });
});

test("an upload that waits in the network buffer is not a failure, but endless silence is", () => {
  request.send("data");
  native.upload.onprogress({ loaded: 5 });
  native.upload.onload({});
  mock.timers.tick(AFTER_UPLOAD_SILENCE_LIMIT_MS - 1);
  assert.deepEqual(failures, []);
  assert.equal(native.wasAborted, false);
  mock.timers.tick(1);
  assert.deepEqual(failures, ["unreachable"]);
  assert.equal(native.wasAborted, true);
});

test("the first ping after an upload may wait for the upload's leftovers", () => {
  request.abort();
  const GuardedRequest = createGuardedRequest(FakeRequest, (kind) => failures.push(kind));
  const upload = new GuardedRequest();
  upload.send("data");
  FakeRequest.last.upload.onprogress({ loaded: 5 });
  upload.abort();
  const ping = new GuardedRequest();
  ping.onload = () => events.push("ping answered");
  ping.send();
  mock.timers.tick(AFTER_UPLOAD_SILENCE_LIMIT_MS - 1);
  assert.deepEqual(failures, []);
  FakeRequest.last.reply(200);
  assert.deepEqual(events, ["ping answered"]);
  const deadPing = new GuardedRequest();
  deadPing.send();
  mock.timers.tick(AFTER_UPLOAD_SILENCE_LIMIT_MS);
  assert.deepEqual(failures, ["unreachable"]);
});

test("an upload that never starts moving fails after the short limit", () => {
  request.send("data");
  mock.timers.tick(SILENCE_LIMIT_MS);
  assert.deepEqual(failures, ["unreachable"]);
});

test("the upload limit is longer than the whole upload test", () => {
  const settings = require("../../docker/nginx/page/settings.json");
  assert.ok(AFTER_UPLOAD_SILENCE_LIMIT_MS > settings.time_ul_max * 1000);
});

test("in the worker, LibreSpeed is loaded and status messages carry the reason", () => {
  const sent = [];
  const loaded = [];
  const scope = {
    XMLHttpRequest: FakeRequest,
    postMessage: (message) => sent.push(message),
    importScripts: (file) => loaded.push(file),
  };
  install(scope);
  assert.deepEqual(loaded, ["librespeed_worker.js"]);
  assert.notEqual(scope.XMLHttpRequest, FakeRequest);

  scope.postMessage('{"testState":1}');
  const send = () => {
    const guarded = new scope.XMLHttpRequest();
    guarded.send();
    return FakeRequest.last;
  };
  send().reply(429);
  send().reply(502);
  scope.postMessage('{"testState":3}');

  assert.equal(sent[0], '{"testState":1}');
  // Rate limiting explains the later 502, so it stays the reason.
  assert.deepEqual(JSON.parse(sent[1]), { testState: 3, failure: "rate-limited" });
});
