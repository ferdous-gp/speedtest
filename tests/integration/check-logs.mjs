// Reads container log lines on standard input and checks the access log format.
// Prints one line per finding and exits with an error if anything is wrong.
import { createInterface } from "node:readline";

const FIELDS = {
  timestamp: (v) => /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\+00:00$/.test(v),
  severity: (v) => ["info", "warn", "error"].includes(v),
  service: (v) => ["nginx", "librespeed"].includes(v),
  environment: (v) => v === "local",
  request_id: (v) => typeof v === "string" && v.length > 0,
  client_address: (v) => typeof v === "string" && v.length > 0,
  method: (v) => typeof v === "string",
  path: (v) => typeof v === "string" && !v.includes("?"),
  status: (v) => Number.isInteger(v),
  bytes: (v) => Number.isInteger(v),
  duration_ms: (v) => Number.isInteger(v) && v >= 0,
};
const SECRET_MARKERS = ["test-cookie-value", "test-query-value", "test-body-value", "test-agent-value"];

const problems = [];
const requestIds = { nginx: new Set(), librespeed: new Set() };
let entries = 0;

const expectedSeverity = (status) => (status >= 500 ? "error" : status >= 400 ? "warn" : "info");

for await (const line of createInterface({ input: process.stdin })) {
  for (const marker of SECRET_MARKERS) {
    if (line.includes(marker)) problems.push(`log contains ${marker}: ${line}`);
  }
  if (!line.startsWith("{")) continue;
  let entry;
  try {
    entry = JSON.parse(line);
  } catch {
    problems.push(`not valid JSON: ${line}`);
    continue;
  }
  entries += 1;
  for (const [name, isValid] of Object.entries(FIELDS)) {
    if (!(name in entry) || !isValid(entry[name])) problems.push(`bad or missing ${name}: ${line}`);
  }
  for (const name of Object.keys(entry)) {
    if (!(name in FIELDS)) problems.push(`unexpected field ${name}: ${line}`);
  }
  if (entry.severity !== expectedSeverity(entry.status)) problems.push(`wrong severity: ${line}`);
  requestIds[entry.service]?.add(entry.request_id);
}

const shared = [...requestIds.librespeed].filter((id) => id !== "-" && requestIds.nginx.has(id));
if (entries === 0) problems.push("no access log lines found");
if (shared.length === 0) problems.push("no request ID appears in both containers' logs");

for (const problem of problems.slice(0, 10)) console.error(problem);
console.log(`${entries} log lines, ${shared.length} request IDs in both containers, ${problems.length} problems`);
process.exit(problems.length === 0 ? 0 : 1);
