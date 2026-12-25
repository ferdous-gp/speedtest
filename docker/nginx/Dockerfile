# nginx with this project's configuration and the page. Build context: project root.
ARG NGINX_BASE_IMAGE
ARG NODE_IMAGE

FROM ${NODE_IMAGE} AS page
COPY vendor/librespeed /build/librespeed
COPY docker/nginx/page /build/page
COPY docker/nginx/build-page.mjs /build/
RUN node /build/build-page.mjs /build/librespeed /build/page /build/site

FROM ${NGINX_BASE_IMAGE}

# Security fixes that are newer than the base image. Remove a line here once the base
# image has it. Alpine deletes old versions, so a build that cannot find one of these
# needs the next version.
RUN apk add --no-cache \
      busybox=1.37.0-r35 \
      busybox-binsh=1.37.0-r35 \
      ssl_client=1.37.0-r35 \
      zlib=1.4-r0

RUN rm -rf /etc/nginx/conf.d/default.conf /usr/share/nginx/html
COPY docker/nginx/nginx.conf /etc/nginx/nginx.conf
COPY docker/nginx/speedtest.conf.template /etc/nginx/templates/speedtest.conf.template
COPY vendor/librespeed/LICENSE /usr/share/licenses/librespeed/LICENSE
COPY --from=page /build/site /srv/site

# The server's own scripts and container settings, so that each release brings its
# own. scripts/server/update.sh copies them out; nothing here runs them. They are
# outside /srv/site, the only folder visitors can reach, and hold no secret.
RUN mkdir -p /opt/speedtest-server
COPY --chmod=0644 docker/compose.server.yaml docker/compose.aws.yaml scripts/server/*.sh \
  /opt/speedtest-server/

ENV NGINX_ENTRYPOINT_QUIET_LOGS=1 \
    NGINX_ENVSUBST_FILTER=^SPEEDTEST_

EXPOSE 80 443

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --start-interval=1s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8081/healthz"]
