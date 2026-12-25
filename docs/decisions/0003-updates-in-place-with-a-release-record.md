# 3. Update the running server, and record the release outside it

Status: accepted with the build plan, 2026-12-25. Extended the same day: a release also
brings the server's own files.

## Context

App updates should not take minutes or change the certificate. A replaced server must still
know which images to run. At first an update changed only the images, so a changed memory
limit passed every check and never reached the server.

## Decision

Terraform writes the two image digests to one Parameter Store entry. `update.sh` on the server
reads it, downloads both images, writes down what is running, then switches. If the new release
is not healthy, it goes back by itself and reports an error. Images are pushed before the plan
is made, so the plan holds the real digests.

The nginx image also carries the container settings and the scripts in `scripts/server/`,
outside the folder visitors can reach. `update.sh` copies them out without running the image.
If the release has another `update.sh`, that one takes over, once, before anything changes.
Each release starts with its own settings. The scripts on the server are replaced only when
the release is healthy. Going back uses the previous release's own files, from its own image.

## Consequences

- One digest fixes the image and its settings, so they cannot get mixed up.
- `update.sh` in every release must understand `UPDATE_WORK_FOLDER`, the name with which an
  older one hands over, and the lock on file number 9. The older one waits and cleans up.
- An update that is cut off leaves a note of the last good release, which the next run uses.
- `startup.sh`, `server.env` and the Docker, Compose and Linux versions still change only with
  a new server. `deploy.sh` stops if those versions differ, and only warns when going back.
- Security: whoever can push an image can now also change scripts that run as root on the
  server. The images already came from the same place and the same commit, and `deploy.sh`
  compares the files with that commit afterwards.
- After a failed update the record is wrong until `deploy.sh --back-to` corrects it. The
  server may not be replaced in that time, and `deploy.sh` enforces this.
- Security: images are named by digest, so a changed tag cannot slip in. The server may only
  read the record, not write it.

## Alternatives rejected

- Replacing the server for each release: minutes of downtime and a new certificate each time.
- Building on the server: it would run something other than what was tested.
- Only detecting changed settings and stopping: a one-line change would then need a new server.
- Sending the files through Systems Manager: AWS documents no size limit for it, and going
  back would need a second copy.
