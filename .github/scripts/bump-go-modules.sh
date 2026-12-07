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

# vgt A B: true when version A sorts strictly after version B.
vgt() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$1" ]; }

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
  target=$(awk -v m="$mod" '$1 == m {print $2}' "$work/targets.txt" | sort -V | tail -n1)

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
