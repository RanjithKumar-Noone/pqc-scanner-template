# CLAUDE.md

## Project
PQC readiness — pqc-scanner-template: the public Mode B workflow template. A customer creates their
own scanner repo from it; GitHub Actions in **their** org runs `pqc-agent plan` / `run-once` per repo
with **their** read-only reader app. No application code lives here — only workflows, config, scripts, docs.
Specs are in docs/specs/ (THIRD_PARTY_POLICY.md, P2-00-OVERVIEW.md, P2-05-GITHUB-AND-MODE-B.md §4.4,
PQC_BUILD_RUNBOOK.md). The task prompt names the step and spec section to build.

## Working rules
1. Build ONLY the step named in the prompt. Anything else → docs/OPEN_QUESTIONS.md.
2. Plan first: list test IDs + files you will create; wait for approval.
3. Test-first: write the step's acceptance checks before the implementation. Put the test ID in a
   workflow step name (`name: GH-13 actionlint`) or a script/fixture comment (`# GH-13`).
4. Frozen contracts — change only with an ADR in docs/adr/ AND my explicit approval:
   findings.json schema, fingerprint v1, RawFinding schema, agent protocol, trust principles T1–T7,
   and the P2-05 §4.4 safety properties of `.github/workflows/pqc-scan.yml`:
   - `permissions` exactly `contents: read` + `id-token: write` (no job-level permissions)
   - every `uses:` pinned to a 40-char commit SHA; the agent image pinned by `@sha256:` digest
   - workflow inputs reach shell only via `env:` — never `${{ … }}` inside `run:`
   - only the scanner repo itself is checked out; repo code is cloned only by pqc-agent with the
     customer's reader-app token
5. This repo is public and runs inside customer orgs: never commit secrets, tokens, private keys or real
   customer names; nothing talks to the platform except pqc-agent (OIDC, no stored platform secret);
   no step may echo or log tokens, payloads or file contents.
6. Commit in small conventional commits. Run the self-check and its tests before saying "done".
7. Finish every step by writing docs/steps/<STEP>-report.md (template in docs/specs/PQC_BUILD_RUNBOOK.md §1.4).
8. Dependencies follow docs/THIRD_PARTY_POLICY.md. Any new action, tool, image or data set: fill the §6
   checklist in the PR and STOP for approval unless it is Green tier. Never add org.sonarsource.*, MinIO,
   Semgrep rules, CodeQL or Moderne MSAL modules. Pin actions by full SHA with a `# vX.Y.Z` comment and
   images by digest.

## Commands (Windows: run from Git Bash)
- Template self-check (GH-13 + §4.4 rules; pqc-scan.yml is checked against an allowlist of its exact
  shape, so any change to that workflow needs the allowlist in scripts/template-selfcheck.sh updated in
  the same commit; parses YAML with the digest-pinned yq image via Docker, or PQC_YQ=yq):
  scripts/template-selfcheck.sh .github/workflows
- Self-check tests (mutations of the real pqc-scan.yml + a second workflow file; slow on Windows,
  run in the background): scripts/tests/run.sh — subset: ONLY=<regex> (refused when CI=true; fails on an
  invalid regex or when nothing matches)
- Shellcheck: docker run --rm -v "$PWD:/repo" -w /repo --entrypoint shellcheck <actionlint image> scripts/*.sh scripts/tests/*.sh
- Lint workflows: docker run --rm -v "$PWD:/repo" -w /repo <rhysd/actionlint image pinned in .github/workflows/template-selfcheck.yml> -color
- Test-ID coverage: scripts/check-test-ids.sh docs/specs/P2-05-GITHUB-AND-MODE-B.md --only '^GH-13$'
