# S11b-agent-rc5 — pin pqc-agent 0.2.0-rc.5 and the config it needs — completion report

- Spec: P2-05 §4.4 (scanner template), safety properties in CLAUDE.md rule 4 (unchanged). Agent side: pqc-collector
  PR 57 (fixes) and PR 58 (release `v0.2.0-rc.5`, release run 47100631189), pqc-collector OQ 68.
- Branch `fix/agent-0.2.0-rc.5` from `master` 4fb7b4f (in a separate worktree: the main checkout had uncommitted
  work on `fix/S11b-c1-review`).
- Test IDs: `scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'` ⇒ `IDs: 1, missing: 0`
- CI run: not yet (branch not pushed). Local: `template-selfcheck: OK (2 workflow files)`; `scripts/tests/run.sh` `passed: 116, failed: 0`; actionlint clean;
  shellcheck clean.

## Why
Agent 0.2.0-rc.4 could not run this template (OQ-16): `maxParallel` was an unknown setting (plan and run-once exit
1); the audit record went to `/pqc-audit` on the read-only root; no git host was allowed, so every job would fail
`CLONE_HOST_NOT_ALLOWED`; and the image (uid 10001) could not write to a `pqc-audit/` folder created by Docker or
the runner with mode 0755.

## What changed
| File | Change |
|---|---|
| `.github/workflows/pqc-scan.yml` | Both jobs pin `pqc-agent@sha256:2712c71f39614f361611aa12f85000c84c6ebb9617ecf26f3305e1290daae178` (0.2.0-rc.5). The run-once script starts with `mkdir -m 0777 pqc-audit &&`. |
| `scripts/template-selfcheck.sh` | `SCAN_RE` (allowlist of the run-once script) includes the leading `mkdir -m 0777 pqc-audit &&`; header comments. |
| `scripts/tests/run.sh` | GH-13 cases `sb-no-audit-mkdir`, `sb-mkdir-other-dir`, `sb-mkdir-extra-cmd`, `sb-mkdir-or` (all SANDBOX). |
| `pqc-scanner.yml` | `scm: { allowedHosts: ["github.com"] }`, `audit: { dir: /audit }`. |
| `README.md` | the two new keys, version 0.2.0-rc.5, the `mkdir` prefix of the run-once script. |
| `docs/OPEN_QUESTIONS.md` | OQ-16. |

The §4.4 safety properties are unchanged: permissions, SHA/digest pins, inputs only via `env:`, only this repo
checked out. The new command takes no input and only creates the folder the workflow already mounts and uploads.

## Deviations from spec
- P2-05 §4.4 lists only platformUrl, allowRepos, platformKeys, maxParallel for `pqc-scanner.yml`; the agent also
  needs `scm.allowedHosts` and `audit.dir` (OQ-16; spec fix belongs in pqc-platform).

## Known limitations / deferred
- The digest was taken from the cosign `signed ghcr.io/ranjithkumar-noone/pqc-agent@sha256:2712c71f…` line of the
  release run; it was not re-checked with `docker buildx imagetools inspect` (local Docker not logged in to GHCR).
- Not run end to end in GitHub Actions yet (S11c, first real dispatch).
- `mkdir` (not `mkdir -p`) fails if `pqc-audit/` already exists; it never does on a fresh checkout.

## How to demo it
```sh
scripts/template-selfcheck.sh .github/workflows
ONLY='^sb-' scripts/tests/run.sh
```
