FROM docker.io/library/golang:1.27.5-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS build
RUN apk add --no-cache patch
WORKDIR /source
ADD --checksum=sha256:3b1d55499839b176c597133a9d3766f0081f2f04123ad808595d932411553d3a https://api.github.com/repos/mogenius/renovate-operator/tarball/7.2.0 /tmp/operator.tar.gz
RUN tar -xzf /tmp/operator.tar.gz --strip-components=1
COPY infrastructure/renovate/operator/pending-events.patch /tmp/pending-events.patch
RUN patch --batch --forward --fuzz=0 -p1 < /tmp/pending-events.patch
COPY infrastructure/renovate/operator/pending_events_test.go src/internal/utils/pending_events_test.go
COPY infrastructure/renovate/operator/forgejo_push_test.go src/webhook/forgejo_push_test.go
WORKDIR /source/src
RUN go test ./internal/utils ./webhook ./internal/crdManager ./internal/renovate ./gitProviderClients/forgejoProvider
RUN CGO_ENABLED=0 go build -tags timetzdata -trimpath -ldflags='-s -w -X main.Version=7.2.0-events.2' -o /operator ./cmd/main.go
FROM ghcr.io/mogenius/renovate-operator:7.2.0@sha256:78b16525ca33a2f4df287a26a33b4168cdac0f06374900690f4789c618c011ea
ARG REVISION
ARG VERSION
LABEL org.opencontainers.image.source="https://forgejo.jetersen.dev/jetersen/homelab" \
      org.opencontainers.image.revision=$REVISION \
      org.opencontainers.image.version=$VERSION
COPY --from=build /operator /app/renovate-operator
