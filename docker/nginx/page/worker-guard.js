/*
 * Makes failed requests count as failures in LibreSpeed's worker.
 *
 * LibreSpeed v6.3.3 treats an HTTP 429 or 502 reply to a download or ping as
 * success, and would show made-up numbers. This file is served as
 * speedtest_worker.js. It replaces XMLHttpRequest with a version that reports
 * such replies, and requests that go silent, through onerror. Then it loads
 * LibreSpeed's own worker, unmodified, from librespeed_worker.js.
 */
(function (scope) {
  "use strict";

  // Longest time without any sign of life before a request counts as failed.
  // Shorter than nginx's own 15 seconds, so the visitor is told first.
  const SILENCE_LIMIT_MS = 8000;
  // The limit from the first uploaded byte until the test ends. The browser counts data
  // as sent when the network buffer takes it. On a slow or long connection it needs many
  // more seconds to leave, and the first ping has to wait behind it. This is longer than
  // the whole 12-second upload, and than nginx's 15 seconds, so nginx reports a server
  // that stops answering. A dead one still gives no results, because the ping fails.
  const AFTER_UPLOAD_SILENCE_LIMIT_MS = 20000;
  const RATE_LIMITED = "rate-limited";
  const UNREACHABLE = "unreachable";

  const isSuccess = (status) => status >= 200 && status < 300;
  const failureKind = (status) => (status === 429 ? RATE_LIMITED : UNREACHABLE);

  function createGuardedRequest(NativeRequest, onFailure) {
    // Each test has its own worker, so this starts again with every test.
    let silenceLimitMs = SILENCE_LIMIT_MS;
    // Has the parts of XMLHttpRequest that LibreSpeed's worker uses.
    return class GuardedRequest {
      constructor() {
        this.onload = null;
        this.onerror = null;
        this.onprogress = null;
        this.upload = { onprogress: null, onload: null, onerror: null };
        this._settled = false;
        this._silenceTimer = null;
        this._request = new NativeRequest();
        this._listen();
      }

      get status() {
        return this._request.status;
      }

      get responseText() {
        return this._request.responseText;
      }

      get responseType() {
        return this._request.responseType;
      }

      set responseType(type) {
        this._request.responseType = type;
      }

      open(...details) {
        this._request.open(...details);
      }

      setRequestHeader(name, value) {
        this._request.setRequestHeader(name, value);
      }

      send(body) {
        this._watchForSilence();
        this._request.send(body);
      }

      abort() {
        this._settle();
        this._request.abort();
      }

      _listen() {
        const request = this._request;
        request.onprogress = (event) => {
          if (this._settled) return;
          this._watchForSilence();
          // The body of an error reply is not test data.
          if (isSuccess(request.status) && this.onprogress) this.onprogress(event);
        };
        request.upload.onprogress = (event) => {
          if (this._settled) return;
          silenceLimitMs = AFTER_UPLOAD_SILENCE_LIMIT_MS;
          this._watchForSilence();
          if (this.upload.onprogress) this.upload.onprogress(event);
        };
        request.upload.onload = (event) => {
          if (this._settled) return;
          this._watchForSilence();
          if (this.upload.onload) this.upload.onload(event);
        };
        request.onload = (event) => {
          if (this._settled) return;
          if (!isSuccess(request.status)) {
            this._fail(failureKind(request.status));
            return;
          }
          this._settle();
          if (this.onload) this.onload(event);
        };
        request.onerror = () => this._fail(UNREACHABLE);
      }

      _watchForSilence() {
        clearTimeout(this._silenceTimer);
        this._silenceTimer = setTimeout(() => {
          this._fail(UNREACHABLE);
          this._request.abort();
        }, silenceLimitMs);
      }

      _settle() {
        this._settled = true;
        clearTimeout(this._silenceTimer);
      }

      _fail(kind) {
        if (this._settled) return;
        this._settle();
        onFailure(kind);
        // LibreSpeed listens for upload failures on the upload part only.
        const report = this.onerror || this.upload.onerror;
        if (report) report();
      }
    };
  }

  // Adds the reason of a failure to the status messages the worker sends.
  function addFailure(message, failure) {
    if (failure === null) return message;
    return JSON.stringify({ ...JSON.parse(message), failure });
  }

  function install(workerScope) {
    let failure = null;
    const rememberFailure = (kind) => {
      // Being rate limited explains any other failure, so it wins.
      if (failure !== RATE_LIMITED) failure = kind;
    };
    const sendToPage = workerScope.postMessage.bind(workerScope);
    workerScope.postMessage = (message) => sendToPage(addFailure(message, failure));
    workerScope.XMLHttpRequest = createGuardedRequest(workerScope.XMLHttpRequest, rememberFailure);
    workerScope.importScripts("librespeed_worker.js");
  }

  if (typeof module === "object" && module.exports) {
    module.exports = { SILENCE_LIMIT_MS, AFTER_UPLOAD_SILENCE_LIMIT_MS, createGuardedRequest, install };
  } else {
    install(scope);
  }
})(globalThis);
