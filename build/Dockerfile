FROM ghcr.io/blakeblackshear/frigate:0.18.4

ARG HAILO_VERSION=4.23.0
ARG PIP_BREAK_SYSTEM_PACKAGES=1

RUN set -eux; \
    base_url="https://github.com/frigate-nvr/hailort/releases/download/v${HAILO_VERSION}"; \
    archive="hailort-debian12-arm64.tar.gz"; \
    wheel="hailort-${HAILO_VERSION}-cp311-cp311-linux_aarch64.whl"; \
    wget -q -O "/tmp/${archive}" "${base_url}/${archive}"; \
    wget -q -O "/tmp/${wheel}" "${base_url}/${wheel}"; \
    rm -f /usr/local/lib/libhailort.so*; \
    tar -xzf "/tmp/${archive}" --strip-components=1 -C /; \
    python3 -m pip install --no-cache-dir --no-deps "/tmp/${wheel}"; \
    ldconfig; \
    rm -f "/tmp/${archive}" "/tmp/${wheel}"; \
    test -f "/usr/local/lib/libhailort.so.${HAILO_VERSION}"; \
    ldconfig -p | grep -F "libhailort.so.${HAILO_VERSION}"; \
    python3 -c "from importlib.metadata import version; assert version('hailort') == '${HAILO_VERSION}'"; \
    python3 -c "import hailo_platform"; \
    hailortcli --version | grep -F "${HAILO_VERSION}"
