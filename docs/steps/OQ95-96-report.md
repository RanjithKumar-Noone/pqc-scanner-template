# OQ95-96 — registration push trigger (OQ 95); agent config validation (OQ 96, blocked) — completion report
- Spec: docs/specs/P2-05-GITHUB-AND-MODE-B.md §4.4 (trigger rule changed by founders' decision 2026-12-08,
  wording in docs/spec-changes/P2-05-4.4-oq95.md), §5 GH-13
- Test IDs: `scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'` → `IDs: 1, missing: 0`
- CI run: PR #7 (https://github.com/RanjithKumar-Noone/pqc-scanner-template/pull/7), green: template-selfcheck,
  including the full `scripts/tests/run.sh`. Local: `scripts/template-selfcheck.sh .github/workflows` = OK;
  `scripts/tests/run.sh` = full local run still in progress when the PR was opened (15 cases ok, 0 failed so far; about 70 s per case on Windows), and CI runs the full suite; actionlint 0 findings; shellcheck clean
- Deviations from spec (each with ADR link): the §4.4 trigger rule changes. The founders decided it on 2026-12-08
  (Ranjith), and the exact wording for the platform spec is in docs/spec-changes/P2-05-4.4-oq95.md. No ADR: the
  decision is recorded in OPEN_QUESTIONS OQ-18. The local copy docs/specs/P2-05… is not edited; the platform PR
  applies the text.
- New open questions (docs/OPEN_QUESTIONS.md): OQ-19 (platform OQ 96), open and blocked; see below.
- Known limitations / deferred: see below.
- How to demo it (exact commands): see below.

## What changed (OQ 95)
- `.github/workflows/pqc-scan.yml`: a second trigger, `push`, with `branches: [main, master]` and
  `paths: [.github/workflows/pqc-scan.yml]`. `plan` has `if: github.event_name == 'workflow_dispatch'`; `scan` has
  `if: github.event_name == 'workflow_dispatch' && needs.plan.outputs.jobs != '[]'`. A push run therefore starts no
  job: no runner, no secrets, no image pull.
- `scripts/template-selfcheck.sh` (GH-13):
  - TRIGGER: `on:` keys must be `workflow_dispatch`, or `workflow_dispatch` + `push`. A push must have exactly the
    keys `branches` and `paths`, branches exactly {main, master} (in any order and YAML style), and paths exactly
    `.github/workflows/pqc-scan.yml`.
  - GUARD (new): every job's `if:` must be exactly the dispatch guard (normalised whitespace; an optional `${{ }}`
    wrapper is allowed). It is an exact value, not a prefix, because `<guard> && x || true` would run on push.
  - Fail-closed: if yq drops the push or a job's `if:` record, the check reports PARSE.
  - Every existing rule is unchanged.
- `scripts/tests/run.sh`: `push-trigger` rewritten (a bare `push:`). New must-fail cases, each asserting its message:
  - TRIGGER: `trig-push-no-paths`, `-no-branches`, `-extra-path`, `-glob-path`, `-extra-branch`, `-glob-branch`,
    `-tags`, `-paths-ignore`, `trig-pull-request`, `trig-schedule`, `trig-dispatch-gone`
  - GUARD: `guard-plan-missing`, `guard-scan-missing`, `guard-plan-or-true`, `guard-scan-or-true`,
    `guard-plan-push`, `guard-plan-always`

  New passing cases: `ok-no-push`, `ok-branches-reordered`, `ok-branches-block`, `ok-path-quoted`, `ok-guard-wrapped`.
- README: one line in set-up step 1 (the first commit only registers the workflow; nothing runs on it). The
  safety table has the trigger row and a guard row. A job's `if:` is no longer an allowed edit. The registration
  push may be deleted once the workflow is registered.

## OQ 96: blocked (not implemented)
Agent 0.2.0-rc.6 (the pinned digest) has no offline config-validation command. Its subcommands are `plan`,
`run-once`, `upload`, `preview`, `verify-spec` and `version`. `plan` and `run-once` need the platform;
`verify-spec` loads the config only as a side effect and needs a signed job-spec file. In addition, the shipped
`pqc-scanner.yml` placeholder key `x: "REPLACE_WITH_PLATFORM_PUBLIC_KEY"` is not an Ed25519 public key, so
`ConfigLoader.pinnedKeys` rejects the shipped file in every command. Per the instruction ("STOP and tell me") the
template-selfcheck.yml job was not built. OQ-19 records the decided design for when an agent release has a
`validate-config` command and the placeholder question is decided.

## OPEN_QUESTIONS review (2026-12-08)
- Closed, default accepted: OQ-3 (job-ID strings, BatchPlan.java @ v0.2.0-rc.6), OQ-5 (manual digest bump,
  README "Updating pins"), OQ-8 (`persist-credentials: false`, enforced by CHECKOUT), OQ-16 spec fix (pqc-platform PR #13).
- Closed by decision: OQ-18 (platform OQ 95).
- Still open: OQ-4 and OQ-6 (future work), OQ-7 (licence: no LICENSE file yet), OQ-15 (per-customer pull
  credentials), OQ-19 (platform OQ 96, blocked).
- OQ-1, 2, 9–14 and 17 were already resolved; unchanged.

## How to demo it
```bash
bash scripts/template-selfcheck.sh .github/workflows
bash scripts/tests/run.sh                        # slow on Windows: about 35 s per case (yq via Docker)
ONLY='^(push-trigger|trig-|guard-|ok-no-push|ok-branches|ok-path|ok-guard)' bash scripts/tests/run.sh
bash scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'
```
After you push to a repo created from the template, the Actions tab shows a `pqc-scan` run whose jobs
`plan` and `scan` are **skipped**. A `workflow_dispatch` from the platform then runs normally.
