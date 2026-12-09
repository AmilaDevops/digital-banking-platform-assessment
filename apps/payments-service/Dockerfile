# syntax=docker/dockerfile:1.10
# Base images come through the Harbor proxy cache and are pinned by digest in
# CI (renovate bumps the digests); tags are kept here for readability.
ARG REGISTRY=harbor.bank.local/mirror-dockerhub
ARG GO_IMAGE=${REGISTRY}/library/golang:1.24-alpine
ARG RUNTIME_IMAGE=harbor.bank.local/mirror-gcr/distroless/static-debian12:nonroot

# ---- build ------------------------------------------------------------------
FROM ${GO_IMAGE} AS build
WORKDIR /src

# Dependencies first so this layer is cached across source-only changes.
COPY go.mod ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download

COPY . .
ARG VERSION=dev
ARG TARGETOS=linux
ARG TARGETARCH=amd64
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -buildvcs=false \
      -ldflags="-s -w -X main.version=${VERSION}" \
      -o /out/app .

# ---- runtime ----------------------------------------------------------------
# distroless/static: no shell, no package manager, ~2 MB. Runs as UID 65532.
FROM ${RUNTIME_IMAGE}
ARG VERSION=dev
LABEL org.opencontainers.image.source="https://gitlab.bank.local/platform/bfsi-platform" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.vendor="Digital Banking Platform"
ENV APP_VERSION=${VERSION}
COPY --from=build /out/app /app
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/app"]
