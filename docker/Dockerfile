# Build the dbctl image
# includes dbctl and configurations.

## docker buildx build injected build-args:
#BUILDPLATFORM — matches the current machine. (e.g. linux/amd64)
#BUILDOS — os component of BUILDPLATFORM, e.g. linux
#BUILDARCH — e.g. amd64, arm64, riscv64
#BUILDVARIANT — used to set build ARM variant, e.g. v7
#TARGETPLATFORM — The value set with --platform flag on build
#TARGETOS - OS component from --platform, e.g. linux
#TARGETARCH - Architecture from --platform, e.g. arm64
#TARGETVARIANT - used to set target ARM variant, e.g. v7

ARG GO_VERSION=1.27.5-alpine
                                                                                
FROM --platform=${BUILDPLATFORM} golang:${GO_VERSION} as builder

ARG TARGETOS
ARG TARGETARCH
ARG GOPROXY
# ARG GOPROXY=https://goproxy.cn
ARG LD_FLAGS="-s -w"

# ENV GONOPROXY=github.com/apecloud
# ENV GONOSUMDB=github.com/apecloud
# ENV GOPRIVATE=github.com/apecloud
ENV GOPROXY=${GOPROXY}

WORKDIR /src

RUN --mount=type=bind,target=. \
    --mount=type=cache,target=/go/pkg/mod \
    go mod download

RUN --mount=type=bind,target=. \
    --mount=type=cache,target=/root/.cache/go-build \
    --mount=type=cache,target=/go/pkg/mod \
    CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} go build -ldflags="${LD_FLAGS}" -a -o /out/dbctl cmd/dbctl/main.go

# Debian slim instead of Alpine: Alpine's busybox (required by every Alpine
# image) has had High CVEs whose fixes were not built for arm64. The image is
# only used to copy the static dbctl binary and /config (via `cp`).
FROM docker.io/debian:trixie-slim AS dist

# Pull in security fixes published after the base image was built.
# Docker layer caching would otherwise reuse a stale layer: pass a fresh value
# (the release workflow uses its run id and attempt) so this layer is rebuilt.
ARG PKG_UPGRADE_CACHE_BUST
RUN echo "package upgrade cache bust: ${PKG_UPGRADE_CACHE_BUST}" \
    && apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/*

COPY ./config /config
COPY --from=builder /out/dbctl /bin

USER 65532:65532
