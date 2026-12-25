# Checks on AWS and the push hook

`bash scripts/check.sh` on your computer stays the check that counts for a deployment. AWS
CodeBuild can run the same command on a clean machine. It never deploys, and it starts only when
you start it. **Nothing here has been created in AWS yet.**

## Turn on the push hook

Once in each copy of the project:

```bash
git config core.hooksPath scripts/git-hooks
```

From then on git refuses to push a commit to `main` unless `scripts/check.sh` passed for exactly
that commit on this computer, with nothing uncommitted. Other branches can be pushed freely. Anyone
can skip a hook with `git push --no-verify`, so it prevents mistakes and is not a security control.

## Create the repository and the CodeBuild project

This changes your AWS account. It needs the same sign-in and the same `infra/site/site.tfvars` as
[a deployment](deployment.md). It shows the full plan and waits until you type `ci`:

```bash
bash scripts/ci.sh create
```

It creates a private CodeCommit repository, a CodeBuild project, a role for it and a log group.
Keep the `state/` folder: Terraform needs `state/ci.tfstate` to change or remove them.

## Push the code

Tell git to use your AWS sign-in for this repository only. The empty line first keeps the macOS
keychain from storing a password that expires:

```bash
H=credential.https://git-codecommit.us-east-1.amazonaws.com
git config --local "$H.helper" ''
git config --local --add "$H.helper" '!aws codecommit credential-helper $@'
git config --local "$H.UseHttpPath" true
git remote add origin https://git-codecommit.us-east-1.amazonaws.com/v1/repos/speedtest
git push -u origin main
```

## Run the checks there

```bash
bash scripts/ci.sh run
```

It checks what is on `main` in CodeCommit, waits, and says which commit passed or that the checks
failed. The full output, with the report at the end, is in the CloudWatch log group
`/speedtest/checks` for 14 days. A run stops after 45 minutes at the latest.

The first run is also a test of the setup. If check 7 fails with a message about `cgroup`, CodeBuild
does not let the containers have memory limits, and `buildspec.yml` needs the preparation that
`tests/integration/start-docker.sh` does. This was needed in a rehearsal on this computer.

## If the vulnerability check stops the run

Check 6 stops when an image has a High or Critical vulnerability that already has a fix. This can
happen without any change of ours, because the list of vulnerabilities is updated daily.

1. Look for a newer version of the base image and put it in `versions.env`, with its digest.
2. If there is none yet, set the fixed package version in the image's `Dockerfile`.
3. Run `bash scripts/check.sh` again, then deploy.

Alpine deletes old package versions. If the nginx image no longer builds because a version is not
found, use the next version.

Do not ignore a finding to make the check pass. A risk needs your approval in
[accepted-risks.md](../security/accepted-risks.md).

## Remove it again

There is no command for this. The repository is protected against deletion in
`infra/ci/main.tf`, because it may be the only copy of the code outside your computer.
