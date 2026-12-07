#!/usr/bin/env bash
# Bump every Go module that Grype reports with a fixable vulnerability.
#
# Usage: bump-go-modules.sh <grype.json>
#
# For each vulnerability the target is the lowest fixed version above the installed
# one (fix lists often span several release lines); for each module the target is the
# highest of those, so one bump clears every fixable finding for that module.
# Modules pinned by a same-path `replace` directive get only the replace moved;
# modules replaced by another path or a local directory are left for a manual fix.
set -euo pipefail

grype_json=$1
main_module=$(go list -m)
work=$(mktemp -d)

# vgt A B: true when version A is strictly newer than version B under semver
# precedence, which Go modules use: a pre-release or pseudo-version such as
# 1.2.4-0.20260101000000-abcdef123456 sorts before 1.2.4. Build metadata is ignored.
vgt() {
  awk -v a="${1#v}" -v b="${2#v}" '
    function isnum(x) { return x ~ /^[0-9]+$/ }
    # Compare pre-release identifier lists; returns -1, 0 or 1.
    function cmppre(x, y,   xs, ys, nx, ny, i) {
      if (x == y) return 0
      if (x == "") return 1
      if (y == "") return -1
      nx = split(x, xs, "."); ny = split(y, ys, ".")
      for (i = 1; i <= nx && i <= ny; i++) {
        if (xs[i] == ys[i]) continue
        if (isnum(xs[i]) && isnum(ys[i])) return (xs[i] + 0 > ys[i] + 0) ? 1 : -1
        if (isnum(xs[i])) return -1
        if (isnum(ys[i])) return 1
        return (xs[i] > ys[i]) ? 1 : -1
      }
      return (nx > ny) ? 1 : (nx < ny) ? -1 : 0
    }
    function parse(v, out,   core, dash, n, parts) {
      sub(/\+.*/, "", v)
      dash = index(v, "-")
      core = dash ? substr(v, 1, dash - 1) : v
      out["pre"] = dash ? substr(v, dash + 1) : ""
      n = split(core, parts, ".")
      out[1] = parts[1] + 0; out[2] = (n >= 2) ? parts[2] + 0 : 0; out[3] = (n >= 3) ? parts[3] + 0 : 0
    }
    BEGIN {
      parse(a, A); parse(b, B)
      for (i = 1; i <= 3; i++) if (A[i] != B[i]) exit (A[i] > B[i]) ? 0 : 1
      exit (cmppre(A["pre"], B["pre"]) > 0) ? 0 : 1
    }'
}

jq -r '.matches[]
    | select(.artifact.type == "go-module" and .artifact.name != "stdlib")
    | select(.vulnerability.fix.state == "fixed")
    | [.artifact.name, .artifact.version, .vulnerability.id, (.vulnerability.fix.versions | join(" "))]
    | @tsv' "$grype_json" | sort -u > "$work/findings.tsv"

: > "$work/targets.txt"
while IFS=$'\t' read -r mod installed vuln fixes; do
  [ "$mod" = "$main_module" ] && continue
  installed=${installed#v}
  best=""
  for fix in $fixes; do
    fix=${fix#v}
    vgt "$fix" "$installed" || continue
    if [ -z "$best" ] || vgt "$best" "$fix"; then best=$fix; fi
  done
  if [ -z "$best" ]; then
    echo "::warning::No fixed version of ${mod} above ${installed} for ${vuln}"
    continue
  fi
  echo "${mod} ${best}" >> "$work/targets.txt"
done < "$work/findings.tsv"

while read -r mod <&3; do
  target=""
  while read -r candidate; do
    if [ -z "$target" ] || vgt "$candidate" "$target"; then target=$candidate; fi
  done < <(awk -v m="$mod" '$1 == m {print $2}' "$work/targets.txt")

  replacement=$(go mod edit -json | jq -r --arg m "$mod" \
    'first(.Replace[]? | select(.Old.Path == $m) | "\(.New.Path) \(.New.Version // "")") // empty')
  if [ -n "$replacement" ]; then
    read -r new_path new_version <<< "$replacement"
    if [ "$new_path" = "$mod" ] && [ -n "$new_version" ]; then
      echo "go mod edit -replace=${mod}=${mod}@v${target}"
      go mod edit -replace="${mod}=${mod}@v${target}"
      # The replace decides the build version; `go get` here would rewrite the
      # require line and could downgrade modules that need a newer one.
      continue
    else
      echo "::warning::${mod} is replaced by ${new_path} ${new_version}; bump it by hand"
      continue
    fi
  fi

  echo "go get ${mod}@v${target}"
  go get "${mod}@v${target}"
done 3< <(awk '{print $1}' "$work/targets.txt" | sort -u)

go mod tidy
