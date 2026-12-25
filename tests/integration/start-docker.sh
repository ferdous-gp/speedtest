#!/usr/bin/env bash
# Starts a separate Docker inside the test server of cloudwatch-logs.sh. Runs there.
#
# It has dummy credentials, and LocalStack's address as the default for the awslogs
# driver. Docker adds that default to each container's own log settings, so the
# settings in docker/compose.aws.yaml are used exactly as they are.
set -euo pipefail

# Lets this Docker set memory limits for its own containers: all processes move to a
# group of their own, and then the limits can be handed down. That is refused while a
# process is left, so it is repeated.
mkdir -p /sys/fs/cgroup/init
controllers="$(sed 's/[^ ]*/+&/g' /sys/fs/cgroup/cgroup.controllers)"
for _ in $(seq 1 20); do
  while read -r process; do
    echo "${process}" >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  done </sys/fs/cgroup/cgroup.procs
  if echo "${controllers}" >/sys/fs/cgroup/cgroup.subtree_control 2>/dev/null; then break; fi
  sleep 0.2
done

# Docker does not start without a default log group. It is never used, because
# compose.aws.yaml names one. The addresses are unlikely to be used on this computer.
AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_EC2_METADATA_DISABLED=true \
  exec dockerd --bip 10.213.0.1/24 --default-address-pool base=10.214.0.0/16,size=24 \
  --insecure-registry registry:5000 \
  --log-driver awslogs --log-opt awslogs-endpoint=http://localstack:4566 \
  --log-opt awslogs-group=not-used \
  >/var/log/docker.log 2>&1
