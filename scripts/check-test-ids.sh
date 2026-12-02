#!/usr/bin/env bash
# Usage: scripts/check-test-ids.sh <spec.md> [--only '<regex>'] [test-root ...]
#   --only  limits the check to the IDs of the current step, e.g. --only '^(J|N|FP)-|^O-0[1-8]$'
# Exemptions (manual/perf/workflow-only tests): one ID per line in docs/test-exemptions.txt with a reason.
set -euo pipefail
spec="$1"; shift
only='.*'
if [[ "${1:-}" == "--only" ]]; then only="$2"; shift 2; fi
roots=("${@:-.}")
exempt="docs/test-exemptions.txt"
missing=0; total=0
ids=$(grep -oE '^ *(\| *|- )[A-Z]{1,5}-[0-9]{2}\b' "$spec" | grep -oE '[A-Z]{1,5}-[0-9]{2}' | grep -E "$only" | sort -u || true)
for id in $ids; do
  total=$((total+1))
  if [[ -f "$exempt" ]] && grep -qE "^${id}\b" "$exempt"; then echo "EXEMPT : $id"; continue; fi
  m="${id/-/}_"
  # Accepted forms: method name prefix (J01_), quoted ID ('UI-04 …', @DisplayName("J-10 …")),
  # fixture label (id: J-10 in expected-findings.yaml), workflow step (name: AC-02 …), comment (# MP-01 in invoker.properties)
  if ! grep -rqE "(\b${m}|['\"\`]${id}\b|\bid: *${id}\b|\bname: *${id}\b|# *${id}\b)" "${roots[@]}" \
       --exclude-dir=docs --exclude-dir=node_modules --exclude-dir=target --exclude-dir=.git \
       --include='*.java' --include='*.ts' --include='*.tsx' --include='*.yml' --include='*.yaml' \
       --include='*.sh' --include='*.properties'; then
    echo "MISSING: $id"; missing=$((missing+1))
  fi
done
echo "IDs: $total, missing: $missing"
[[ $total -gt 0 ]] || { echo "No IDs matched — check the --only filter"; exit 1; }
[[ $missing -eq 0 ]]
