# syntax=docker/dockerfile:1

FROM node:22-bookworm-slim

ARG TARGETARCH
ARG CURL_IMPERSONATE_VERSION=2.5.0

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8

# Runtime deps:
#   bash/jq/fzf/curl + ca-certificates -> animepahe-dl.sh
#   python3 + venv                     -> yt-dlp
#   the gtk/x11/dbus/font libs         -> headless Firefox launched by getcf.js
RUN apt-get update && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        fzf \
        jq \
        python3 \
        python3-venv \
        fontconfig \
        fonts-liberation \
        libasound2 \
        libatk-bridge2.0-0 \
        libatk1.0-0 \
        libcairo-gobject2 \
        libdbus-glib-1-2 \
        libegl1 \
        libgdk-pixbuf-2.0-0 \
        libgl1 \
        libgtk-3-0 \
        libnspr4 \
        libnss3 \
        libpango-1.0-0 \
        libpangocairo-1.0-0 \
        libx11-xcb1 \
        libxcomposite1 \
        libxdamage1 \
        libxfixes3 \
        libxrandr2 \
        libxtst6 \
        libxcb-shm0 \
    && rm -rf /var/lib/apt/lists/*

# curl-impersonate (the script calls the `curl-impersonate` binary by name)
RUN set -eux; \
    case "${TARGETARCH:-amd64}" in \
        amd64) ci_arch=x86_64 ;; \
        arm64) ci_arch=aarch64 ;; \
        *) echo "unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    url="https://github.com/lexiforest/curl-impersonate/releases/download/v${CURL_IMPERSONATE_VERSION}/curl-impersonate-v${CURL_IMPERSONATE_VERSION}.${ci_arch}-linux-gnu.tar.gz"; \
    mkdir -p /opt/curl-impersonate; \
    curl -fsSL "$url" | tar -xz -C /opt/curl-impersonate; \
    chmod +x /opt/curl-impersonate/curl-impersonate /opt/curl-impersonate/curl_*; \
    /opt/curl-impersonate/curl-impersonate --version

# yt-dlp with curl-cffi, so `--impersonate chrome` works
ENV VIRTUAL_ENV=/opt/venv
RUN python3 -m venv "$VIRTUAL_ENV"
# /opt/curl-impersonate goes last: the shim in /usr/local/bin must win for the
# bare `curl-impersonate` name, while the curl_<browser> wrappers stay reachable
ENV PATH="$VIRTUAL_ENV/bin:$PATH:/opt/curl-impersonate"
RUN pip install --no-cache-dir --upgrade pip \
    && pip install --no-cache-dir "yt-dlp[default,curl-cffi]" \
    && yt-dlp --version

WORKDIR /app

# camoufox (now camoucat) installs its Firefox build under $XDG_CACHE_HOME,
# so pin that to a fixed, image-wide path and bake the browser in at build time.
ENV XDG_CACHE_HOME=/opt/cache \
    HOME=/root
RUN npm install --no-fund --no-audit --omit=dev camoufox playwright-core \
    && npx camoufox fetch \
    && chmod -R a+rwX /opt/cache

COPY animepahe-dl.sh getcf.js ./
COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY docker/curl-impersonate /usr/local/bin/curl-impersonate
# Strip CRs: a clone made on Windows checks the scripts out with CRLF endings,
# which Linux cannot exec ("/usr/bin/env: 'bash\r': No such file or directory")
RUN sed -i 's/\r$//' animepahe-dl.sh getcf.js /usr/local/bin/entrypoint.sh /usr/local/bin/curl-impersonate \
    && chmod +x animepahe-dl.sh getcf.js /usr/local/bin/entrypoint.sh /usr/local/bin/curl-impersonate \
    # getcf.js writes config.json beside itself; keep it in the mounted volume
    && ln -s /data/config.json /app/config.json

# The browser the shim impersonates; match it to config.json's user-agent
ENV CURL_IMPERSONATE_TARGET=chrome154

# Downloads, config.json and anime.list all live here
ENV ANIMEPAHE_DATA_DIR=/data
VOLUME ["/data"]

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD []
