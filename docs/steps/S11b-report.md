# S11b — pqc-scanner-template (WP-05 §4.4) — completion report
- Spec: docs/specs/P2-05-GITHUB-AND-MODE-B.md (§4.4, §5 GH-13); P2-00 (T2, T3, D5)
- Test IDs: `scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'` → `IDs: 1, missing: 0`
- PR: https://github.com/RanjithKumar-Noone/pqc-scanner-template/pull/1
- CI run (template-selfcheck, final): https://github.com/RanjithKumar-Noone/pqc-scanner-template/actions/runs/46979329943
  (push, e648b11) — success; all four GH-13 steps green, `passed: 99, failed: 0`, job took 74 s.
  Earlier: 46976530431 (95/95), 46971280280 (allowlist, 92/92), 46962327877 (yq version, 56/56), 46955329672 / 46954837198 / 46954944781 (first version) — all success.
- Build (local, 03 Dec 2026, Git Bash + Docker on Windows), all exit 0:
  | Check | Result |
  |---|---|
  | actionlint 1.7.12 (`rhysd/actionlint@sha256:b1934ee5…`) over `.github/workflows/` | 0 findings |
  | shellcheck (from the same image) over `scripts/*.sh`, `scripts/tests/run.sh` | 0 findings (SC2016 disabled file-wide with reason: literal `${{ }}`) |
  | `scripts/template-selfcheck.sh .github/workflows` | OK (2 workflow files); 2 expected WARNINGs for the placeholder agent digest (OQ-1) |
  | `scripts/tests/run.sh` | passed: 99, failed: 0 — 1 good, 88 must-fail cases (IMAGE 21, SANDBOX 14, ALLOWLIST 11, INJECTION 10, PERMISSIONS 9, PIN 9, CHECKOUT 7, AUDIT 5, TRIGGER 2; 5 of them on a second workflow file), 7 must-pass allowed edits, 3 ONLY-filter guards |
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
- G4 re-review (same reviewer session, at f0d873a): all OQ-9 bypasses and OQ-11 false positives fixed, but pattern
  matching of `docker run` still lost to shell forms (`bash -c`, absolute path, quoting, global options, podman,
  compose) and several SANDBOX/AUDIT/CHECKOUT evasions remained (OQ-12). Fixed by switching to an **allowlist**:
  - `pqc-scan.yml` may contain only its fixed shape — top-level keys, jobs `plan`/`scan`, job keys, six step kinds
    (checkout, Validate input, plan, reader token, run-once, audit upload) with their own keys, `with:` and `env:`,
    in the required order. The two `docker run` scripts must match exact templates; only the image (digest-pinned,
    the same in both), the tmpfs size and an optional `--platform` may vary.
  - No `run:` script in any workflow may call `docker`/`podman`/`nerdctl`/`buildah` outside those templates.
  - Checkout matched case-insensitively, may only set `persist-credentials: false`; audit upload needs exactly
    `if: always()` and `retention-days` ≥ 30; `${{ }}` also banned in a `docker://` step's `with:`.
  - Every re-review finding is a test case; template-wide rules are also tested on a second workflow file.
- G4 review 3 (at 2dc9886): **verdict — no unmet "must" requirements apart from OQ-1; G4 passes.** All 30 earlier
  probes rejected, every GH-13 clause met. One should-fix gap, fixed here (OQ-13): an extra checkout before the audit
  upload could `git clean` `pqc-audit/` away — each job must now have exactly one checkout, as its first step (tests
  `co-audit-wipe`, `co-second-in-plan`, `co-missing-in-scan`). The README now lists the allowed edits per level. Low
  items accepted as is (OQ-13). Not adopted: `--network none` for the scan container — the agent needs the network
  to clone with the reader token and to upload.
- G4 review 4 (at 01ea552): **verdict — G4 passes apart from OQ-1**; every audit-wipe variant rejected. Low items,
  fixed here (OQ-14): `ONLY=<regex>` now fails closed (refused when `CI=true`, invalid regex → exit 2, no match →
  exit 1; guard cases in every full run); the scan job must have exactly one reader-token step; the README now
  matches the checker on one-of-each steps, `workflow_dispatch` inputs and job `needs`/`outputs`.
- **Follow-up fix `fix/S11b-agent-image` (03 Dec 2026): real, private agent image — closes OQ-1 and OQ-2.**
  - Both jobs now run `ghcr.io/ranjithkumar-noone/pqc-agent@sha256:43246144e8df10382e21b1f2c9de000f313527c5e688b11f086c7ee714ddfb4d`
    (0.2.0-rc.4). The version is a YAML comment on the line above each `run: >`: a trailing `# 0.2.0-rc.4` on the
    image line would sit inside the folded scalar and become part of the docker command.
  - The image is private (pqc-collector OQ 67), so each job has an optional **Registry login** step before its
    `docker run` and a **Registry logout** step (`if: always()`) as its last step. The login is a plain `run:`:
    secrets `PQC_REGISTRY_USER`/`PQC_REGISTRY_TOKEN` reach it only through `env:`, the token goes to
    `docker login ghcr.io --password-stdin` through stdin, and an empty token skips the step (anonymous pull).
  - **Deviation from OQ 67's suggestion** (`permissions: packages: read` + `docker/login-action` + `GITHUB_TOKEN`):
    `permissions` is a frozen §4.4 property, a third-party action was not wanted, and a customer org's
    `GITHUB_TOKEN` cannot read a private package of another account. No frozen §4.4 property changes (permissions,
    SHA pins, env-only inputs, single checkout), so no ADR. Per-customer pull credentials are OQ-15.
  - Self-check: new rule **REGISTRY** — login/logout scripts must match their templates byte for byte, login `env:`
    exactly the two secrets, logout exactly `if: always()`, at most one of each per job, as a pair, login before the
    job's `docker run`, logout last. Both steps stay optional (public image). The all-zero-digest WARNING is gone.
  - Tests first (`scripts/tests/run.sh`, `# GH-13 registry`): run against the old checker they failed (10 of 15).
    New cases: `reg-two-logins`, `reg-login-after-run`, `reg-secret-in-run` (INJECTION), `reg-login-changed`,
    `reg-login-echo-token`, `reg-extra-env` (ALLOWLIST), `reg-logout-not-always`, `reg-logout-changed`,
    `reg-no-logout`, `reg-logout-not-last`, `reg-login-action` (ALLOWLIST, a pinned `docker/login-action`);
    must-pass `ok-no-login` (pair removed) and `ok-login-renamed`.
  - Results (local, Git Bash + Docker): self-check OK (2 workflow files), **no warnings**; actionlint 0 findings;
    shellcheck 0 findings; `check-test-ids.sh … --only '^GH-13$'` → IDs: 1, missing: 0;
    `scripts/tests/run.sh` → passed: 112, failed: 0 (99 before + 11 registry cases + 2 must-pass).
  - Not verified: the digest against the registry (`docker buildx imagetools inspect` needs a GHCR login) and a real
    dispatch (S11c).
  - **Independent review of the fix (runbook §1.6, read-only, 04 Dec 2026, at master 4fb7b4f): verdict — passes;
    every "must" met.** The review covered the §4.4 frozen properties, CLAUDE.md rule 5, the REGISTRY rule and the
    reg-* tests. Self-check OK with no warnings. `check-test-ids.sh … --only '^GH-13$'` → IDs: 1, missing: 0.
    Nine targeted probes (folded `>` login, `shell:`, `continue-on-error:`, `env:` on logout, another secret in the
    login `env:`, the login template in another workflow, plan-only login-after-run, scan-only logout-not-last) all
    rejected. No T1–T7 violation; the OQ 67 deviation and "no ADR" were judged sound. Full `run.sh` not re-run.
    - Should-fix S1 (**fixed** on `docs/s11b-fix-review`): `reg-login-after-run` and `reg-logout-not-last` dropped
      the step in both jobs and re-inserted it in one, so the pair rule alone made them pass; `case_` grepped only
      the rule name. Now `case_` takes an optional expected message (fixed string, same line as the rule) and every
      reg-* case asserts its own; the order cases change one job only, per job: `reg-login-after-run` (plan),
      `reg-login-after-scan`, `reg-logout-not-last` (scan), `reg-logout-before-plan`. Checked against a copy of the
      checker with the two ordering checks made no-ops: all four now fail there (before, they would have passed).
    - Should-fix S2 (**fixed**): new negatives `reg-two-logouts`, `reg-login-shell`, `reg-login-continue`,
      `reg-login-id`, `reg-login-if`, `reg-logout-env`, `reg-login-other-secret`, `reg-login-folded`,
      `other-registry-login`, `other-registry-logout` (IMAGE in a second workflow file).
    - Results: `ONLY='^(reg-|other-registry|ok-no-login|ok-login-renamed)' scripts/tests/run.sh` → passed: 26,
      failed: 0; shellcheck 0 findings. The full suite now has 124 checks (112 + 12 new cases); its full run is the
      PR's template-selfcheck CI job.
    - Low items, still open: L1 on self-hosted runners `~/.docker/config.json` holds the token for the job (left behind if the runner
      dies; matrix jobs sharing HOME can log each other out) — README should say so; L2 the `env:` check joins
      values with spaces (not exploitable; same as `ENV_SCAN`); L3 OQ-2 wrongly says an org move changes the login
      host (`ghcr.io` stays); L4 "10 of 15" above does not match the 13 new cases listed; L5 OQ-15 must be decided
      before the first external customer and the README is unclear on who creates and holds the pull PAT.
- Deviations from spec (each with ADR link): no ADR needed; the following are recorded in docs/OPEN_QUESTIONS.md:
  - GH-13 injection rule is stricter than the spec: it rejects **any** `${{ }}` inside `run:`, not only `${{ inputs.`.
  - `persist-credentials: false` was added to `actions/checkout` (OQ-8).
  - The negative tests mutate the real `pqc-scan.yml` instead of using committed fixture directories (plan said
    fixtures), so the tests cannot drift from the workflow.
  - Pins: actions/checkout v7.0.1, create-github-app-token v3.4.0, upload-artifact v7.0.2 (latest at build time; the spec shows
    no versions); rhysd/actionlint image 1.7.12 by digest.
  - The self-check enforces more than GH-13 lists (an allowlist of the whole `pqc-scan.yml` shape), to guard the §4.4
    properties frozen in CLAUDE.md rule 4. Trade-off: customer edits beyond the allowed ones in the README (runs-on,
    max-parallel, timeouts, names, concurrency, retention ≥ 30, tmpfs size, `--platform`, reader `repositories:`)
    fail the self-check, and any template change must update the allowlist in the same commit.
  - New tool **yq** (mikefarah/yq 4.54.3, MIT, Green, run as a digest-pinned image, used in CI only; Scorecard 7.4,
    SECURITY.md present, release 09 Nov 2026). THIRD_PARTY_POLICY §6 checklist is in the PR description; add it to the
    §4.1 register at the next policy update (spec change across repos — not done in this step).
- New open questions (docs/OPEN_QUESTIONS.md): OQ-1 placeholder agent image digest (**blocks S11c**), OQ-2 GHCR org name,
  OQ-3 `matrix.job` shape, OQ-4 maxParallel duplication, OQ-5 Dependabot cannot bump the image digest, OQ-6 manifest-flow
  helper, OQ-7 licence, OQ-8 persist-credentials; from the G4 reviews OQ-9…OQ-14 (all resolved). OQ-1 and OQ-2
  resolved by fix/S11b-agent-image, which adds OQ-15 (per-customer pull credentials).
- Known limitations / deferred:
  - While `pqc-agent` is private, every scanner repo needs a `read:packages` pull token (OQ-15, open).
  - In workflows **other than** `pqc-scan.yml` the container-CLI ban is a word match, so deliberate obfuscation
    (`d\ocker`, a decoded string, a script file) is not caught there; `pqc-scan.yml` itself is fully allowlisted.
  - Running the tests locally on Windows takes ~30 min (yq container + many small processes per case; run it in the
    background); on CI the job takes ~75 s. Use `ONLY=<regex>` to run a subset locally.
  - A real dispatch, the selftest and GH-14/GH-15 are S11c. GH-01…12 and GH-14…16 belong to pqc-platform.
  - No `supply-chain.yml` (this repo has no packages); making the repo public is a manual step.
- How to demo it (Git Bash):
  ```bash
  bash scripts/template-selfcheck.sh .github/workflows        # OK
  bash scripts/tests/run.sh                                    # passed: 112, failed: 0 (ONLY=<regex> for a subset)
  docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667 -color
  bash scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'
  # Break a rule, e.g. change contents: read → write in pqc-scan.yml, rerun the self-check → PERMISSIONS failure
  ```
