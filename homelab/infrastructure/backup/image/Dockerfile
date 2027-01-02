FROM docker.io/library/golang:1.27.5-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS source
ENV CGO_ENABLED=0 GOMAXPROCS=2 GOFLAGS="-p=2 -trimpath"
# WORKDIR includes SOURCE_DATE_EPOCH in its cache key. Use explicit paths so
# commit timestamps update image metadata without invalidating compilation.
COPY infrastructure/backup/image/go.mod infrastructure/backup/image/go.sum /src/
RUN --mount=type=cache,target=/go/pkg/mod go -C /src mod download
COPY infrastructure/backup/image/*.go /src/

FROM source AS build
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    go -C /src build -ldflags='-s -w' -o /backup-helper .

FROM gcr.io/distroless/static-debian13:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5
ARG SOURCE_URL=https://forgejo.jetersen.dev/jetersen/homelab
ARG REVISION
ARG VERSION
LABEL org.opencontainers.image.title="Application backup helpers" \
      org.opencontainers.image.source=$SOURCE_URL \
      org.opencontainers.image.revision=$REVISION \
      org.opencontainers.image.version=$VERSION
COPY --from=build --chmod=0555 /backup-helper /backup-helper
USER 1000:1000
ENTRYPOINT ["/backup-helper"]
