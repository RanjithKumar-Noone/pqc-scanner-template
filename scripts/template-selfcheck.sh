#!/usr/bin/env bash
# GH-13 — template self-check (P2-05 §4.4 / §5). actionlint runs separately (template-selfcheck.yml).
# Usage: scripts/template-selfcheck.sh <workflow-dir>
# Rules (each failure prints "file:line RULE message"; exit 1 if any):
#   PIN         every `uses:` pinned to a 40-char commit SHA (docker:// only with @sha256 digest)
#   IMAGE       every `docker run` names exactly one image, pinned by @sha256:<64 hex>
#   INJECTION   no ${{ ... }} expression inside any run: script (inputs reach shell via env: only)
#   PERMISSIONS pqc-scan.yml: top-level permissions exactly contents: read + id-token: write,
#               no job-level permissions
# Line-based on purpose (no extra tool); it parses block-style YAML as written in this template.
set -euo pipefail

dir="${1:?usage: $0 <workflow-dir>}"
[[ -d "$dir" ]] || { echo "not a directory: $dir"; exit 2; }

shopt -s nullglob
files=("$dir"/*.yml "$dir"/*.yaml)
[[ ${#files[@]} -gt 0 ]] || { echo "$dir: no workflow files"; exit 1; }
set -f  # no globbing when splitting run: scripts into tokens

fail=0
report() { echo "$1"; fail=1; }

# Emit every run: script as one record: "<line>\t<script joined with spaces>".
run_blocks() {
  awk '
    function flush() { if (inblk) { printf "%d\t%s\n", start, buf }; inblk = 0; buf = "" }
    {
      line = $0; sub(/\r$/, "", line)
      if (inblk) {
        match(line, /^ */); ind = RLENGTH
        if (line ~ /^[ \t]*$/ || ind > key) { buf = buf " " line; next }
        flush()
      }
      if (match(line, /^ *(- +)?run: */)) {
        pre = substr(line, 1, RLENGTH); rest = substr(line, RLENGTH + 1)
        match(pre, /^ *(- +)?/); key = RLENGTH; start = NR
        if (rest ~ /^[|>][-+0-9]*[ \t]*(#.*)?$/) { inblk = 1; buf = "" }
        else { printf "%d\t%s\n", NR, rest }
      }
    }
    END { flush() }
  ' "$1"
}

for f in "${files[@]}"; do
  # --- PIN ---------------------------------------------------------------
  while IFS=: read -r ln rest; do
    ref=$(sed -E 's/^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*//; s/[[:space:]]+#.*$//; s/^["'\'']//; s/["'\'']$//; s/[[:space:]]+$//' <<<"$rest")
    if [[ "$ref" =~ ^docker:// ]]; then
      [[ "$ref" =~ ^docker://[^@[:space:]]+@sha256:[0-9a-f]{64}$ ]] \
        || report "$f:$ln PIN docker:// action not pinned by @sha256 digest: $ref"
    elif ! [[ "$ref" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[^@[:space:]]+)?@[0-9a-f]{40}$ ]]; then
      report "$f:$ln PIN action not pinned to a 40-char commit SHA: $ref"
    fi
  done < <(grep -nE '^[[:space:]]*(-[[:space:]]+)?uses:' "$f" || true)

  # --- IMAGE + INJECTION ------------------------------------------------------
  while IFS=$'\t' read -r ln script; do
    if [[ "$script" == *'${{'* ]]; then
      report "$f:$ln INJECTION \${{ }} expression inside run: (pass values via env: instead)"
    fi
    [[ "$script" == *"docker run"* ]] || continue
    # One segment per `docker run` invocation.
    rest="$script"
    while [[ "$rest" == *"docker run"* ]]; do
      rest="${rest#*docker run}"
      seg="${rest%%docker run*}"
      good=0; bad=0
      for tok in $seg; do
        case "$tok" in -*|\"*|\'*|\$*|/*|\>*|\<*|\|*|\&*|\;*) continue ;; esac
        if [[ "$tok" == *@sha256:* || "$tok" == */* ]]; then
          if [[ "$tok" =~ ^[a-z0-9.-]+(:[0-9]+)?(/[a-z0-9._-]+)+@sha256:[0-9a-f]{64}$ ]]; then
            good=$((good+1))
            [[ "$tok" =~ @sha256:0{64}$ ]] \
              && echo "$f:$ln WARNING placeholder all-zero image digest — replace with the published digest before use"
          else
            bad=$((bad+1)); report "$f:$ln IMAGE image not pinned by @sha256 digest: $tok"
          fi
        fi
      done
      if [[ $bad -eq 0 && $good -ne 1 ]]; then
        report "$f:$ln IMAGE docker run must name exactly one image pinned by @sha256 digest (found $good)"
      fi
    done
  done < <(run_blocks "$f")
done

# --- PERMISSIONS (pqc-scan.yml only) ---------------------------------------------
scan="$dir/pqc-scan.yml"
if [[ ! -f "$scan" ]]; then
  report "$scan:0 PERMISSIONS pqc-scan.yml not found"
else
  while IFS=: read -r ln _; do
    report "$scan:$ln PERMISSIONS job/step-level permissions are not allowed"
  done < <(grep -nE '^[[:space:]]+permissions:' "$scan" || true)

  perms=$(awk '
    { line = $0; sub(/\r$/, "", line); sub(/[ \t]+#.*$/, "", line) }
    inblk && line ~ /^[^ \t]/ { inblk = 0 }
    inblk && line ~ /^[ \t]+[A-Za-z-]+:/ {
      gsub(/[ \t]/, "", line); split(line, kv, ":"); print kv[1] "=" kv[2]; next
    }
    line ~ /^permissions:/ {
      found = 1; v = line; sub(/^permissions:[ \t]*/, "", v)
      if (v == "") { inblk = 1; next }
      if (v ~ /^\{.*\}$/) {
        gsub(/[{} \t]/, "", v); n = split(v, pairs, ",")
        for (i = 1; i <= n; i++) { split(pairs[i], kv, ":"); print kv[1] "=" kv[2] }
      } else { print "SCALAR=" v }
    }
    END { if (!found) print "MISSING" }
  ' "$scan" | sort | paste -sd, -)
  ln=$(grep -nE '^permissions:' "$scan" | head -1 | cut -d: -f1 || true)
  if [[ "$perms" != "contents=read,id-token=write" ]]; then
    report "$scan:${ln:-0} PERMISSIONS top-level permissions must be exactly contents: read, id-token: write (got: $perms)"
  fi
fi

if [[ $fail -eq 0 ]]; then echo "template-selfcheck: OK (${#files[@]} workflow files)"; fi
exit $fail
