// Builds the page from LibreSpeed's modern page. Runs while the image is built.
//
//   node build-page.mjs <vendor/librespeed> <page folder> <output folder>
//
// LibreSpeed's files are copied, and only index.html is changed, in the copy. The
// build stops if a text to replace is missing or appears more than once, so a new
// LibreSpeed version cannot silently lose one of these changes.
import { cpSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const [vendor, page, output] = process.argv.slice(2);
if (!output) throw new Error("usage: build-page.mjs VENDOR PAGE OUTPUT");

const CHANGES = [
  {
    why: "load our colours and error display after LibreSpeed's scripts",
    find: '  <link rel="stylesheet" type="text/css" href="frontend/styling/index.css" />\n',
    replace:
      '  <script type="text/javascript" src="status.js"></script>\n' +
      '  <link rel="stylesheet" type="text/css" href="frontend/styling/index.css" />\n' +
      '  <link rel="stylesheet" type="text/css" href="theme.css" />\n' +
      '  <link rel="stylesheet" type="text/css" href="status.css" />\n',
  },
  {
    why: "a white browser bar on phones, like the page",
    find: '<meta name="theme-color" content="#000000" />',
    replace: '<meta name="theme-color" content="#ffffff" />',
  },
  {
    why: "the site's own name in the browser tab",
    find: "<title>LibreSpeed - Free and Open Source Speedtest</title>",
    replace: "<title>Speedtest</title>",
  },
  {
    why: "the site's own name and icon at the top",
    find: '<img src="frontend/images/logo.svg" alt="LibreSpeed" />',
    replace: '<p class="site-name"><img src="frontend/images/favicon.svg" alt="" />Speedtest</p>',
  },
  {
    why: "credit to LibreSpeed, whose logo is no longer shown",
    find: ">source code</a>",
    replace: ">Powered by LibreSpeed</a>",
  },
  {
    why: "no slogan as the heading",
    find: "    <h1>Free and Open Source Speedtest.</h1>\n",
    replace: "",
  },
  {
    why: "no second slogan under it",
    find: '    <p class="tagline">No Flash, No Java, No Websockets, No Bullsh*t</p>\n',
    replace: "",
  },
  {
    why: "no slogan in the description for search engines",
    find: 'content="Free and Open Source Speedtest. Run it',
    replace: 'content="Run it',
  },
  {
    why: "a place for the error message",
    find: '    <button class="disabled" id="start-button"></button>\n',
    replace:
      '    <button class="disabled" id="start-button"></button>\n' +
      '    <div id="speedtest-status" data-testid="speedtest-status-message" role="alert" hidden></div>\n',
  },
  {
    why: "the note about the speed limit and logs",
    find: "  </main>\n",
    replace:
      '    <p class="site-note" data-testid="site-note">\n' +
      "      Download results stop at about 200 Mbit/s, the most this server sends to one visitor.<br />\n" +
      "      Results are not stored. Your address stays in the server's logs for 14 days.\n" +
      "    </p>\n" +
      "  </main>\n",
  },
  {
    why: "no link to the stability test, which is not part of this site",
    find: '<a href="stability.html">stability test</a> | ',
    replace: "",
  },
];

let html = readFileSync(join(vendor, "index-modern.html"), "utf8");
for (const { why, find, replace } of CHANGES) {
  const matches = html.split(find).length - 1;
  if (matches !== 1) {
    throw new Error(`Cannot add "${why}": expected its place once in index-modern.html, found ${matches}.`);
  }
  html = html.replace(find, () => replace);
}

mkdirSync(output, { recursive: true });
writeFileSync(join(output, "index.html"), html);

const copies = [
  [vendor, "speedtest.js", "speedtest.js"],
  // The page asks for speedtest_worker.js and gets our guard, which loads this.
  [vendor, "speedtest_worker.js", "librespeed_worker.js"],
  [vendor, "frontend/fonts", "frontend/fonts"],
  [vendor, "frontend/javascript", "frontend/javascript"],
  [vendor, "frontend/styling", "frontend/styling"],
  [vendor, "frontend/images/background.jpeg", "frontend/images/background.jpeg"],
  [vendor, "frontend/images/chevron.svg", "frontend/images/chevron.svg"],
  [vendor, "frontend/images/close-button.svg", "frontend/images/close-button.svg"],
  [page, "worker-guard.js", "speedtest_worker.js"],
  [page, "status.js", "status.js"],
  [page, "manifest.webmanifest", "manifest.webmanifest"],
  [page, "icon.svg", "frontend/images/favicon.svg"],
  [page, "icon-192.png", "images/icon-192.png"],
  [page, "icon-512.png", "images/icon-512.png"],
  [page, "theme.css", "theme.css"],
  [page, "status.css", "status.css"],
  [page, "settings.json", "settings.json"],
  [page, "server-list.json", "server-list.json"],
];
for (const [from, source, target] of copies) {
  cpSync(join(from, source), join(output, target), { recursive: true });
}
