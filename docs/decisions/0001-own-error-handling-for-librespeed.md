# 1. Our own error handling beside LibreSpeed

Status: accepted with the build plan, 2026-12-25

## Context

LibreSpeed v6.3.3 counts replies such as "too many requests" and "server unreachable" as
successful data. A refused visitor would see invented speeds. No setting changes this.

## Decision

Add two small scripts of our own. One runs in LibreSpeed's worker and turns failed or silent
requests into errors. The other shows a message and hides the numbers. LibreSpeed's files stay
unmodified; the image build adds ours beside them and fails if LibreSpeed's page no longer
looks as expected.

## Consequences

- One failed request ends the test with an error. A wrong number would be worse.
- A new LibreSpeed version needs the browser tests to pass again.
- Security: the scripts only show fixed texts, so nothing from a reply reaches the page.

## Alternatives rejected

- Changing LibreSpeed's files: harder to update and to compare with the original.
- Accepting wrong numbers: contradicts the requirement for clear errors.
