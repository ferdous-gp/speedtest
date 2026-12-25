# LibreSpeed's four test endpoints on PHP and Apache. Build context: project root.
# Left out on purpose: the results and telemetry pages, and the address lookup
# database, so nothing is stored and no visitor address is looked up.
ARG PHP_IMAGE
FROM ${PHP_IMAGE}

RUN a2dismod --force autoindex status \
  && a2disconf other-vhosts-access-log \
  && a2enmod headers

COPY docker/librespeed/ports.conf /etc/apache2/ports.conf
COPY docker/librespeed/site.conf /etc/apache2/sites-available/000-default.conf
COPY vendor/librespeed/docker/librespeed-php.ini /usr/local/etc/php/conf.d/90-librespeed.ini
COPY docker/librespeed/php.ini /usr/local/etc/php/conf.d/99-speedtest.ini

COPY vendor/librespeed/LICENSE /usr/share/licenses/librespeed/LICENSE
COPY vendor/librespeed/backend/empty.php \
     vendor/librespeed/backend/garbage.php \
     vendor/librespeed/backend/getIP.php \
     vendor/librespeed/backend/getIP_util.php \
     vendor/librespeed/backend/geoip2.phar \
     /srv/speedtest/backend/

USER www-data
EXPOSE 8080

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --start-interval=1s --retries=3 \
  CMD ["curl", "--fail", "--silent", "--show-error", "--output", "/dev/null", "http://127.0.0.1:8080/backend/empty.php"]
