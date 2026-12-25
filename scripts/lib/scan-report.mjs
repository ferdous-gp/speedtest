// Reads a Grype JSON report and decides whether the image may be used.
//   node scan-report.mjs <image name> < report.json
// FIX lines stop the checks. OPEN lines are High or Critical without a known fix.
// ALL lines list every finding, for the file in reports/scan/.
import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

const LEVELS = ["Critical", "High", "Medium", "Low", "Negligible", "Unknown"];
const SERIOUS = ["Critical", "High"];

export function evaluate(report) {
  if (!Array.isArray(report?.matches)) throw new Error("This is not a Grype report.");
  if (!report.source?.target?.layers?.length || !report.distro?.name) {
    throw new Error("The scanner did not recognise the image.");
  }
  // One entry for each vulnerability and fix state, with all packages it is in.
  const found = new Map();
  for (const { vulnerability, artifact } of report.matches) {
    const { id, severity, fix } = vulnerability;
    if (!LEVELS.includes(severity)) throw new Error(`Unknown severity: ${severity}`);
    const state = fix?.state || "unknown";
    const key = `${severity} ${id} ${state}`;
    const entry = found.get(key) ?? { id, severity, state, packages: new Set() };
    const fixed = state === "fixed" ? `, fixed in ${fix.versions.join(" or ")}` : "";
    entry.packages.add(`${artifact.name} ${artifact.version}${fixed}`);
    found.set(key, entry);
  }
  const all = [...found.values()].sort(
    (a, b) => LEVELS.indexOf(a.severity) - LEVELS.indexOf(b.severity) || a.id.localeCompare(b.id),
  );
  const isBlocking = (entry) => SERIOUS.includes(entry.severity) && entry.state === "fixed";
  return {
    all,
    blocking: all.filter(isBlocking),
    open: all.filter((entry) => SERIOUS.includes(entry.severity) && !isBlocking(entry)),
    rest: all.filter((entry) => !isBlocking(entry)),
  };
}

const line = ({ id, severity, state, packages }) => `${severity} ${id} (${state}): ${[...packages].join("; ")}`;

export function describe(name, { all, blocking, open, rest }) {
  const counts = LEVELS.map((level) => [rest.filter((entry) => entry.severity === level).length, level])
    .filter(([count]) => count > 0)
    .map(([count, level]) => `${count} ${level}`);
  return [
    ...blocking.map((entry) => `FIX   ${name}: ${line(entry)}`),
    `SCAN  ${name}: ${blocking.length} High or Critical with a fix. Others: ${counts.join(", ") || "none"}`,
    ...open.map((entry) => `OPEN  ${line(entry)}`),
    ...all.map((entry) => `ALL   ${line(entry)}`),
  ].join("\n");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const result = evaluate(JSON.parse(readFileSync(0, "utf8")));
  console.log(describe(process.argv[2], result));
  process.exitCode = result.blocking.length > 0 ? 1 : 0;
}
