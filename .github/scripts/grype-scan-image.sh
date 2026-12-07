#!/usr/bin/env bash
# Build the dbctl image for each released platform and scan it with Grype.
#
# Usage: grype-scan-image.sh <merged-output.json>
# Env:   GRYPE            path to the grype binary
#        IMAGE            image tag prefix; "-<arch>" is appended per platform
#        SEVERITY_CUTOFF  fail on fixable findings at or above this severity
#        PLATFORMS        space-separated platforms (default: linux/amd64 linux/arm64)
#
# Exit codes: 0 clean, 2 fixable findings at or above the cutoff, anything else an error.
set -euo pipefail

out=$1
platforms=${PLATFORMS:-linux/amd64 linux/arm64}
tmp=$(mktemp -d)
status=0

for platform in $platforms; do
  arch=${platform#*/}
  tag="${IMAGE}-${arch}"
  echo "::group::Build ${platform}"
  docker buildx build --pull --load --platform "$platform" -f docker/Dockerfile -t "$tag" .
  echo "::endgroup::"

  set +e
  "$GRYPE" "docker:${tag}" --only-fixed --fail-on "$SEVERITY_CUTOFF" -o json --file "${tmp}/${arch}.json"
  rc=$?
  set -e
  case $rc in
    0) ;;
    2) status=2 ;;
    *) echo "::error::Grype failed on ${platform} with exit code ${rc}"; exit "$rc" ;;
  esac

  echo "Fixable findings on ${platform}:"
  jq -r '.matches[] | "  \(.artifact.name) \(.artifact.version) -> \(.vulnerability.fix.versions | join(",")) \(.vulnerability.id) \(.vulnerability.severity)"' \
    "${tmp}/${arch}.json" | sort -u
done

jq -s '{matches: (map(.matches) | add)}' "$tmp"/*.json > "$out"
exit "$status"
