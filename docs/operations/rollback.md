# Rollback

| Situation | What to do |
|---|---|
| `deploy.sh` says the site still runs its previous release | The server went back by itself. Set the record right: `bash scripts/deploy.sh --back-to <previous release>` |
| `deploy.sh` says **the site is down** | `bash scripts/deploy.sh --back-to <previous release>`. If that fails, see below |
| `deploy.sh` says that it is not known whether the site works | Open the site, wait a few minutes, run the same command again |
| The server lost power or stopped during an update | Start it if needed, then run the same command again. See below |
| `deploy.sh` says the server's files are not those of the release | Run the same command again. If it fails again: `bash scripts/deploy.sh --back-to <previous release>` |
| The checks on AWS fail after a deployment | `bash scripts/deploy.sh --back-to <previous release>` |
| A system update fails | Put the earlier values back in `versions.env`, commit, check and deploy |
| Terraform stops half-way | Keep `state/`, fix the cause, run `deploy.sh` again. Never edit the state |
| The first deployment fails | There is nothing to go back to. See "If the first start fails" in [deployment](deployment.md) |
| The server is lost | Run `deploy.sh`. The new server starts on the recorded release |

## If the site is down after an update

1. Connect with `aws ssm start-session --region us-east-1 --target <server id>`.
2. See what runs, and why it is not healthy:

   ```bash
   sudo docker ps --all
   sudo docker logs --tail 50 speedtest-nginx-1
   sudo docker logs --tail 50 speedtest-librespeed-1
   sudo cat /var/lib/speedtest/update-in-progress
   ```

3. Fix the cause, for example a full disk, and run the `--back-to` command again.

If the server itself cannot be repaired, a new one starts on the recorded release: see
"Update the system" in [deployment](deployment.md).

## If an update was cut off

Nothing has to be removed by hand. Before it touches the containers, the update writes the last
good release to `/var/lib/speedtest/update-in-progress`. The next run reads it, and goes back to
that release if the wanted one is not healthy. The file disappears when an update ends well, or
after the server went back. The lock ends with the process that held it, so a restart releases it.

## What going back does

Going back brings back the images, the container settings and the server's scripts together,
because each release carries its own. It does not bring back the Docker, Compose or Linux
version: `deploy.sh` then only warns that they differ.

Release names are in `state/releases/`, and in the reports in `reports/deployments/`. Going
back needs your approval for `apply`, or for `update` if Terraform has nothing to change. It pushes nothing, and ends with the same checks.

The registry keeps the last 5 images. An older release must be built and checked again from
its commit. Going back also needs that commit in your copy of the project, to compare the
server's files with it.

On the server, `/var/lib/speedtest/current-release` and `previous-release` say what runs and
what ran before.
