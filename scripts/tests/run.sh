#!/usr/bin/env bash
# GH-13 — negative tests for scripts/template-selfcheck.sh.
# Each case copies the real .github/workflows/pqc-scan.yml, applies ONE mutation, and asserts the
# self-check fails with the expected rule. Mutating the real workflow keeps the tests in step with it.
set -euo pipefail
cd "$(dirname "$0")/../.."
check=scripts/template-selfcheck.sh
src=.github/workflows/pqc-scan.yml
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
pass=0; failed=0

# Good: the real workflow directory passes.
if bash "$check" .github/workflows >"$tmp/out" 2>&1; then
  echo "ok   good: real workflows pass"; pass=$((pass+1))
else
  echo "FAIL good: real workflows rejected"; cat "$tmp/out"; failed=$((failed+1))
fi

# case <name> <expected RULE> <sed program applied to pqc-scan.yml>
case_() {
  local name="$1" rule="$2" prog="$3" d="$tmp/$1"
  mkdir -p "$d"
  sed -E "$prog" "$src" > "$d/pqc-scan.yml"
  if cmp -s "$src" "$d/pqc-scan.yml"; then
    echo "FAIL $name: mutation did not change the workflow"; failed=$((failed+1)); return
  fi
  if bash "$check" "$d" >"$d/out" 2>&1; then
    echo "FAIL $name: self-check passed, expected $rule"; failed=$((failed+1))
  elif grep -q " $rule " "$d/out"; then
    echo "ok   $name ($rule)"; pass=$((pass+1))
  else
    echo "FAIL $name: expected $rule, got:"; cat "$d/out"; failed=$((failed+1))
  fi
}

# PIN
case_ unpinned-tag        PIN  's#actions/checkout@[0-9a-f]{40}#actions/checkout@v4#'
case_ short-sha           PIN  's#upload-artifact@([0-9a-f]{12})[0-9a-f]{28}#upload-artifact@\1#'
case_ placeholder-sha     PIN  '0,/actions\/checkout@[0-9a-f]{40}/s##actions/checkout@<pinned-sha>#'
case_ branch-ref          PIN  's#create-github-app-token@[0-9a-f]{40}#create-github-app-token@main#'
case_ docker-action-tag   PIN  's#- uses: actions/checkout@[0-9a-f]{40}.*#- uses: docker://alpine:3.20#'
# IMAGE
case_ image-tag           IMAGE 's#pqc-agent@sha256:[0-9a-f]{64}#pqc-agent:0.1.0#'
case_ image-placeholder   IMAGE 's#pqc-agent@sha256:[0-9a-f]{64}#pqc-agent@sha256:<digest>#'
case_ image-short-digest  IMAGE 's#pqc-agent@sha256:([0-9a-f]{10})[0-9a-f]{54}#pqc-agent@sha256:\1#'
case_ image-no-registry   IMAGE 's#ghcr.io/pqcready-dev/pqc-agent@sha256:[0-9a-f]{64}#alpine:3.20#'
# INJECTION
case_ inputs-in-run       INJECTION 's#--batch "\$BATCH"#--batch "${{ inputs.batch_id }}"#'
case_ event-inputs-in-run INJECTION "s#'\\[\\[ \"\\\$BATCH\"#'[[ \"\${{ github.event.inputs.batch_id }}\"#"
case_ matrix-in-run       INJECTION 's#--job "\$JOB"#--job "${{ matrix.job }}"#'
# PERMISSIONS
case_ extra-permission    PERMISSIONS 's#^  id-token: write.*#  id-token: write\n  issues: write#'
case_ contents-write      PERMISSIONS 's#^  contents: read.*#  contents: write#'
case_ write-all           PERMISSIONS '/^  (contents|id-token): /d; s#^permissions:$#permissions: write-all#'
case_ missing-permissions PERMISSIONS '/^permissions:$/d; /^  (contents|id-token): /d'
case_ job-permissions     PERMISSIONS 's#^(  plan:)$#\1\n    permissions:\n      contents: write#'
case_ flow-extra          PERMISSIONS '/^  (contents|id-token): /d; s#^permissions:$#permissions: { contents: read, id-token: write, actions: write }#'

echo "passed: $pass, failed: $failed"
[[ $failed -eq 0 ]]
