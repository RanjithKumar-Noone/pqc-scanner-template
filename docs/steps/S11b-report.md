# S11b — pqc-scanner-template (WP-05 §4.4) — completion report
- Spec: docs/specs/P2-05-GITHUB-AND-MODE-B.md (§4.4, §5 GH-13); P2-00 (T2, T3, D5)
- Test IDs: `scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'` → `IDs: 1, missing: 0`
- CI run: https://github.com/RanjithKumar-Noone/pqc-scanner-template/actions/runs/46954837198 (push) and
  https://github.com/RanjithKumar-Noone/pqc-scanner-template/actions/runs/46954944781 (dispatch), both success.
  Build: actionlint 1.7.12 = 0 findings; `template-selfcheck.sh` = OK; `scripts/tests/run.sh` = 19/19 passed.
- Deviations from spec (each with ADR link): no ADR needed; the following are recorded in docs/OPEN_QUESTIONS.md:
  - GH-13 injection rule is stricter than the spec: it rejects **any** `${{ }}` inside `run:`, not only `${{ inputs.`.
  - `persist-credentials: false` was added to `actions/checkout` (OQ-8).
  - The negative tests mutate the real `pqc-scan.yml` instead of using committed fixture directories (plan said
    fixtures), so the tests cannot drift from the workflow.
  - Pins: actions/checkout v7.0.1, create-github-app-token v3.4.0, upload-artifact v7.0.2 (latest at build time; the spec shows
    no versions); rhysd/actionlint image 1.7.12 by digest.
- New open questions (docs/OPEN_QUESTIONS.md): OQ-1 placeholder agent image digest (**blocks S11c**), OQ-2 GHCR org name,
  OQ-3 `matrix.job` shape, OQ-4 maxParallel duplication, OQ-5 Dependabot cannot bump the image digest, OQ-6 manifest-flow
  helper, OQ-7 licence, OQ-8 persist-credentials.
- Known limitations / deferred:
  - `pqc-scan.yml` is not runnable until OQ-1 is resolved; the self-check warns about the all-zero digest.
  - The self-check is line-based: it handles block-style and flow-style `permissions`, inline and `|`/`>` run scripts.
    actionlint covers YAML validity.
  - A real dispatch, the selftest and GH-14/GH-15 are S11c. GH-01…12 and GH-14…16 belong to pqc-platform.
  - No `supply-chain.yml` (this repo has no packages); making the repo public is a manual step.
- How to demo it (Git Bash):
  ```bash
  bash scripts/template-selfcheck.sh .github/workflows        # OK (+ placeholder-digest warning)
  bash scripts/tests/run.sh                                    # passed: 19, failed: 0
  docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667 -color
  bash scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'
  # Break a rule, e.g. change contents: read → write in pqc-scan.yml, rerun the self-check → PERMISSIONS failure
  ```
