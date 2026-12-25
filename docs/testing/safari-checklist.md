# Safari checklist

Safari has no automated test here, so a person checks it. **Not done yet.**

Start the site with `bash scripts/local.sh start`, then open the address it prints in the
current Safari.

| # | Do this | Expect | Result |
|---|---|---|---|
| 1 | Open the page and accept the certificate warning | The page and the "Let's start" button appear | |
| 2 | Read the note under the gauges | It names the 200 Mbit/s limit and the 14 days of logs | |
| 3 | Press "Let's start" and wait about 30 seconds | Download, upload, ping and jitter all show a number above zero (jitter may be zero) | |
| 4 | Reload the page | No earlier result is shown | |
| 5 | Run `docker stop speedtest-local-librespeed-1`, then press start | A message says the server could not be reached; no numbers | |
| 6 | Run `docker start speedtest-local-librespeed-1`, wait 10 seconds, press start | The message goes away and a normal test runs | |
| 7 | Open the page in 3 tabs and press start in all of them quickly | At least one tab says there were too many tests and shows no numbers | |
| 8 | Repeat steps 1 to 4 on an iPhone after the first deployment | Same as above | |

Write the Safari version, the date and the results in `docs/testing/results.md`.
