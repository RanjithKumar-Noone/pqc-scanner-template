#!/usr/bin/env bash
# GH-13 — template self-check (P2-05 §4.4 / §5). actionlint runs separately (template-selfcheck.yml).
# Usage: scripts/template-selfcheck.sh <workflow-dir>
#
# Workflows are parsed as YAML by yq (mikefarah/yq, MIT, image pinned by digest below), so flow
# mappings, quoted keys, multi-line scalars, tags, comments and anchors are seen as GitHub sees them.
# Each failure prints "file:line RULE message"; exit 1 if any rule fails.
#
# pqc-scan.yml is checked against an ALLOWLIST: it may contain only the fixed §4.4 shape. Every
# top-level key, job, job key, step, step key, `with:` and `env:` entry must be one of the allowed
# ones, and the two `docker run` scripts must match their exact templates (only the tmpfs size, the
# image tag/digest and an optional `--platform` may vary), as must the optional registry login/logout
# steps (byte for byte). Anything else fails, however it is written.
#
# Rules:
#   PIN         (all files) every `uses:` pinned to a 40-char commit SHA; docker:// only by @sha256 digest
#   IMAGE       (all files) job `container:`/`services:` images pinned by @sha256; no container CLI
#               (docker, podman, nerdctl, buildah) in any run: script except the pqc-scan templates (the
#               two docker run scripts, registry login/logout); both docker run templates use the same
#               digest-pinned agent image
#   INJECTION   (all files) no ${{ }} in run:, in `with: script:`, or in a docker:// step's `with:`
#   CHECKOUT    (all files) actions/checkout (any casing) never gets repository:, token: or ssh-key:
#               (pqc-scan) exactly one checkout per job, as its first step
#   PERMISSIONS (pqc-scan) top-level permissions exactly contents: read + id-token: write; none per job
#   TRIGGER     (pqc-scan) on: exactly workflow_dispatch, plus optionally the registration push (OQ 95):
#               push with exactly branches [main, master] and paths [.github/workflows/pqc-scan.yml]
#   GUARD       (pqc-scan) every job's if: is exactly the dispatch guard (plan, other jobs:
#               github.event_name == 'workflow_dispatch'; scan: that && needs.plan.outputs.jobs != '[]'),
#               so a push run starts no job; an optional ${{ }} wrapper is allowed
#   SANDBOX     (pqc-scan) exactly one run-once step, matching the read-only/tmpfs template (incl. its
#               leading `mkdir -m 0777 pqc-audit &&`)
#   AUDIT       (pqc-scan) upload-artifact after run-once with if: always(), path pqc-audit/, retention ≥ 30
#   REGISTRY    (pqc-scan) optional GHCR login/logout pair per job (private agent image): login exactly the
#               LOGIN template with env exactly ENV_LOGIN, before the job's docker run; logout exactly
#               `docker logout ghcr.io` with if: always(), as the job's last step; at most one of each
#   ALLOWLIST   (pqc-scan) anything outside the fixed shape above
#
# Set PQC_YQ to a local mikefarah/yq v4 command to skip Docker (e.g. PQC_YQ=yq).
# shellcheck disable=SC2016  # yq variables and literal ${{ / $VAR template text, not shell expansions
set -euo pipefail

YQ_IMAGE=mikefarah/yq@sha256:7834187596ad56fd5a81436114e0b0b9dd54c91bb43946d1f7145b2be5f9c3d2 # 4.54.3

dir="${1:?usage: $0 <workflow-dir>}"
[[ -d "$dir" ]] || { echo "not a directory: $dir"; exit 2; }
shopt -s nullglob
files=("$dir"/*.yml "$dir"/*.yaml)
[[ ${#files[@]} -gt 0 ]] || { echo "$dir: no workflow files"; exit 1; }

fail=0
report() { echo "$1"; fail=1; }
b64d() { local s="${1#x}"; [[ -n "$s" ]] && printf '%s' "$s" | base64 -d || true; }
norm() { printf '%s' "$1" | tr -s '[:space:]' ' ' | sed -e 's/^ //' -e 's/ $//'; }
in_list() { [[ " $2 " == *" $1 "* ]]; }

yq_run() {
  if [[ -n "${PQC_YQ:-}" ]]; then $PQC_YQ "$@"
  else MSYS_NO_PATHCONV=1 docker run --rm -i "$YQ_IMAGE" "$@"; fi
}

# One TSV record per fact; value fields are "x" + base64 so empty fields never collapse.
# yq quirks: `if` is a keyword (use ["if"]); comma alternatives must be grouped in ( ) or later ones
# can be dropped — a missing TOPPERM/ON record fails the check (PARSE).
EXTRACT='explode(.) | (
( to_entries | .[] | ["TOPKEY", (.value|line), "-", "x" + (.key|@base64)] ),
( (.jobs // {}) | to_entries | .[] | .key as $j | .value as $v | (
  ( $v | to_entries | .[] | ["JOBKEY", (.value|line), $j, "x" + (.key|@base64)] ),
  ( ["JOBIF", ($v|line), $j, "x" + ((($v["if"] // "")|to_string)|@base64)] ),
  ( $v | select(has("uses")) | ["JOBUSES", (.uses|line), $j, "x" + (.uses|to_string|@base64)] ),
  ( $v | select(has("permissions")) | ["JOBPERM", (.permissions|line), $j, "x"] ),
  ( $v | select(has("container")) | .container as $c |
      ["CONTAINER", ($c|line), $j, "x" + (((($c|select(tag=="!!map")|.image) // $c)|to_string)|@base64)] ),
  ( $v | select(has("services")) | .services[] as $s |
      ["CONTAINER", ($s|line), $j, "x" + (((($s|select(tag=="!!map")|.image) // $s)|to_string)|@base64)] ),
  ( ($v.steps // []) | to_entries | .[] | .key as $i | .value as $s | (
    ( ["STEP", ($s|line), $j, $i,
       "x" + (($s|keys|join(","))|@base64),
       "x" + ((($s.uses // "")|to_string)|@base64),
       "x" + ((($s["if"] // "")|to_string)|@base64),
       "x" + ((($s.run // "")|to_string)|@base64),
       "x" + (($s.run|tag)|@base64),
       "x" + ((($s.id // "")|to_string)|@base64)] ),
    ( ($s.with // {}) | to_entries | .[] |
       ["WITH", (.value|line), $j, $i, "x" + (.key|@base64), "x" + ((.value|to_string)|@base64)] ),
    ( ($s.env // {}) | to_entries | .[] |
       ["ENV", (.value|line), $j, $i, "x" + (.key|@base64), "x" + ((.value|to_string)|@base64)] )
  ) )
) ),
["TOPPERM", (.permissions|line), "-", "x" + (((.permissions|select(tag=="!!map")|to_entries|sort_by(.key)|map(.key + "=" + (.value|to_string))|join(",")) // ("SCALAR=" + (.permissions|to_string)))|@base64)],
["ON", (.on|line), "-", "x" + (((.on|select(tag=="!!map")|keys|sort|join(",")) // ("SCALAR=" + (.on|to_string)))|@base64)],
( .on | select(tag=="!!map") | select(has("push")) | .push as $p |
  ["ONPUSH", ($p|line), "-",
   "x" + ((($p|select(tag=="!!map")|keys|sort|join(",")) // ("SCALAR=" + ($p|tag)))|@base64),
   "x" + ((($p.branches|select(tag=="!!seq")|map(to_string)|sort|join(",")) // ("SCALAR=" + ($p.branches|to_string)))|@base64),
   "x" + ((($p.paths|select(tag=="!!seq")|map(to_string)|sort|join(",")) // ("SCALAR=" + ($p.paths|to_string)))|@base64)] ))'

IMG='[a-z0-9][a-z0-9._-]*(:[0-9]+)?(/[a-z0-9._-]+)*(:[A-Za-z0-9_][A-Za-z0-9_.-]*)?@sha256:[0-9a-f]{64}'
IMAGE_RE="^${IMG}\$"
PLAT='(--platform [a-z0-9/._-]+ )?'
# The only two container invocations allowed in pqc-scan.yml (whitespace-normalised). Group 2 = image.
# run-once first creates pqc-audit/ with mode 0777: the agent image runs as uid 10001 (agent 0.2.0-rc.5).
PLAN_RE='^docker run --rm '"$PLAT"'-v "\$PWD/pqc-scanner\.yml:/cfg\.yml:ro" -e ACTIONS_ID_TOKEN_REQUEST_URL -e ACTIONS_ID_TOKEN_REQUEST_TOKEN ('"$IMG"') plan --config /cfg\.yml --batch "\$BATCH" >> "\$GITHUB_OUTPUT"$'
SCAN_RE='^mkdir -m 0777 pqc-audit && docker run --rm '"$PLAT"'--read-only --tmpfs /work:rw,size=[0-9]+[kmg] -v "\$PWD/pqc-scanner\.yml:/cfg\.yml:ro" -v "\$PWD/pqc-audit:/audit" -e PQC_SCM_TOKEN -e ACTIONS_ID_TOKEN_REQUEST_URL -e ACTIONS_ID_TOKEN_REQUEST_TOKEN ('"$IMG"') run-once --config /cfg\.yml --job "\$JOB"$'
VALIDATE='[[ "$BATCH" =~ ^[0-9a-f-]{36}$ ]] || { echo "invalid batch id"; exit 1; }'
CLI_RE='(^|[^A-Za-z0-9_-])(docker|podman|nerdctl|buildah)([^A-Za-z0-9_-]|$)'
# The optional registry login/logout steps (private agent image), compared byte for byte (not normalised).
# The token reaches docker only through stdin; an empty secret means an anonymous pull.
LOGIN=$(cat <<'EOF'
if [ -z "$PQC_REGISTRY_TOKEN" ]; then echo "PQC_REGISTRY_TOKEN not set: pulling the agent image anonymously"; exit 0; fi
printf '%s\n' "$PQC_REGISTRY_TOKEN" | docker login ghcr.io -u "$PQC_REGISTRY_USER" --password-stdin
EOF
)
LOGOUT='docker logout ghcr.io'
REG_RE='(^|[^A-Za-z0-9_-])docker[[:space:]]+(login|logout)([^A-Za-z0-9_-]|$)'

TOP_KEYS="name run-name on permissions jobs concurrency"
JOB_KEYS="name runs-on needs if outputs strategy steps timeout-minutes"
ENV_BATCH='BATCH=${{ inputs.batch_id }}'
ENV_SCAN='JOB=${{ matrix.job }} PQC_SCM_TOKEN=${{ steps.reader.outputs.token }}'
ENV_LOGIN='PQC_REGISTRY_TOKEN=${{ secrets.PQC_REGISTRY_TOKEN }} PQC_REGISTRY_USER=${{ secrets.PQC_REGISTRY_USER }}'
# OQ 95: the registration push trigger and the job guard that keeps a push run from starting any job.
PUSH_BRANCHES='main,master'
PUSH_PATHS='.github/workflows/pqc-scan.yml'
GUARD_EXPR="github.event_name == 'workflow_dispatch'"
GUARD_SCAN="$GUARD_EXPR && needs.plan.outputs.jobs != '[]'"
GUARD_WRAP='^\$\{\{ ?(.*[^ ]) ?\}\}$'

check_image() { # <file> <line> <image> <what>
  [[ "$3" =~ $IMAGE_RE ]] && return 0
  report "$1:$2 IMAGE $4 not pinned by @sha256 digest: ${3:-<none>}"
}

# with:/env: entries of one step as sorted "k=v" (whitespace-normalised); keys of a step's with:
kv() { local pre="$2|" k out=()
  local -n ref="$1"
  for k in "${!ref[@]}"; do [[ "$k" == "$pre"* ]] && out+=("${k#"$pre"}=$(norm "${ref[$k]}")"); done
  ((${#out[@]})) && printf '%s\n' "${out[@]}" | sort | paste -sd' ' - || true; }
wkeys() { local pre="$1|" k
  for k in "${!W[@]}"; do [[ "$k" == "$pre"* ]] && printf '%s\n' "${k#"$pre"}"; done; }

for f in "${files[@]}"; do
  is_scan=0; [[ "$(basename "$f")" == pqc-scan.yml ]] && is_scan=1
  if ! recs=$(yq_run -o=tsv "$EXTRACT" < "$f" 2>&1); then
    report "$f:0 PARSE yq could not parse the workflow: $recs"; continue
  fi
  unset S_LINE S_KEYS S_USES S_IF S_RUN S_TAG S_ID W E JOBSTEPS JOB_IF JOB_IF_LN
  declare -A S_LINE=() S_KEYS=() S_USES=() S_IF=() S_RUN=() S_TAG=() S_ID=() W=() E=() JOBSTEPS=() JOB_IF=() JOB_IF_LN=()
  jobs_seen=""; seen_top=0; on_push=0; seen_push=0

  while IFS=$'\t' read -r kind ln job a b c d e g h; do
    case "$kind" in
      TOPKEY)
        k=$(b64d "$a")
        if (( is_scan )) && ! in_list "$k" "$TOP_KEYS"; then
          report "$f:$ln ALLOWLIST top-level key '$k' is not allowed in pqc-scan.yml"
        fi ;;
      JOBKEY)
        k=$(b64d "$a")
        in_list "$job" "$jobs_seen" || jobs_seen="$jobs_seen $job"
        if (( is_scan )) && ! in_list "$k" "$JOB_KEYS"; then
          report "$f:$ln ALLOWLIST job '$job' key '$k' is not allowed in pqc-scan.yml"
        fi ;;
      JOBUSES)   report "$f:$ln PIN reusable workflow calls are not allowed: $(b64d "$a")" ;;
      CONTAINER) check_image "$f" "$ln" "$(b64d "$a")" "job container/service image" ;;
      JOBPERM)   if (( is_scan )); then report "$f:$ln PERMISSIONS job-level permissions are not allowed (job $job)"; fi ;;
      STEP)
        id="$job|$a"
        JOBSTEPS[$job]="${JOBSTEPS[$job]:-} $a"
        S_LINE[$id]=$ln; S_KEYS[$id]=$(b64d "$b"); S_USES[$id]=$(b64d "$c"); S_IF[$id]=$(b64d "$d")
        S_RUN[$id]=$(b64d "$e"); S_TAG[$id]=$(b64d "$g"); S_ID[$id]=$(b64d "$h") ;;
      WITH) W["$job|$a|$(b64d "$b")"]=$(b64d "$c") ;;
      ENV)
        # shellcheck disable=SC2034  # E is read through the nameref in kv()
        E["$job|$a|$(b64d "$b")"]=$(b64d "$c") ;;
      TOPPERM)
        seen_top=$((seen_top+1)); perms=$(b64d "$a")
        if (( is_scan )) && [[ "$perms" != "contents=read,id-token=write" ]]; then
          report "$f:$ln PERMISSIONS top-level permissions must be exactly contents: read, id-token: write (got: $perms)"
        fi ;;
      ON)
        seen_top=$((seen_top+1)); trig=$(b64d "$a")
        [[ "$trig" == push,workflow_dispatch ]] && on_push=1
        if (( is_scan )) && [[ "$trig" != workflow_dispatch && "$trig" != push,workflow_dispatch ]]; then
          report "$f:$ln TRIGGER on: must be workflow_dispatch, optionally with the registration push (got: $trig)"
        fi ;;
      ONPUSH)
        seen_push=1
        (( is_scan )) || continue
        pkeys=$(b64d "$a"); pbr=$(b64d "$b"); ppaths=$(b64d "$c")
        if [[ "$pkeys" != branches,paths ]]; then
          report "$f:$ln TRIGGER push trigger must set exactly branches and paths (got: ${pkeys:-none})"
        fi
        if [[ "$pbr" != "$PUSH_BRANCHES" ]]; then
          report "$f:$ln TRIGGER push branches must be exactly [main, master] (got: $pbr)"
        fi
        if [[ "$ppaths" != "$PUSH_PATHS" ]]; then
          report "$f:$ln TRIGGER push paths must be exactly [$PUSH_PATHS] (got: $ppaths)"
        fi ;;
      JOBIF) JOB_IF[$job]=$(b64d "$a"); JOB_IF_LN[$job]=$ln ;;
    esac
  done <<<"$recs"
  (( seen_top == 2 )) || report "$f:0 PARSE incomplete extraction (internal error)"
  if (( is_scan && on_push && ! seen_push )); then
    report "$f:0 PARSE incomplete extraction of the push trigger (internal error)"
  fi

  plan_img=""; scan_img=""; plan_ln=0; scan_ln=0
  for job in $jobs_seen; do
    unset kinds; declare -A kinds=()
    order=""
    for i in ${JOBSTEPS[$job]:-}; do
      id="$job|$i"; ln=${S_LINE[$id]}; uses=${S_USES[$id]}; run=${S_RUN[$id]}; keys=" ${S_KEYS[$id]//,/ } "
      lower=${uses,,}

      # ---- template-wide rules ----
      if [[ -n "$uses" ]]; then
        if [[ "$uses" =~ ^docker:// ]]; then
          [[ "$uses" =~ ^docker://[^@[:space:]]+@sha256:[0-9a-f]{64}$ ]] \
            || report "$f:$ln PIN docker:// action not pinned by @sha256 digest: $uses"
          while IFS= read -r k; do
            [[ -n "$k" && "${W[$id|$k]}" == *'${{'* ]] && report "$f:$ln INJECTION \${{ }} in with: $k of a docker:// step"
          done < <(wkeys "$id")
        elif ! [[ "$uses" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[^@[:space:]]+)?@[0-9a-f]{40}$ ]]; then
          report "$f:$ln PIN action not pinned to a 40-char commit SHA: $uses"
        fi
        if [[ "$lower" == actions/checkout@* ]]; then
          for k in repository token ssh-key; do
            [[ -n "${W[$id|$k]:-}" ]] && report "$f:$ln CHECKOUT checkout must not set $k: (only this scanner repo)"
          done
        fi
      fi
      [[ "${W[$id|script]:-}" == *'${{'* ]] \
        && report "$f:$ln INJECTION \${{ }} expression inside with: script: (pass values via env: instead)"
      n=""; cls=""
      if [[ "$keys" == *" run "* ]]; then
        [[ "$run" == *'${{'* ]] && report "$f:$ln INJECTION \${{ }} expression inside run: (pass values via env: instead)"
        n=$(norm "$run")
        if (( is_scan )) && [[ "${S_TAG[$id]}" == '!!str' ]]; then
          if [[ "$n" == "$VALIDATE" ]]; then cls=validate
          elif [[ "$n" =~ $PLAN_RE ]]; then cls=plan; plan_img=${BASH_REMATCH[2]}; plan_ln=$ln
          elif [[ "$n" =~ $SCAN_RE ]]; then cls=scan; scan_img=${BASH_REMATCH[2]}; scan_ln=$ln
          elif [[ "$run" == "$LOGIN" ]]; then cls=login
          elif [[ "$run" == "$LOGOUT" ]]; then cls=logout
          fi
        fi
        if [[ -z "$cls" && "$n" =~ $CLI_RE ]]; then
          report "$f:$ln IMAGE container CLI '${BASH_REMATCH[2]}' is only allowed in the two pqc-scan.yml templates"
        fi
      fi
      (( is_scan )) || continue

      # ---- pqc-scan.yml allowlist ----
      if [[ -z "$cls" && -n "$uses" && "$keys" != *" run "* ]]; then
        case "$lower" in
          actions/checkout@*)                cls=checkout ;;
          actions/create-github-app-token@*) cls=reader ;;
          actions/upload-artifact@*)         cls=upload ;;
        esac
      fi
      if [[ -z "$cls" ]]; then
        if [[ "$n" == *run-once* ]]; then
          report "$f:$ln SANDBOX run-once step must match the read-only/tmpfs template exactly"
        elif [[ "$n" =~ $REG_RE ]]; then
          report "$f:$ln REGISTRY registry ${BASH_REMATCH[2]} step must match its template exactly (see README)"
        else
          report "$f:$ln ALLOWLIST step is not one of the allowed pqc-scan.yml steps: ${n:-$uses}"
        fi
        continue
      fi
      case "$cls" in
        validate|plan|scan) allowed="name id run env" ;;
        login)              allowed="name run env" ;;
        logout)             allowed="name run if" ;;
        upload)             allowed="name id uses with if" ;;
        *)                  allowed="name id uses with" ;;
      esac
      for k in $keys; do
        in_list "$k" "$allowed" || report "$f:$ln ALLOWLIST step key '$k' is not allowed on the $cls step"
      done
      envs=$(kv E "$id")
      case "$cls" in
        validate|plan) [[ "$envs" == "$ENV_BATCH" ]] || report "$f:$ln ALLOWLIST $cls step env must be exactly $ENV_BATCH (got: ${envs:-none})" ;;
        scan)          [[ "$envs" == "$ENV_SCAN" ]]  || report "$f:$ln ALLOWLIST scan step env must be exactly $ENV_SCAN (got: ${envs:-none})" ;;
        login)         [[ "$envs" == "$ENV_LOGIN" ]] || report "$f:$ln ALLOWLIST registry login step env must be exactly $ENV_LOGIN (got: ${envs:-none})" ;;
        *)             [[ -z "$envs" ]] || report "$f:$ln ALLOWLIST $cls step may not set env:" ;;
      esac
      if [[ "$cls" == plan && "${S_ID[$id]}" != plan ]]; then report "$f:$ln ALLOWLIST plan step must have id: plan"; fi
      case "$cls" in
        checkout)
          while IFS= read -r k; do
            [[ -z "$k" ]] && continue
            if [[ "$k" != persist-credentials || "$(norm "${W[$id|$k]}")" != false ]]; then
              report "$f:$ln CHECKOUT checkout may only set persist-credentials: false (got $k)"
            fi
          done < <(wkeys "$id") ;;
        reader)
          while IFS= read -r k; do
            [[ -z "$k" ]] || in_list "$k" "app-id private-key owner repositories" \
              || report "$f:$ln ALLOWLIST reader token step may not set $k:"
          done < <(wkeys "$id") ;;
        upload)
          cond=$(norm "${S_IF[$id]}"); path=$(norm "${W[$id|path]:-}"); ret=$(norm "${W[$id|retention-days]:-}")
          [[ "$cond" == "always()" || "$cond" == '${{ always() }}' ]] \
            || report "$f:$ln AUDIT audit upload must have exactly if: always() (got: ${cond:-none})"
          [[ "${path%/}" == pqc-audit ]] || report "$f:$ln AUDIT audit upload path must be pqc-audit/ (got: ${path:-none})"
          if ! [[ "$ret" =~ ^[0-9]+$ ]] || (( ret < 30 )); then
            report "$f:$ln AUDIT audit upload retention-days must be at least 30 (got: ${ret:-none})"
          fi
          while IFS= read -r k; do
            [[ -z "$k" ]] || in_list "$k" "name path retention-days" || report "$f:$ln AUDIT audit upload may not set $k:"
          done < <(wkeys "$id") ;;
        logout)
          cond=$(norm "${S_IF[$id]}")
          [[ "$cond" == "always()" || "$cond" == '${{ always() }}' ]] \
            || report "$f:$ln REGISTRY registry logout must have exactly if: always() (got: ${cond:-none})" ;;
      esac
      kinds[$cls]=$(( ${kinds[$cls]:-0} + 1 ))
      order="$order $cls"
    done
    (( is_scan )) || continue

    # ---- job guard (OQ 95): exact values, not a prefix — `<guard> && x || true` would run on push ----
    want=$GUARD_EXPR; [[ "$job" == scan ]] && want=$GUARD_SCAN
    if [[ ! -v "JOB_IF[$job]" ]]; then
      report "$f:0 PARSE incomplete extraction of job '$job' if: (internal error)"
    else
      g=$(norm "${JOB_IF[$job]}")
      [[ "$g" =~ $GUARD_WRAP ]] && g=${BASH_REMATCH[1]}
      if [[ "$g" != "$want" ]]; then
        report "$f:${JOB_IF_LN[$job]} GUARD job '$job' must have exactly if: $want (got: ${g:-none})"
      fi
    fi

    # ---- job structure ----
    # Exactly one checkout, as the first step: a later checkout's `clean: true` (git clean -ffdx) could
    # delete pqc-audit/ before the audit upload (G4 review 3).
    if [[ "$job" == plan || "$job" == scan ]]; then
      if [[ "${kinds[checkout]:-0}" != 1 || "$order" != " checkout"* ]]; then
        report "$f:0 CHECKOUT job '$job' must have exactly one actions/checkout, as its first step"
      fi
    fi
    case "$job" in
      plan)
        [[ "${kinds[validate]:-0}" == 1 && "${kinds[plan]:-0}" == 1 ]] \
          || report "$f:0 ALLOWLIST plan job must have exactly one Validate input step and one plan step"
        [[ "$order" =~ validate.*\ plan ]] || report "$f:0 ALLOWLIST Validate input must run before the plan step" ;;
      scan)
        [[ "${kinds[scan]:-0}" == 1 ]] || report "$f:0 SANDBOX scan job must have exactly one run-once step matching the template"
        [[ "${kinds[upload]:-0}" == 1 ]] || report "$f:0 AUDIT scan job must have exactly one audit upload step"
        [[ "${kinds[reader]:-0}" == 1 ]] || report "$f:0 ALLOWLIST scan job must have exactly one reader token step"
        [[ "$order" =~ reader.*\ scan.*\ upload ]] \
          || report "$f:0 ALLOWLIST scan job order must be: reader token, run-once, audit upload" ;;
      *) report "$f:0 ALLOWLIST job '$job' is not allowed (only plan and scan)" ;;
    esac
    # Registry login/logout: optional (public image), but then one of each, login before the job's
    # docker run and logout as the last step, so the credential never outlives the job on the runner.
    if [[ "$job" == plan || "$job" == scan ]]; then
      nin=${kinds[login]:-0}; nout=${kinds[logout]:-0}
      re_before=" login( [a-z]+)* ${job}( |\$)"
      if (( nin > 1 || nout > 1 )); then
        report "$f:0 REGISTRY job '$job' may have at most one registry login and one registry logout step"
      elif (( nin != nout )); then
        report "$f:0 REGISTRY job '$job' must have registry login and logout as a pair (got $nin login, $nout logout)"
      elif (( nin == 1 )); then
        [[ "$order" =~ $re_before ]] || report "$f:0 REGISTRY job '$job': registry login must come before the docker run step"
        [[ "$order" == *" logout" ]] || report "$f:0 REGISTRY job '$job': registry logout must be the last step"
      fi
    fi
    for k in "${!kinds[@]}"; do
      case "$job:$k" in
        plan:validate|plan:plan|plan:checkout|scan:checkout|scan:reader|scan:scan|scan:upload) ;;
        plan:login|plan:logout|scan:login|scan:logout) ;;
        plan:*|scan:*) report "$f:0 ALLOWLIST $k step is not allowed in the $job job" ;;
      esac
    done
  done

  if (( is_scan )); then
    if ! in_list plan "$jobs_seen" || ! in_list scan "$jobs_seen"; then
      report "$f:0 ALLOWLIST pqc-scan.yml must have the jobs plan and scan"
    fi
    [[ -n "$plan_img" ]] && check_image "$f" "$plan_ln" "$plan_img" "agent image (plan)"
    [[ -n "$scan_img" ]] && check_image "$f" "$scan_ln" "$scan_img" "agent image (run-once)"
    if [[ -n "$plan_img" && -n "$scan_img" && "$plan_img" != "$scan_img" ]]; then
      report "$f:0 IMAGE plan and run-once must use the same agent image"
    fi
  fi
done

if ! printf '%s\n' "${files[@]}" | grep -q '/pqc-scan\.yml$'; then
  report "$dir/pqc-scan.yml:0 ALLOWLIST pqc-scan.yml not found"
fi

if [[ $fail -eq 0 ]]; then echo "template-selfcheck: OK (${#files[@]} workflow files)"; fi
exit $fail
