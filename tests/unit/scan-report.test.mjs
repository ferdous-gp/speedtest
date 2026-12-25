import assert from "node:assert/strict";
import { test } from "node:test";
import { describe, evaluate } from "../../scripts/lib/scan-report.mjs";

const finding = (severity, state, id = "CVE-1", name = "zlib") => ({
  vulnerability: { id, severity, fix: { state, versions: state === "fixed" ? ["2"] : [] } },
  artifact: { name, version: "1" },
});
const report = (...matches) => ({ matches, source: { target: { layers: [{}] } }, distro: { name: "alpine" } });

test("High and Critical ones with a fix stop the checks", () => {
  for (const severity of ["High", "Critical"]) {
    const result = evaluate(report(finding(severity, "fixed")));
    assert.equal(result.blocking.length, 1);
    assert.match(describe("nginx", result), /^FIX {3}nginx: .*CVE-1 \(fixed\): zlib 1, fixed in 2$/m);
  }
});

test("others do not stop the checks but are listed", () => {
  const result = evaluate(
    report(finding("Critical", "not-fixed"), finding("High", "wont-fix", "CVE-2"), finding("Medium", "fixed", "CVE-3")),
  );
  assert.equal(result.blocking.length, 0);
  const text = describe("nginx", result);
  assert.match(text, /^SCAN {2}nginx: 0 High or Critical with a fix\. Others: 1 Critical, 1 High, 1 Medium$/m);
  assert.equal(text.match(/^OPEN /gm).length, 2);
  assert.equal(text.match(/^ALL /gm).length, 3);
});

test("one vulnerability in two packages is one entry", () => {
  const { all } = evaluate(report(finding("Low", "unknown"), finding("Low", "unknown", "CVE-1", "zlib-dev")));
  assert.equal(all.length, 1);
  assert.deepEqual([...all[0].packages], ["zlib 1", "zlib-dev 1"]);
});

test("an image without findings passes", () => {
  assert.match(describe("nginx", evaluate(report())), /Others: none$/);
});

test("a report that proves nothing is an error, not a pass", () => {
  assert.throws(() => evaluate({}), /not a Grype report/);
  assert.throws(() => evaluate({ ...report(), distro: {} }), /did not recognise/);
  assert.throws(() => evaluate({ ...report(), source: { target: { layers: [] } } }), /did not recognise/);
  assert.throws(() => evaluate(report(finding("Severe", "fixed"))), /Unknown severity/);
});
