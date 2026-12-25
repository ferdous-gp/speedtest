/*
 * Shows a clear message, and no numbers, when a test does not finish properly.
 *
 * LibreSpeed's page would show "NaN" or zero. This file wraps the start of each
 * test, checks what the worker reports, and stops the test at the first failure.
 */
(function (scope) {
  "use strict";

  const RATE_LIMITED = "rate-limited";
  const UNREACHABLE = "unreachable";
  const MESSAGES = {
    [RATE_LIMITED]:
      "Too many tests from your address. No result was measured. Wait a minute, then try again.",
    [UNREACHABLE]:
      "The speed test server could not be reached or stopped answering. No result was measured. " +
      "Check your connection, then try again.",
  };
  // Also in settings.json. Repeated here because LibreSpeed carries on with its
  // own defaults, which hide errors, if that file fails to load.
  const REQUIRED_SETTINGS = {
    telemetry_level: "off",
    xhr_dlMultistream: 4,
    xhr_ignoreErrors: 0,
    getIp_ispInfo: false,
  };
  const FINISHED = 4;
  const RUNNING = 3;
  // The worker reports every 0.2 seconds, so this long without one means it died.
  const WORKER_SILENCE_LIMIT_MS = 10000;
  const NO_RESULT = {
    testState: 5,
    dlStatus: "",
    ulStatus: "",
    pingStatus: "",
    jitterStatus: "",
    clientIp: "",
    dlProgress: 0,
    ulProgress: 0,
    pingProgress: 0,
    testId: null,
  };

  const isNumber = (value) => value !== "" && value !== null && Number.isFinite(Number(value));
  const isPositive = (value) => isNumber(value) && Number(value) > 0;

  // Returns what went wrong, or null.
  function findProblem(data) {
    const values = [data.dlStatus, data.ulStatus, data.pingStatus, data.jitterStatus];
    const failed = values.includes("Fail");
    // A perfectly steady connection really has zero jitter.
    const incomplete =
      data.testState === FINISHED &&
      !(
        isPositive(data.dlStatus) &&
        isPositive(data.ulStatus) &&
        isPositive(data.pingStatus) &&
        isNumber(data.jitterStatus)
      );
    if (!failed && !incomplete) return null;
    return data.failure === RATE_LIMITED ? RATE_LIMITED : UNREACHABLE;
  }

  function createView(document) {
    const messageBox = () => document.getElementById("speedtest-status");
    return {
      show(problem) {
        messageBox().textContent = MESSAGES[problem];
        messageBox().hidden = false;
        // The style sheet hides all numbers while this class is set.
        document.documentElement.classList.add("speedtest-failed");
      },
      clear() {
        messageBox().textContent = "";
        messageBox().hidden = true;
        document.documentElement.classList.remove("speedtest-failed");
      },
    };
  }

  // Calls onDead once if the worker cannot start or stops reporting.
  function watchWorker(worker, onDead, isPageHidden) {
    let timer = null;
    let hasReported = false;
    const stop = () => clearTimeout(timer);
    const wait = () => {
      stop();
      timer = setTimeout(() => {
        // Browsers slow timers down in background tabs. That is not a failure.
        if (isPageHidden()) wait();
        else onDead();
      }, WORKER_SILENCE_LIMIT_MS);
    };
    worker.addEventListener("message", () => {
      hasReported = true;
      wait();
    });
    worker.addEventListener("error", () => {
      if (!hasReported) onDead();
    });
    wait();
    return stop;
  }

  function guardSpeedtest(Speedtest, view, isPageHidden) {
    const originalStart = Speedtest.prototype.start;

    Speedtest.prototype.start = function () {
      if (this.getState() === RUNNING) return originalStart.call(this);

      for (const [name, value] of Object.entries(REQUIRED_SETTINGS)) {
        this.setParameter(name, value);
      }
      view.clear();

      const pageUpdate = this.onupdate;
      const pageEnd = this.onend;
      let hasFailed = false;
      let stopWatching = () => {};

      const fail = (problem) => {
        if (hasFailed) return;
        hasFailed = true;
        stopWatching();
        view.show(problem);
        if (pageUpdate) pageUpdate(NO_RESULT);
        this.abort();
      };
      this.onupdate = (data) => {
        if (hasFailed) return;
        const problem = findProblem(data);
        if (problem) fail(problem);
        else if (pageUpdate) pageUpdate(data);
      };
      this.onend = (aborted) => {
        stopWatching();
        this.onupdate = pageUpdate;
        this.onend = pageEnd;
        if (pageEnd) pageEnd(aborted || hasFailed);
      };

      originalStart.call(this);
      stopWatching = watchWorker(this.worker, () => fail(UNREACHABLE), isPageHidden);
    };
  }

  if (typeof module === "object" && module.exports) {
    module.exports = {
      MESSAGES,
      REQUIRED_SETTINGS,
      WORKER_SILENCE_LIMIT_MS,
      createView,
      findProblem,
      guardSpeedtest,
    };
  } else {
    guardSpeedtest(scope.Speedtest, createView(scope.document), () => scope.document.hidden);
  }
})(globalThis);
