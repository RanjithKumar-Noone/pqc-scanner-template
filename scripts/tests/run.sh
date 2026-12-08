#!/usr/bin/env bash
# GH-13 — tests for scripts/template-selfcheck.sh.
# Each case copies the real .github/workflows/pqc-scan.yml, applies ONE mutation, and asserts the
# self-check fails with the expected rule (case_/step_) or still passes (ok_). Mutating the real
# workflow keeps the tests in step with it. Cases marked OQ-9/10/11 come from the S11b G4 review.
# ONLY=<regex> runs only the cases whose name matches (the real-workflow "good" check always runs).
# shellcheck disable=SC2016  # ${{ }} and $VARS in mutations are literal workflow text on purpose
set -euo pipefail
cd "$(dirname "$0")/../.."
check=scripts/template-selfcheck.sh
src=.github/workflows/pqc-scan.yml
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
pass=0; failed=0
SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
DIGEST=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

# ONLY must never silently shrink the suite: refused in CI, and an invalid regex is an error
# (a regex that matches no case fails at the end).
if [[ -n "${ONLY:-}" ]]; then
  if [[ "${CI:-}" == true ]]; then echo "ONLY must not be set in CI (it would skip cases): ONLY=$ONLY"; exit 2; fi
  rc=0
  # shellcheck disable=SC2319  # the status of the [[ =~ ]] test is wanted: 2 means an invalid regex
  [[ "" =~ $ONLY ]] 2>/dev/null || rc=$?
  if (( rc == 2 )); then echo "ONLY is not a valid regex: $ONLY"; exit 2; fi
fi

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

# The real workflow's (first) Registry login step, escaped for use in a sed replacement.
LOGIN_SED=$(awk '/^      - name: Registry login$/{p=1} p{print} p&&/--password-stdin$/{exit}' "$src" \
  | sed -e 's/[\\&#]/\\&/g' | sed -e ':a' -e 'N' -e '$!ba' -e 's/\n/\\n/g')
[[ -n "$LOGIN_SED" ]] || { echo "FAIL setup: no Registry login step in $src"; exit 1; }

# case_ <name> <expected RULE> <sed program applied to pqc-scan.yml> [<expected message text>]
# With a message, a line must carry both the rule and that text (fixed string), so a case cannot pass on
# another error of the same rule (S11b fix review, S1).
case_() {
  local name="$1" rule="$2" msg="${4:-}" d
  [[ "$name" =~ ${ONLY:-.} ]] || return 0  # ONLY=<regex> runs a subset of cases
  d=$(mutate "$1" "$3") || { echo "FAIL $name: mutation did not change the workflow"; failed=$((failed+1)); return; }
  if bash "$check" "$d" >"$d/out" 2>&1; then
    echo "FAIL $name: self-check passed, expected $rule"; failed=$((failed+1))
  elif grep -F " $rule " "$d/out" | grep -qF -- "$msg"; then
    echo "ok   $name ($rule)"; pass=$((pass+1))
  else
    echo "FAIL $name: expected $rule${msg:+ with '$msg'}, got:"; cat "$d/out"; failed=$((failed+1))
  fi
}

# step_ <name> <expected RULE> <YAML lines inserted as the first step(s) of the plan job>
step_() { case_ "$1" "$2" "0,/^    steps:\$/s##    steps:\\n$3#" "${4:-}"; }

# ok_ <name> <sed program> — a pinned/safe variant that must still pass (false-positive guard)
ok_() {
  local name="$1" d
  [[ "$name" =~ ${ONLY:-.} ]] || return 0  # ONLY=<regex> runs a subset of cases
  d=$(mutate "$1" "$2") || { echo "FAIL $name: mutation did not change the workflow"; failed=$((failed+1)); return; }
  if bash "$check" "$d" >"$d/out" 2>&1; then
    echo "ok   $name (passes)"; pass=$((pass+1))
  else
    echo "FAIL $name: expected pass, got:"; cat "$d/out"; failed=$((failed+1))
  fi
}

# other_ <name> <expected RULE> <workflow YAML> — the real pqc-scan.yml plus a second workflow file,
# so the template-wide rules are tested on a file other than pqc-scan.yml
other_() {
  local name="$1" rule="$2" d="$tmp/$1"; mkdir -p "$d"
  [[ "$name" =~ ${ONLY:-.} ]] || return 0  # ONLY=<regex> runs a subset of cases
  cp "$src" "$d/pqc-scan.yml"; printf '%b\n' "$3" > "$d/other.yml"
  if bash "$check" "$d" >"$d/out" 2>&1; then
    echo "FAIL $name: self-check passed, expected $rule"; failed=$((failed+1))
  elif grep -q "other.yml:[0-9]* $rule " "$d/out"; then
    echo "ok   $name ($rule)"; pass=$((pass+1))
  else
    echo "FAIL $name: expected $rule in other.yml, got:"; cat "$d/out"; failed=$((failed+1))
  fi
}
OTHER_HEAD='name: other
on: push
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    steps:'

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
case_ image-no-registry   IMAGE 's#ghcr.io/ranjithkumar-noone/pqc-agent@sha256:[0-9a-f]{64}#alpine:3.20#'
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
# GH-13 OQ-95: the only other trigger is the registration push (branches main/master, path pqc-scan.yml),
# and every job carries the dispatch guard, so a push run starts no job.
PUSH_KEYS='push trigger must set exactly branches and paths'
PUSH_BR='push branches must be exactly [main, master]'
PUSH_PATHS='push paths must be exactly [.github/workflows/pqc-scan.yml]'
ON_MSG='on: must be workflow_dispatch'
G="github.event_name == 'workflow_dispatch'"
case_ push-trigger        TRIGGER '/^    branches: \[main, master\]$/d; /^    paths: \[\.github\/workflows\/pqc-scan\.yml\]$/d' "$PUSH_KEYS"
case_ trig-push-no-paths  TRIGGER '/^    paths: \[\.github\/workflows\/pqc-scan\.yml\]$/d' "$PUSH_KEYS"
case_ trig-push-no-branches TRIGGER '/^    branches: \[main, master\]$/d' "$PUSH_KEYS"
case_ trig-push-extra-path TRIGGER 's#^    paths: \[\.github/workflows/pqc-scan\.yml\]$#    paths: [.github/workflows/pqc-scan.yml, pqc-scanner.yml]#' "$PUSH_PATHS"
case_ trig-push-glob-path TRIGGER 's#^    paths: \[\.github/workflows/pqc-scan\.yml\]$#    paths: ["**"]#' "$PUSH_PATHS"
case_ trig-push-extra-branch TRIGGER 's#^    branches: \[main, master\]$#    branches: [main, master, dev]#' "$PUSH_BR"
case_ trig-push-glob-branch TRIGGER 's#^    branches: \[main, master\]$#    branches: ["**"]#' "$PUSH_BR"
case_ trig-push-tags      TRIGGER 's#^(    paths: \[\.github/workflows/pqc-scan\.yml\])$#\1\n    tags: ["*"]#' "$PUSH_KEYS"
case_ trig-push-paths-ignore TRIGGER 's#^(    paths: \[\.github/workflows/pqc-scan\.yml\])$#\1\n    paths-ignore: [docs/x]#' "$PUSH_KEYS"
case_ trig-pull-request   TRIGGER 's#^  push:$#  pull_request:\n    paths: [.github/workflows/pqc-scan.yml]\n  push:#' "$ON_MSG"
case_ trig-schedule       TRIGGER 's#^  push:$#  schedule:\n    - cron: "0 0 * * *"\n  push:#' "$ON_MSG"
case_ trig-dispatch-gone  TRIGGER 's#^  workflow_dispatch:$#  workflow_call:#' "$ON_MSG"
case_ guard-plan-missing  GUARD "/^    if: $G\$/d" "job 'plan' must have exactly if:"
case_ guard-scan-missing  GUARD "s#^    if: $G && (needs\\..*)\$#    if: \\1#" "job 'scan' must have exactly if:"
case_ guard-plan-or-true  GUARD "s#^(    if: $G)\$#\\1 || true#" "job 'plan' must have exactly if:"
case_ guard-scan-or-true  GUARD "s#^(    if: $G && needs\\..*)\$#\\1 || true#" "job 'scan' must have exactly if:"
case_ guard-plan-push     GUARD "s#^    if: $G\$#    if: github.event_name == 'push'#" "job 'plan' must have exactly if:"
case_ guard-plan-always   GUARD "s#^    if: $G\$#    if: always()#" "job 'plan' must have exactly if:"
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

# --- G4 re-review (OQ-12): shell-form container CLIs, sandbox/audit/checkout evasions, allowlist ---
# IMAGE: container CLI in any other form
step_ cli-bash-c          IMAGE '      - run: bash -c "docker run --rm alpine:latest true"'
step_ cli-abs-path        IMAGE '      - run: /usr/bin/docker run --rm alpine:3.20 true'
step_ cli-quoted          IMAGE "      - run: '\"docker\" run --rm alpine:3.20 true'"
step_ cli-global-opt      IMAGE '      - run: docker --log-level error run --rm alpine:3.20 true'
step_ cli-podman          IMAGE '      - run: podman run --rm alpine:3.20 true'
step_ cli-compose         IMAGE '      - run: docker compose -f x.yml up'
case_ image-mismatch      IMAGE "0,/pqc-agent@sha256:[0-9a-f]{64}/s##pqc-agent@$DIGEST#"
# INJECTION outside run:
step_ inj-docker-args     INJECTION "      - uses: docker://alpine@$DIGEST\n        with:\n          entrypoint: sh\n          args: -c \"echo \${{ inputs.batch_id }}\""
# SANDBOX: the run-once step must be exactly the template
case_ sb-decoy-prefix     SANDBOX 's#^          docker run --rm --read-only#          true || docker run --rm --read-only#'
case_ sb-readonly-zero    SANDBOX 's#docker run --rm --read-only#docker run --rm --read-only=0#'
case_ sb-root-mount       SANDBOX 's#-v "\$PWD/pqc-audit:/audit"#-v "$PWD/pqc-audit:/audit" -v /:/host#'
case_ sb-var-run-mount    SANDBOX 's#-v "\$PWD/pqc-audit:/audit"#-v "$PWD/pqc-audit:/audit" -v /var/run:/var/run#'
case_ sb-seccomp          SANDBOX 's#docker run --rm --read-only#docker run --rm --security-opt seccomp=unconfined --read-only#'
case_ sb-device           SANDBOX 's#docker run --rm --read-only#docker run --rm --device /dev/fuse --read-only#'
case_ sb-quoted-run-once  SANDBOX 's#run-once --config#"run-once" --config#'
# agent 0.2.0-rc.5: the run-once script first creates pqc-audit/ writable for the image's uid 10001
case_ sb-no-audit-mkdir   SANDBOX '/^          mkdir -m 0777 pqc-audit &&$/d'
case_ sb-mkdir-other-dir  SANDBOX 's#mkdir -m 0777 pqc-audit &&#mkdir -m 0777 /tmp/x \&\&#'
case_ sb-mkdir-extra-cmd  SANDBOX 's#mkdir -m 0777 pqc-audit &&#mkdir -m 0777 pqc-audit \&\& chmod -R 0777 / \&\&#'
case_ sb-mkdir-or         SANDBOX 's#mkdir -m 0777 pqc-audit &&#mkdir -m 0777 pqc-audit ||#'
# AUDIT
case_ audit-always-false  AUDIT 's#^      - if: always\(\)$#      - if: always() \&\& false#'
case_ audit-retention-1   AUDIT 's#retention-days: 30#retention-days: 1#'
# CHECKOUT
case_ co-casing           CHECKOUT '0,/actions\/checkout@/s##Actions/checkout@#; 0,/persist-credentials: false/s##persist-credentials: false\n          repository: acme/secret-app#'
# review 3: a second checkout before the audit upload would `git clean` pqc-audit/ away
case_ co-audit-wipe       CHECKOUT "s#^(      - if: always\\(\\))\$#      - uses: actions/checkout@$SHA\\n        with:\\n          persist-credentials: false\\n\\1#"
case_ co-second-in-plan   CHECKOUT "s#^(      - name: Validate input)\$#      - uses: actions/checkout@$SHA\\n\\1#"
case_ co-missing-in-scan  CHECKOUT '/^  scan:/,${/actions\/checkout@/,+2d}'
# ALLOWLIST: anything not in the fixed shape of pqc-scan.yml
step_ al-git-clone        ALLOWLIST '      - run: git clone "https://x-access-token:$T@github.com/acme/app"'
step_ al-binary-run       ALLOWLIST '      - run: !!binary ZWNobyBoaQ=='
case_ al-no-validate      ALLOWLIST '/- name: Validate input/,/run: .\[\[/d'
case_ al-validate-if      ALLOWLIST 's#^(      - name: Validate input)$#\1\n        if: false#'
case_ al-validate-shell   ALLOWLIST 's#^(      - name: Validate input)$#\1\n        shell: python {0}#'
case_ al-bash-env         ALLOWLIST 's#^(          JOB: .*)$#\1\n          BASH_ENV: /tmp/x#'
case_ al-job-env          ALLOWLIST 's#^(  plan:)$#\1\n    env:\n      X: y#'
case_ al-top-defaults     ALLOWLIST 's#^(jobs:)$#defaults:\n  run:\n    shell: bash\n\1#'
case_ al-extra-job        ALLOWLIST 's#^(  plan:)$#  other:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi\n\1#'
case_ al-plan-id          ALLOWLIST 's#^      - id: plan$#      - id: planner#'
case_ al-second-reader    ALLOWLIST "s#^(      - if: always\\(\\))\$#      - uses: actions/create-github-app-token@$SHA\\n\\1#"  # review 4
# GH-13 registry: the optional GHCR login/logout pair for a private agent image (fix/S11b-agent-image).
# Every case asserts its own message, and the order cases change ONE job only, so the pair rule cannot
# make them pass (S11b fix review, S1/S2).
LOGOUT_YML='      - name: Registry logout\n        if: always()\n        run: docker logout ghcr.io'
PLAN_JOB='/^  plan:$/,/^  scan:$/'
SCAN_JOB='/^  scan:$/,$'
case_ reg-two-logins        REGISTRY "0,/^      - id: plan\$/s##$LOGIN_SED\\n      - id: plan#" "job 'plan' may have at most one registry login"
case_ reg-two-logouts       REGISTRY "0,/^      - name: Registry logout\$/s##$LOGOUT_YML\\n&#" "job 'plan' may have at most one registry login"
case_ reg-login-after-run   REGISTRY "$PLAN_JOB{/^      - name: Registry login\$/,/--password-stdin\$/d}; 0,/^      - name: Registry logout\$/s##$LOGIN_SED\\n      - name: Registry logout#" "job 'plan': registry login must come before the docker run step"
case_ reg-login-after-scan  REGISTRY "$SCAN_JOB{/^      - name: Registry login\$/,/--password-stdin\$/d}; s#^(      - if: always\\(\\))\$#$LOGIN_SED\\n\\1#" "job 'scan': registry login must come before the docker run step"
case_ reg-secret-in-run     INJECTION 's#"\$PQC_REGISTRY_TOKEN" \|#"${{ secrets.PQC_REGISTRY_TOKEN }}" |#' 'expression inside run:'
case_ reg-login-changed     REGISTRY '0,/docker login ghcr\.io/s##docker login docker.io#' 'registry login step must match its template'
case_ reg-login-echo-token  REGISTRY '0,/then echo "PQC_REGISTRY_TOKEN not set/s##then echo "$PQC_REGISTRY_TOKEN not set#' 'registry login step must match its template'
case_ reg-login-folded      REGISTRY '0,/^        run: \|$/s##        run: >#' 'registry login step must match its template'
case_ reg-extra-env         ALLOWLIST '0,/^(          PQC_REGISTRY_TOKEN: .*)$/s##\1\n          DOCKER_CONFIG: /tmp/x#' 'registry login step env must be exactly'
case_ reg-login-other-secret ALLOWLIST '0,/secrets\.PQC_REGISTRY_USER/s##secrets.PQC_READER_PRIVATE_KEY#' 'registry login step env must be exactly'
case_ reg-login-shell       ALLOWLIST '0,/^      - name: Registry login$/s##&\n        shell: sh#' "step key 'shell' is not allowed on the login step"
case_ reg-login-continue    ALLOWLIST '0,/^      - name: Registry login$/s##&\n        continue-on-error: true#' "step key 'continue-on-error' is not allowed on the login step"
case_ reg-login-id          ALLOWLIST '0,/^      - name: Registry login$/s##&\n        id: login#' "step key 'id' is not allowed on the login step"
case_ reg-login-if          ALLOWLIST '0,/^      - name: Registry login$/s##&\n        if: false#' "step key 'if' is not allowed on the login step"
case_ reg-logout-not-always REGISTRY '0,/^        if: always\(\)$/s##        if: success()#' 'registry logout must have exactly if: always()'
case_ reg-logout-changed    REGISTRY '0,/run: docker logout ghcr\.io$/s##run: docker logout ghcr.io \&\& docker run --rm alpine:3.20 true#' 'registry logout step must match its template'
case_ reg-logout-env        ALLOWLIST '0,/^      - name: Registry logout$/s##&\n        env:\n          DOCKER_CONFIG: /tmp/x#' "step key 'env' is not allowed on the logout step"
case_ reg-no-logout         REGISTRY '/^      - name: Registry logout$/,+2d' 'as a pair (got 1 login, 0 logout)'
case_ reg-logout-not-last   REGISTRY "$SCAN_JOB{/^      - name: Registry logout\$/,+2d}; s#^(      - if: always\\(\\))\$#$LOGOUT_YML\\n\\1#" "job 'scan': registry logout must be the last step"
case_ reg-logout-before-plan REGISTRY "$PLAN_JOB{/^      - name: Registry logout\$/,+2d}; 0,/^      - id: plan\$/s##$LOGOUT_YML\\n      - id: plan#" "job 'plan': registry logout must be the last step"
step_ reg-login-action      ALLOWLIST "      - uses: docker/login-action@$SHA\n        with:\n          registry: ghcr.io" 'step is not one of the allowed pqc-scan.yml steps'
# Template-wide rules on a second workflow file
other_ other-pin          PIN       "$OTHER_HEAD"'\n      - uses: actions/setup-node@v4'
other_ other-docker       IMAGE     "$OTHER_HEAD"'\n      - run: docker run --rm alpine:3.20 true'
other_ other-injection    INJECTION "$OTHER_HEAD"'\n      - run: echo ${{ github.event.head_commit.message }}'
other_ other-container    IMAGE     "${OTHER_HEAD%$'\n'*}"'\n    container: alpine:3.20\n    steps:\n      - run: echo hi'
other_ other-checkout     CHECKOUT  "$OTHER_HEAD"'\n      - uses: actions/checkout@'"$SHA"'\n        with:\n          repository: acme/app'
other_ other-registry-login  IMAGE  "$OTHER_HEAD"'\n      - env:\n          PQC_REGISTRY_USER: ${{ secrets.PQC_REGISTRY_USER }}\n          PQC_REGISTRY_TOKEN: ${{ secrets.PQC_REGISTRY_TOKEN }}\n        run: |\n          if [ -z "$PQC_REGISTRY_TOKEN" ]; then echo "PQC_REGISTRY_TOKEN not set: pulling the agent image anonymously"; exit 0; fi\n          printf '"'"'%s\\n'"'"' "$PQC_REGISTRY_TOKEN" | docker login ghcr.io -u "$PQC_REGISTRY_USER" --password-stdin'
other_ other-registry-logout IMAGE  "$OTHER_HEAD"'\n      - if: always()\n        run: docker logout ghcr.io'

# Pinned/safe variants that must pass (OQ-11 false positives and allowed customer edits)
ok_   ok-platform-option  's#docker run --rm --read-only#docker run --rm --platform linux/amd64 --read-only#'
ok_   ok-tag-and-digest   's#pqc-agent@sha256:#pqc-agent:0.1.0@sha256:#'
ok_   ok-flow-permissions '/^  (contents|id-token): /d; s#^permissions:$#permissions: { contents: read, id-token: write }#'
ok_   ok-tmpfs-size       's#size=4g#size=16g#'
ok_   ok-retention-90     's#retention-days: 30#retention-days: 90#'
ok_   ok-self-hosted      's#runs-on: ubuntu-latest#runs-on: [self-hosted, linux]#'
ok_   ok-max-parallel     's#max-parallel: 5 #max-parallel: 10 #'
ok_   ok-no-login         '/^      - name: Registry login$/,/--password-stdin$/d; /^      - name: Registry logout$/,+2d'  # public image
ok_   ok-login-renamed    's#name: Registry login#name: GHCR login#; s#name: Registry logout#name: GHCR logout#'
# GH-13 OQ-95: the registration push is optional; equivalent spellings of the push trigger and the guard pass
ok_   ok-no-push          '/^  push:$/,/^    paths: /d'
ok_   ok-branches-reordered 's#branches: \[main, master\]#branches: [master, main]#'
ok_   ok-branches-block   's#^    branches: \[main, master\]$#    branches:\n      - main\n      - master#'
ok_   ok-path-quoted      's#paths: \[\.github/workflows/pqc-scan\.yml\]#paths: [".github/workflows/pqc-scan.yml"]#'
ok_   ok-guard-wrapped    "s#^    if: $G\$#    if: \${{ $G }}#"

# Guards for the ONLY filter itself (run only in a full run; the child runs never recurse into these).
only_guard() { # <name> <expected exit> <expected text> <env assignments...>
  local name="$1" want="$2" text="$3" rc=0; shift 3
  [[ -z "${ONLY:-}" ]] || return 0
  env "$@" bash "$0" >"$tmp/$name.out" 2>&1 || rc=$?
  if [[ $rc -eq $want ]] && grep -q "$text" "$tmp/$name.out"; then
    echo "ok   $name (exit $rc)"; pass=$((pass+1))
  else
    echo "FAIL $name: expected exit $want with '$text', got exit $rc:"; cat "$tmp/$name.out"; failed=$((failed+1))
  fi
}
only_guard only-in-ci      2 'must not be set in CI' CI=true ONLY='^ok-'
only_guard only-bad-regex  2 'not a valid regex'     CI= ONLY='('
only_guard only-no-match   1 'matched no case'       CI= ONLY='^no-such-case$'

echo "passed: $pass, failed: $failed"
if [[ -n "${ONLY:-}" ]] && (( pass + failed <= 1 )); then
  echo "ONLY matched no case: ONLY=$ONLY"; exit 1
fi
[[ $failed -eq 0 ]]
