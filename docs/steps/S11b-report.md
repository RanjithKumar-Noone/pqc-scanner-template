# S11b — pqc-scanner-template (WP-05 §4.4) — completion report
- Spec: docs/specs/P2-05-GITHUB-AND-MODE-B.md (§4.4, §5 GH-13); P2-00 (T2, T3, D5)
- Test IDs: `scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'` → `IDs: 1, missing: 0`
- PR: https://github.com/RanjithKumar-Noone/pqc-scanner-template/pull/1
- CI run (template-selfcheck, after the G4 fixes): https://github.com/RanjithKumar-Noone/pqc-scanner-template/actions/runs/46962327877
  (push, 0379b17) — success; all four GH-13 steps green, `passed: 56, failed: 0`, job took 38 s.
  Earlier runs on the first version: 46955329672 (pull_request), 46954837198 (push), 46954944781 (dispatch) — all success.
- Build (local, 03 Dec 2026, Git Bash + Docker on Windows), all exit 0:
  | Check | Result |
  |---|---|
  | actionlint 1.7.12 (`rhysd/actionlint@sha256:b1934ee5…`) over `.github/workflows/` | 0 findings |
  | shellcheck (from the same image) over `scripts/*.sh`, `scripts/tests/run.sh` | 0 findings (SC2016 disabled file-wide with reason: literal `${{ }}`) |
  | `scripts/template-selfcheck.sh .github/workflows` | OK (2 workflow files); 2 expected WARNINGs for the placeholder agent digest (OQ-1) |
  | `scripts/tests/run.sh` | passed: 56, failed: 0 — 1 good, 51 single-mutation failures (PIN 8, IMAGE 12, INJECTION 8, PERMISSIONS 9, TRIGGER 2, CHECKOUT 2, SANDBOX 7, AUDIT 3), 4 must-pass variants |
  | `scripts/check-test-ids.sh … --only '^GH-13$'` | IDs: 1, missing: 0 |
  The self-check workflow itself was not run locally as a whole (no `act`); its four steps are exactly the commands above.
- G4 independent review (runbook §1.6, separate read-only session): `pqc-scan.yml` matched §4.4, but the first,
  line-based self-check let valid YAML bypass all four GH-13 rules (recorded as OQ-9) and did not guard the other
  frozen §4.4 properties (OQ-10); it also had false positives (OQ-11). Fixed on this branch:
  - The self-check now parses the workflows with yq; every bypass from the review is a test case that fails as expected
    (the old checker passed 33 of them).
  - New rules: TRIGGER (only `workflow_dispatch`), CHECKOUT (no `repository:`/`token:`/`ssh-key:`), SANDBOX (`run-once`
    container `--read-only` + `--tmpfs`; no `--privileged`, `--cap-add`, host namespaces, docker.sock), AUDIT
    (upload-artifact with `if: always()`, `path: pqc-audit/`, `retention-days`).
  - Unknown `docker run` options fail closed (the image cannot be located safely).
- Deviations from spec (each with ADR link): no ADR needed; the following are recorded in docs/OPEN_QUESTIONS.md:
  - GH-13 injection rule is stricter than the spec: it rejects **any** `${{ }}` inside `run:`, not only `${{ inputs.`.
  - `persist-credentials: false` was added to `actions/checkout` (OQ-8).
  - The negative tests mutate the real `pqc-scan.yml` instead of using committed fixture directories (plan said
    fixtures), so the tests cannot drift from the workflow.
  - Pins: actions/checkout v7.0.1, create-github-app-token v3.4.0, upload-artifact v7.0.2 (latest at build time; the spec shows
    no versions); rhysd/actionlint image 1.7.12 by digest.
  - The self-check enforces more than GH-13 lists (TRIGGER, CHECKOUT, SANDBOX, AUDIT), to guard the §4.4 properties
    frozen in CLAUDE.md rule 4. `strategy.fail-fast` is not enforced (not a safety property).
  - New tool **yq** (mikefarah/yq 4.54.3, MIT, Green, run as a digest-pinned image, used in CI only; Scorecard 7.4,
    SECURITY.md present, release 09 Nov 2026). THIRD_PARTY_POLICY §6 checklist is in the PR description; add it to the
    §4.1 register at the next policy update (spec change across repos — not done in this step).
- New open questions (docs/OPEN_QUESTIONS.md): OQ-1 placeholder agent image digest (**blocks S11c**), OQ-2 GHCR org name,
  OQ-3 `matrix.job` shape, OQ-4 maxParallel duplication, OQ-5 Dependabot cannot bump the image digest, OQ-6 manifest-flow
  helper, OQ-7 licence, OQ-8 persist-credentials; from the G4 review OQ-9…OQ-11 (now resolved).
- Known limitations / deferred:
  - `pqc-scan.yml` is not runnable until OQ-1 is resolved; the self-check warns about the all-zero digest.
  - `docker run` detection works on shell text: an image hidden behind indirection (a variable, `eval`, a script file)
    is rejected or not seen; the template uses none of these, and the IMAGE rule rejects any non-literal image.
  - Running the tests locally on Windows takes ~4 min (one yq container per case); on CI the job takes 38 s.
  - A real dispatch, the selftest and GH-14/GH-15 are S11c. GH-01…12 and GH-14…16 belong to pqc-platform.
  - No `supply-chain.yml` (this repo has no packages); making the repo public is a manual step.
- How to demo it (Git Bash):
  ```bash
  bash scripts/template-selfcheck.sh .github/workflows        # OK (+ placeholder-digest warning)
  bash scripts/tests/run.sh                                    # passed: 56, failed: 0
  docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667 -color
  bash scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'
  # Break a rule, e.g. change contents: read → write in pqc-scan.yml, rerun the self-check → PERMISSIONS failure
  ```
