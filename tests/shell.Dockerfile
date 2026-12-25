# Runs the shell unit tests on the same operating system as the server. The browser
# tests also use its `tc` command to imitate slower connections.
# The package release is pinned, so the same packages are installed every time.
ARG AMAZON_LINUX_IMAGE
ARG BATS_IMAGE

FROM ${BATS_IMAGE} AS bats

FROM ${AMAZON_LINUX_IMAGE}
ARG SERVER_OS_RELEASE
RUN dnf --assumeyes --releasever="${SERVER_OS_RELEASE}" install \
      diffutils findutils git-core gzip iproute-tc openssl tar \
  && dnf clean all
COPY --from=bats /opt/bats /opt/bats
ENV PATH="/opt/bats/bin:${PATH}"
WORKDIR /project
ENTRYPOINT ["bats"]
