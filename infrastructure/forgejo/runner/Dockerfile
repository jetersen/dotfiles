FROM docker.io/library/golang:1.27.5-trixie@sha256:9e90ede802d84ae4c908cea5ebd9751386bd5c925d94e51c45b38844341e4e50 AS dnscontrol
# Docker builds do not inherit the runner job environment.
ENV GOMAXPROCS=1
WORKDIR /build
COPY infrastructure/dns/compat/go.mod infrastructure/dns/compat/go.sum ./compat/
RUN cd compat && go mod download
COPY infrastructure/dns/compat/*.go ./compat/
COPY infrastructure/dns/install.sh ./install.sh
RUN cd compat && go test ./... && cd .. && bash install.sh /out

FROM ghcr.io/fluxcd/flux-cli:v2.10.2@sha256:93ea80c999baa0638323fda24a74780ec74ae28c2866f8a1c8dfb39d0466122f AS flux
FROM ghcr.io/home-operations/flate:0.8.3@sha256:140559fa06951dffaba23242982e18020057b2c30fdc51c71ec10488ba3c512a AS flate
FROM docker.io/orhunp/git-cliff:2.14.2@sha256:1e696a381a1b0366bb6ccbb6bd4e50e73473fda88eab3a757b95e0d0d66c9531 AS git-cliff

FROM docker.io/library/docker:29.10.2-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439 AS docker
FROM registry.k8s.io/kubectl:v1.38.0@sha256:7e9c684fa950b451d3e0a1a70f58ed5896873280819abdf83987bddbac65e9c5 AS kubectl
FROM docker.io/library/node:26.15.1-trixie-slim@sha256:a74d637856659a6f5bb7e8e815a0c9c0be1901711ae0d0279c1e8a53e8d0c27e

RUN apt-get update \
    && apt-get install --no-install-recommends -y podman-remote skopeo bash ca-certificates curl git jq openssh-client tar gzip python3 python3-venv libicu76 gcc libc6-dev libssl3t64 libstdc++6 zlib1g nix-bin \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /etc/nix \
    && groupadd --system nixbld \
    && for builder in $(seq 1 10); do \
      useradd --system --gid nixbld --groups nixbld --no-create-home \
        --home-dir /var/empty --shell /usr/sbin/nologin "nixbld${builder}"; \
    done \
    && printf 'build-users-group = nixbld\n' > /etc/nix/nix.conf
COPY --from=docker /usr/local/bin/docker /usr/local/bin/docker
COPY --from=kubectl /bin/kubectl /usr/local/bin/kubectl
COPY --from=dnscontrol /out/dnscontrol /usr/local/bin/dnscontrol
COPY --from=dnscontrol /usr/local/go /usr/local/go
COPY --from=flux /usr/local/bin/flux /usr/local/bin/flux
COPY --from=flate /flate /usr/local/bin/flate
COPY --from=git-cliff /usr/local/bin/git-cliff /usr/local/bin/git-cliff
ENV NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_NOLOGO=1 \
    PATH="/opt/homelab-tools/node_modules/.bin:/opt/homelab-tools/python/bin:/usr/local/go/bin:${PATH}"
COPY package.json package-lock.json requirements-dev.txt /opt/homelab-tools/
RUN cd /opt/homelab-tools \
    && npm ci --ignore-scripts \
    && npm cache clean --force \
    && python3 -m venv python \
    && python/bin/pip install --no-cache-dir --disable-pip-version-check -r requirements-dev.txt \
    && go version && ruff --version && biome --version \
    && flux --version && flate --version && git-cliff --version && nix --version

ARG REVISION
ARG VERSION
ARG SOURCE_URL=https://forgejo.jetersen.dev/jetersen/homelab
LABEL org.opencontainers.image.title="Homelab Forgejo runner" \
      org.opencontainers.image.source=$SOURCE_URL \
      org.opencontainers.image.revision=$REVISION \
      org.opencontainers.image.version=$VERSION \
      org.opencontainers.image.description="Tools for homelab Forgejo Actions jobs"
ENTRYPOINT []
CMD ["bash"]
