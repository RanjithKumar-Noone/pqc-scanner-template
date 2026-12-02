#!/usr/bin/env bash
# GH-13 — template self-check (P2-05 §4.4 / §5). actionlint runs separately (template-selfcheck.yml).
# Usage: scripts/template-selfcheck.sh <workflow-dir>
#
# The workflows are parsed as YAML by yq (mikefarah/yq, MIT, image pinned by digest below), so flow
# mappings, quoted keys, multi-line scalars, comments and anchors are seen exactly as GitHub sees them.
# Each failure prints "file:line RULE message"; exit 1 if any rule fails.
#
# All workflow files:
#   PIN         every `uses:` (step and job level) pinned to a 40-char commit SHA; docker:// only by digest
#   IMAGE       every container image pinned by @sha256:<64 hex>: `docker [container] run|create` in run:
#               scripts (image = first non-option argument), job `container:` and `services:`
#   INJECTION   no ${{ ... }} inside any run: script or `with: script:` (inputs reach shell via env: only)
#   CHECKOUT    actions/checkout never gets repository:, token: or ssh-key: (only this repo is checked out)
#   SANDBOX     no --privileged, --cap-add, host namespaces or docker.sock mounts in docker run
# pqc-scan.yml only (P2-05 §4.4 safety properties):
#   PERMISSIONS top-level permissions exactly contents: read + id-token: write; no job-level permissions
#   TRIGGER     on: exactly workflow_dispatch
#   SANDBOX     at least one `run-once` docker run, each with --read-only and --tmpfs
#   AUDIT       an actions/upload-artifact step with if: always(), path pqc-audit/ and retention-days
#
# Set PQC_YQ to a local mikefarah/yq v4 command to skip Docker (e.g. PQC_YQ=yq).
# shellcheck disable=SC2016  # yq variables and literal ${{ patterns, not shell expansions
set -euo pipefail

YQ_IMAGE=mikefarah/yq@sha256:7834187596ad56fd5a81436114e0b0b9dd54c91bb43946d1f7145b2be5f9c3d2 # 4.54.3

dir="${1:?usage: $0 <workflow-dir>}"
[[ -d "$dir" ]] || { echo "not a directory: $dir"; exit 2; }
shopt -s nullglob
files=("$dir"/*.yml "$dir"/*.yaml)
[[ ${#files[@]} -gt 0 ]] || { echo "$dir: no workflow files"; exit 1; }
set -f  # no globbing when splitting scripts into tokens

fail=0
report() { echo "$1"; fail=1; }
b64d() { local s="${1#x}"; [[ -n "$s" ]] && printf '%s' "$s" | base64 -d || true; }

yq_run() {
  if [[ -n "${PQC_YQ:-}" ]]; then $PQC_YQ "$@"
  else MSYS_NO_PATHCONV=1 docker run --rm -i "$YQ_IMAGE" "$@"; fi
}

# One TSV record per fact; every value field is "x" + base64 so empty fields never collapse.
EXTRACT='explode(.) | (
( (.jobs // {}) | to_entries | .[] | .key as $j | .value as $v | (
  ( $v | select(has("uses")) | ["USES", (.uses|line), $j, "x" + (.uses|to_string|@base64), "x","x","x","x","x","x","x"] ),
  ( $v | select(has("permissions")) | ["JOBPERM", (.permissions|line), $j, "x"] ),
  ( $v | select(has("container")) | .container as $c |
      ["CONTAINER", ($c|line), $j, "x" + (((($c|select(tag=="!!map")|.image) // $c)|to_string)|@base64)] ),
  ( $v | select(has("services")) | .services[] as $s |
      ["CONTAINER", ($s|line), $j, "x" + (((($s|select(tag=="!!map")|.image) // $s)|to_string)|@base64)] ),
  ( ($v.steps // [])[] | select(has("uses")) |
      ["USES", (.uses|line), $j, "x" + (.uses|to_string|@base64),
       "x" + ((.["if"] // "")|to_string|@base64),
       "x" + ((.with.repository // "")|to_string|@base64),
       "x" + ((.with.token // "")|to_string|@base64),
       "x" + ((.with["ssh-key"] // "")|to_string|@base64),
       "x" + ((.with.path // "")|to_string|@base64),
       "x" + ((.with["retention-days"] // "")|to_string|@base64),
       "x" + ((.with.script // "")|to_string|@base64)] ),
  ( ($v.steps // [])[] | select(has("run")) | ["RUN", (.run|line), $j, "x" + (.run|to_string|@base64)] ))
),
["TOPPERM", (.permissions|line), "-", "x" + (((.permissions|select(tag=="!!map")|to_entries|sort_by(.key)|map(.key + "=" + (.value|to_string))|join(",")) // ("SCALAR=" + (.permissions|to_string)))|@base64)],
["ON", (.on|line), "-", "x" + (((.on|select(tag=="!!map")|keys|join(",")) // ("SCALAR=" + (.on|to_string)))|@base64)])'

DOCKER_RE='(^|[[:space:](])docker[[:space:]]+(container[[:space:]]+)?(run|create)([[:space:]]+|$)'
IMAGE_RE='^[a-z0-9][a-z0-9._-]*(:[0-9]+)?(/[a-z0-9._-]+)*(:[A-Za-z0-9_][A-Za-z0-9_.-]*)?@sha256:[0-9a-f]{64}$'
# docker run/create options: flags without a value, and options that take one.
FLAGS=" --rm --read-only -i -t -it -ti -d --detach --init --interactive --tty -q --quiet -P --publish-all --no-healthcheck --privileged "
ARGOPTS=" -v --volume -e --env --env-file -w --workdir --name --platform --tmpfs --mount --network --net --entrypoint -u --user -l --label --label-file --cpus -m --memory --memory-swap --shm-size --pids-limit --add-host --cap-add --cap-drop --security-opt --ulimit --pull --restart -h --hostname --device --gpus --log-driver --log-opt -p --publish --expose --stop-timeout --stop-signal --pid --ipc --uts --userns --cgroupns --group-add --dns --health-cmd --cidfile "

check_image() { # <file> <line> <image> <what>
  local img="$3"; img="${img#[\"\']}"; img="${img%[\"\']}"
  if [[ "$img" =~ $IMAGE_RE ]]; then
    [[ "$img" =~ @sha256:0{64}$ ]] \
      && echo "$1:$2 WARNING placeholder all-zero image digest — replace with the published digest before use"
    return 0
  fi
  report "$1:$2 IMAGE $4 not pinned by @sha256 digest: ${3:-<none>}"
}

runonce=0
check_docker() { # <file> <line> <script> <is_scan>
  local f="$1" ln="$2" norm cmd rest t name val img i n ro tmpfs args
  norm=$(printf '%s\n' "$3" | sed -e ':a' -e '/\\$/{N;s/\\\n/ /;ba}' | sed -E 's/(\|\||&&|;|\||\$\(|`)/\n/g')
  while IFS= read -r cmd; do
    [[ "$cmd" =~ $DOCKER_RE ]] || continue
    rest="${cmd#*"${BASH_REMATCH[0]}"}"
    read -ra t <<<"$rest"
    n=${#t[@]}; i=0; img=""; ro=0; tmpfs=0
    while (( i < n )); do
      name="${t[i]%%=*}"
      if [[ "${t[i]}" != -* ]]; then img="${t[i]}"; break; fi
      if [[ "$FLAGS" == *" $name "* ]]; then
        [[ "$name" == --privileged ]] && report "$f:$ln SANDBOX docker run --privileged is not allowed"
        [[ "$name" == --read-only && "${t[i]}" != *=false ]] && ro=1
      elif [[ "$ARGOPTS" == *" $name "* ]]; then
        if [[ "${t[i]}" == *=* ]]; then val="${t[i]#*=}"; else i=$((i+1)); val="${t[i]:-}"; fi
        case "$name" in
          --network|--net|--pid|--ipc|--uts|--userns|--cgroupns)
            [[ "$val" == host ]] && report "$f:$ln SANDBOX docker run $name host is not allowed" ;;
          --cap-add) report "$f:$ln SANDBOX docker run --cap-add is not allowed" ;;
          -v|--volume|--mount)
            [[ "$val" == *docker.sock* ]] && report "$f:$ln SANDBOX mounting the Docker socket is not allowed" ;;
          --tmpfs) tmpfs=1 ;;
        esac
      else
        report "$f:$ln IMAGE unknown docker option '${t[i]}' — cannot locate the image"; img="?"; break
      fi
      i=$((i+1))
    done
    [[ "$img" == "?" ]] && continue
    check_image "$f" "$ln" "$img" "docker image"
    args=" ${t[*]:i+1} "
    if [[ "$4" == 1 && "$args" == *" run-once "* ]]; then
      runonce=$((runonce+1))
      (( ro )) || report "$f:$ln SANDBOX run-once container must use --read-only"
      (( tmpfs )) || report "$f:$ln SANDBOX run-once container must use --tmpfs for its work dir"
    fi
  done <<<"$norm"
}

for f in "${files[@]}"; do
  is_scan=0; [[ "$(basename "$f")" == pqc-scan.yml ]] && is_scan=1
  runonce=0; audit=0; seen_top=0
  if ! recs=$(yq_run -o=tsv "$EXTRACT" < "$f" 2>&1); then
    report "$f:0 PARSE yq could not parse the workflow: $recs"; continue
  fi
  while IFS=$'\t' read -r kind ln job a b c d e g h k; do
    case "$kind" in
      USES)
        ref=$(b64d "$a")
        if [[ "$ref" =~ ^docker:// ]]; then
          [[ "$ref" =~ ^docker://[^@[:space:]]+@sha256:[0-9a-f]{64}$ ]] \
            || report "$f:$ln PIN docker:// action not pinned by @sha256 digest: $ref"
        elif ! [[ "$ref" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[^@[:space:]]+)?@[0-9a-f]{40}$ ]]; then
          report "$f:$ln PIN action not pinned to a 40-char commit SHA: $ref"
        fi
        if [[ "$ref" == actions/checkout@* ]]; then
          [[ -n "$(b64d "$c")" ]] && report "$f:$ln CHECKOUT checkout must not set repository: (only this scanner repo)"
          [[ -n "$(b64d "$d")" ]] && report "$f:$ln CHECKOUT checkout must not set token:"
          [[ -n "$(b64d "$e")" ]] && report "$f:$ln CHECKOUT checkout must not set ssh-key:"
        fi
        if [[ "$ref" == actions/upload-artifact@* ]]; then
          cond=$(b64d "$b"); path=$(b64d "$g"); ret=$(b64d "$h")
          [[ "$cond" == *"always()"* && "${path%/}" == pqc-audit && -n "$ret" ]] && audit=1
        fi
        [[ "$(b64d "$k")" == *'${{'* ]] \
          && report "$f:$ln INJECTION \${{ }} expression inside with: script: (pass values via env: instead)"
        ;;
      RUN)
        script=$(b64d "$a")
        [[ "$script" == *'${{'* ]] \
          && report "$f:$ln INJECTION \${{ }} expression inside run: (pass values via env: instead)"
        check_docker "$f" "$ln" "$script" "$is_scan"
        ;;
      CONTAINER) check_image "$f" "$ln" "$(b64d "$a")" "job container/service image" ;;
      JOBPERM)   (( is_scan )) && report "$f:$ln PERMISSIONS job-level permissions are not allowed (job $job)" ;;
      TOPPERM) seen_top=$((seen_top+1))
        perms=$(b64d "$a")
        (( is_scan )) && [[ "$perms" != "contents=read,id-token=write" ]] \
          && report "$f:$ln PERMISSIONS top-level permissions must be exactly contents: read, id-token: write (got: $perms)"
        ;;
      ON) seen_top=$((seen_top+1))
        trig=$(b64d "$a")
        (( is_scan )) && [[ "$trig" != workflow_dispatch ]] \
          && report "$f:$ln TRIGGER on: must be exactly workflow_dispatch (got: $trig)"
        ;;
    esac
  done <<<"$recs"
  (( seen_top == 2 )) || report "$f:0 PARSE incomplete extraction (internal error)"
  if (( is_scan )); then
    (( runonce > 0 )) || report "$f:0 SANDBOX no 'docker run … run-once' found"
    (( audit )) || report "$f:0 AUDIT no actions/upload-artifact step with if: always(), path: pqc-audit/ and retention-days"
  fi
done

if ! printf '%s\n' "${files[@]}" | grep -q '/pqc-scan\.yml$'; then
  report "$dir/pqc-scan.yml:0 PERMISSIONS pqc-scan.yml not found"
fi

if [[ $fail -eq 0 ]]; then echo "template-selfcheck: OK (${#files[@]} workflow files)"; fi
exit $fail
