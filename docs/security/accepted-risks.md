# Risks to accept before the first deployment

`scripts/deploy.sh` refuses to run until every risk here is approved by a person.

To approve one, replace its status line with this, then commit the change:

    - Status: approved by <name> on <YYYY-MM-DD>

If you do not accept a risk, leave it as it is and say what should change.

## R1. The certificate is self-signed

- Risk: every visitor sees a browser warning and has to trust the site blindly. Someone
  between a visitor and the server could pretend to be the site without being noticed.
- Limits: the site takes no sign-in, no personal details and stores no results.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R2. The certificate is renewed by hand, once a year

- Risk: nothing warns you before it expires. After that, some browsers block the site.
- Limits: `docs/operations/certificate-renewal.md` has the command. Put the date in your
  calendar; the server prints it when the certificate is made.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R3. Traffic cost can pass the limits before the server stops

- Risk: AWS measures traffic late. After a limit is passed, traffic goes on for up to
  about 15 minutes [assumption]. The theoretical worst case is about 560 GB, or 50 USD,
  if many visitors used the server's top burst speed all that time.
- Limits: a test in the browser gets at most 200 Mbit/s. A special program can use one more
  connection and get 250 Mbit/s. The server stops at 40 GB an hour and 100 GB a day, and at a
  monthly budget of 50 USD. None of these stops has been proven on AWS yet.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R4. The budget can react a day late

- Risk: AWS billing data is delayed, so about one more day of spending can follow after
  50 USD. The budget counts the whole AWS account, so other spending can stop this server.
- Limits: the traffic stops act much sooner. An email is sent at 40 USD.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R5. After a daily stop, a restart is less protected

- Risk: an alarm acts only when it changes state [assumption]. If you restart the server
  within 24 hours, the daily stop may not act again until the last 24 hours fall below
  100 GB.
- Limits: the hourly stop still works. `scripts/start-server.sh` waits until it is ready
  and shows the last 24 hours of traffic.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R6. Anyone can take the site offline

- Risk: using up the allowed traffic on purpose stops the server. **One address is enough:** a
  special program with 5 connections gets 250 Mbit/s and reaches the hourly stop of 40 GB in
  about 20 minutes. Several addresses are faster. The site then stays down until you start it.
- Limits: you get an email, and the log shows the address. Nothing blocks the address by itself.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R7. System updates are installed only every 3 months

- Risk: a known flaw in Linux or Docker can stay open for up to 3 months.
- Limits: only ports 80 and 443 are open, the containers run without extra rights, and a
  serious flaw should be handled at once.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R8. The server can connect to any address

- Risk: outgoing traffic is not restricted, so a compromised server could send data anywhere.
- Limits: the server holds no secrets except its own certificate key, and its AWS role can
  only write logs, download the two images and read the release record.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R9. The AWS emulator no longer gets updates

- Risk: LocalStack 4.14.0 may have flaws that are never fixed.
- Limits: it runs only on your computer during the checks, with made-up credentials, on a
  Docker network that cannot reach the internet.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25

## R10. The images have known vulnerabilities without a fix

- Risk: the scan on 2026-12-25 found 11 Critical and 84 High vulnerabilities for which no fix is
  known, or the system's makers have said they will not make one. All 11, and 69 of the 84, are in
  LibreSpeed's image. It is built on the official PHP image, which also holds tools the site does
  not use, such as a compiler. An attacker might find a way to use one.
- Limits: LibreSpeed is reachable only through nginx, runs without extra rights on a read-only disk
  and holds no secrets. The checks stop as soon as a High or Critical one has a fix. Nobody has
  checked one by one whether the site could be attacked through them.
- List: `reports/scan/` after each run of the checks.
- Status: approved by A S Md Ferdousul Haque on 2026-12-25
