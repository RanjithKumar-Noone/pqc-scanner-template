#!/usr/bin/env bash
# GH-13 — tests for scripts/template-selfcheck.sh.
# Each case copies the real .github/workflows/pqc-scan.yml, applies ONE mutation, and asserts the
# self-check fails with the expected rule (case_/step_) or still passes (ok_). Mutating the real
# workflow keeps the tests in step with it. Cases marked OQ-9/10/11 come from the S11b G4 review.
# shellcheck disable=SC2016  # ${{ }} and $VARS in mutations are literal workflow text on purpose
set -euo pipefail
cd "$(dirname "$0")/../.."
check=scripts/template-selfcheck.sh
src=.github/workflows/pqc-scan.yml
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
pass=0; failed=0
SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
DIGEST=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

# Good: the real workflow directory passes.
if bash "$check" .github/workflows >"$tmp/out" 2>&1; then
  echo "ok   good: real workflows pass"; pass=$((pass+1))
else
  echo "FAIL good: real workflows rejected"; cat "$tmp/out"; failed=$((failed+1))
fi

mutate() { # <name> <sed program> → prints dir, or returns 1 if the mutation changed nothing
  local d="$tmp/$1"; mkdir -p "$d"
  sed -E "$2" "$src" > "$d/pqc-scan.yml"
  if cmp -s "$src" "$d/pqc-scan.yml"; then return 1; fi
  echo "$d"
}

# case_ <name> <expected RULE> <sed program applied to pqc-scan.yml>
case_() {
  local name="$1" rule="$2" d
  d=$(mutate "$1" "$3") || { echo "FAIL $name: mutation did not change the workflow"; failed=$((failed+1)); return; }
  if bash "$check" "$d" >"$d/out" 2>&1; then
    echo "FAIL $name: self-check passed, expected $rule"; failed=$((failed+1))
  elif grep -q " $rule " "$d/out"; then
    echo "ok   $name ($rule)"; pass=$((pass+1))
  else
    echo "FAIL $name: expected $rule, got:"; cat "$d/out"; failed=$((failed+1))
  fi
}

# step_ <name> <expected RULE> <YAML lines inserted as the first step(s) of the plan job>
step_() { case_ "$1" "$2" "0,/^    steps:\$/s##    steps:\\n$3#"; }

# ok_ <name> <sed program> — a pinned/safe variant that must still pass (false-positive guard)
ok_() {
  local name="$1" d
  d=$(mutate "$1" "$2") || { echo "FAIL $name: mutation did not change the workflow"; failed=$((failed+1)); return; }
  if bash "$check" "$d" >"$d/out" 2>&1; then
    echo "ok   $name (passes)"; pass=$((pass+1))
  else
    echo "FAIL $name: expected pass, got:"; cat "$d/out"; failed=$((failed+1))
  fi
}

# PIN
case_ unpinned-tag        PIN  's#actions/checkout@[0-9a-f]{40}#actions/checkout@v4#'
case_ short-sha           PIN  's#upload-artifact@([0-9a-f]{12})[0-9a-f]{28}#upload-artifact@\1#'
case_ placeholder-sha     PIN  '0,/actions\/checkout@[0-9a-f]{40}/s##actions/checkout@<pinned-sha>#'
case_ branch-ref          PIN  's#create-github-app-token@[0-9a-f]{40}#create-github-app-token@main#'
case_ docker-action-tag   PIN  's#- uses: actions/checkout@[0-9a-f]{40}.*#- uses: docker://alpine:3.20#'
step_ pin-flow-step       PIN  '      - { uses: actions/setup-node@v4 }'                          # OQ-9
step_ pin-quoted-key      PIN  '      - "uses": actions/setup-node@v4'                            # OQ-9
case_ pin-reusable-job    PIN  's#^(  plan:)$#  reuse:\n    uses: acme/wf/.github/workflows/x.yml@main\n\1#'
# IMAGE
case_ image-tag           IMAGE 's#pqc-agent@sha256:[0-9a-f]{64}#pqc-agent:0.1.0#'
case_ image-placeholder   IMAGE 's#pqc-agent@sha256:[0-9a-f]{64}#pqc-agent@sha256:<digest>#'
case_ image-short-digest  IMAGE 's#pqc-agent@sha256:([0-9a-f]{10})[0-9a-f]{54}#pqc-agent@sha256:\1#'
case_ image-no-registry   IMAGE 's#ghcr.io/pqcready-dev/pqc-agent@sha256:[0-9a-f]{64}#alpine:3.20#'
step_ image-arg-decoy     IMAGE "      - run: docker run --rm alpine:3.20 echo ghcr.io/x/y@$DIGEST"  # OQ-9
step_ image-container-run IMAGE '      - run: docker container run --rm alpine:3.20 true'          # OQ-9
step_ image-two-spaces    IMAGE '      - run: docker  run --rm alpine:3.20 true'                   # OQ-9
step_ image-create        IMAGE '      - run: docker create alpine:3.20'                           # OQ-9
step_ image-variable      IMAGE '      - run: docker run --rm "$IMG" true'
step_ image-unknown-opt   IMAGE "      - run: docker run --frobnicate x ghcr.io/x/y@$DIGEST"
case_ image-job-container IMAGE 's#^(  plan:)$#\1\n    container: alpine:3.20#'                 # OQ-9
case_ image-job-service   IMAGE 's#^(  plan:)$#\1\n    services:\n      db:\n        image: postgres:16#'  # OQ-9
# INJECTION
case_ inputs-in-run       INJECTION 's#--batch "\$BATCH"#--batch "${{ inputs.batch_id }}"#'
case_ event-inputs-in-run INJECTION "s#'\\[\\[ \"\\\$BATCH\"#'[[ \"\${{ github.event.inputs.batch_id }}\"#"
case_ matrix-in-run       INJECTION 's#--job "\$JOB"#--job "${{ matrix.job }}"#'
step_ inj-plain-multiline INJECTION '      - run: echo start\n          ${{ inputs.batch_id }}'       # OQ-9
step_ inj-dquoted-multi   INJECTION '      - run: "echo\n          ${{ inputs.batch_id }}"'           # OQ-9
step_ inj-flow-step       INJECTION '      - { run: "echo ${{ inputs.batch_id }}" }'               # OQ-9
step_ inj-quoted-key      INJECTION '      - "run": echo ${{ inputs.batch_id }}'                   # OQ-9
step_ inj-github-script   INJECTION "      - uses: actions/github-script@$SHA\n        with:\n          script: console.log('\${{ inputs.batch_id }}')"  # OQ-9
# PERMISSIONS
case_ extra-permission    PERMISSIONS 's#^  id-token: write.*#  id-token: write\n  issues: write#'
case_ contents-write      PERMISSIONS 's#^  contents: read.*#  contents: write#'
case_ write-all           PERMISSIONS '/^  (contents|id-token): /d; s#^permissions:$#permissions: write-all#'
case_ missing-permissions PERMISSIONS '/^permissions:$/d; /^  (contents|id-token): /d'
case_ job-permissions     PERMISSIONS 's#^(  plan:)$#\1\n    permissions:\n      contents: write#'
case_ flow-extra          PERMISSIONS '/^  (contents|id-token): /d; s#^permissions:$#permissions: { contents: read, id-token: write, actions: write }#'
case_ perm-col0-comment   PERMISSIONS 's#^(  id-token: write.*)$#\1\n\# note\n  actions: write#'            # OQ-9
case_ perm-quoted-key     PERMISSIONS 's#^(  id-token: write.*)$#\1\n  "actions": write#'                # OQ-9
case_ perm-job-quoted     PERMISSIONS 's#^(  plan:)$#\1\n    "permissions": write-all#'                    # OQ-9
# TRIGGER (OQ-10)
case_ extra-trigger       TRIGGER 's#^on:$#on:\n  pull_request_target:#'
case_ push-trigger        TRIGGER 's#^on:$#on:\n  push:#'
# CHECKOUT (OQ-10)
case_ checkout-repository CHECKOUT '0,/persist-credentials: false/s##persist-credentials: false\n          repository: acme/other#'
case_ checkout-token      CHECKOUT '0,/persist-credentials: false/s##persist-credentials: false\n          token: ${{ secrets.OTHER }}#'
# SANDBOX (OQ-10)
case_ scan-no-readonly    SANDBOX 's#docker run --rm --read-only #docker run --rm #'
case_ scan-no-tmpfs       SANDBOX 's# --tmpfs /work:rw,size=4g##'
case_ scan-privileged     SANDBOX 's#docker run --rm --read-only#docker run --rm --privileged --read-only#'
case_ scan-network-host   SANDBOX 's#docker run --rm --read-only#docker run --rm --network host --read-only#'
case_ scan-docker-sock    SANDBOX 's#docker run --rm --read-only#docker run --rm -v /var/run/docker.sock:/var/run/docker.sock --read-only#'
case_ scan-cap-add        SANDBOX 's#docker run --rm --read-only#docker run --rm --cap-add=SYS_ADMIN --read-only#'
case_ no-run-once         SANDBOX 's#run-once --config#scan --config#'
# AUDIT (OQ-10)
case_ audit-not-always    AUDIT 's#^      - if: always\(\)$#      - if: success()#'
case_ audit-other-path    AUDIT 's#path: pqc-audit/#path: other/#'
case_ audit-no-retention  AUDIT '/retention-days: 30/d'
# Pinned/safe variants that must pass (OQ-11 false positives)
ok_   ok-platform-option  's#docker run --rm --read-only#docker run --rm --platform linux/amd64 --read-only#'
ok_   ok-tag-and-digest   's#pqc-agent@sha256:#pqc-agent:0.1.0@sha256:#'
ok_   ok-flow-permissions '/^  (contents|id-token): /d; s#^permissions:$#permissions: { contents: read, id-token: write }#'
ok_   ok-equals-options   's#--tmpfs /work:rw,size=4g#--tmpfs=/work:rw,size=4g#'

echo "passed: $pass, failed: $failed"
[[ $failed -eq 0 ]]
