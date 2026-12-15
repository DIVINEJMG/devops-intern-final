# Production-shaped image for the static NGINX site.
# Base pinned to an exact patch release (never "latest").
FROM nginx:1.27.5-alpine

# Build identifier injected by CI (docker build --build-arg BUILD_SHA=<sha>).
ARG BUILD_SHA=dev

# Silence the base image's /docker-entrypoint.sh start-up messages. They go to
# stdout, so without this they would land in Loki next to the access log and
# show up in LogQL queries that filter on the HTTP status.
ENV NGINX_ENTRYPOINT_QUIET_LOGS=1

LABEL org.opencontainers.image.title="devops-intern-final" \
      org.opencontainers.image.description="Static NGINX site for the DevOps Intern Final Assessment" \
      org.opencontainers.image.source="https://github.com/DIVINEJMG/devops-intern-final" \
      org.opencontainers.image.revision="${BUILD_SHA}" \
      org.opencontainers.image.licenses="MIT"

# Drop the stock server block and welcome page; we ship our own.
RUN rm -f /etc/nginx/conf.d/default.conf /usr/share/nginx/html/*

COPY nginx.conf /etc/nginx/nginx.conf
COPY index.html /usr/share/nginx/html/index.html

# Stamp the build id into the page and the X-Build-SHA header, then give the
# unprivileged nginx user (uid 101, already in the base image) the paths it
# writes to at runtime.
RUN sed -i "s/__BUILD_SHA__/${BUILD_SHA}/g" \
        /usr/share/nginx/html/index.html /etc/nginx/nginx.conf \
 && mkdir -p /tmp/nginx \
 && chown -R nginx:nginx /tmp/nginx /var/cache/nginx

USER nginx

EXPOSE 8080

HEALTHCHECK --interval=10s --timeout=2s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1

CMD ["nginx", "-g", "daemon off;"]
