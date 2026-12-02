# PQC — Build Runbook

> **For:** Ranjith (driver) and Srikanth (catalog reviewer, design partners). Version 1.3 — 7 Nov 2026 (cbomkit decision, third-party policy, design-first dashboards, per-step test-ID filter, test-ID script accepts fixture labels). Copy-paste prompts for every step: `PQC_STEP_PROMPTS.md`.
> **What this is:** the exact order of work, which spec files Claude Code gets at each step, how to prove each step is really finished before moving on, and how to verify the whole product end to end at the end.
> **Rule of the runbook:** never start step N+1 until step N has passed its gate and is merged and tagged.

---

## Part 0 — One-time setup (before Step 1)

### 0.1 Legal hygiene (do first)
- Confirm your and Srikanth's employment contracts allow this venture (IP assignment, outside work). Build only on personal hardware, personal accounts, personal time.
- **Never test on employer code.** Use the fixtures in the specs, your own projects, or public open-source repos.

### 0.2 GitHub organisations and repos

| Org | Purpose | Repos |
|---|---|---|
| `pqcready-dev` (placeholder name) | Development | `pqc-collector` (keep private until v0.1.0, then public), `pqc-platform` (private), `pqc-scanner-template` (private until S11, then public) |
| `pqc-e2e-acme` (placeholder) | A **fake customer** for end-to-end tests | `acme-payments` (copy of the Java fixture), `polyglot-shop` (copy of the polyglot fixture), `acme-clean` (Spring Boot app with no crypto), `acme-restricted` (reader app deliberately **not** installed on it), `pqc-scanner` (created from the template at S11) |

Branch protection on `main` in every dev repo: PR required, CI green required, 1 review (you).

### 0.3 Put the specs where Claude Code can read them

Copy the files into `docs/specs/` of each repo:

| Repo | Files in `docs/specs/` |
|---|---|
| `pqc-collector` | `THIRD_PARTY_POLICY.md`, `PHASE1_COLLECTOR_SPEC.md`, `PHASE1_TEST_PLAN.md`, `P2-00-OVERVIEW.md`, `P2-03-ORCHESTRATION-AND-AGENT-PROTOCOL.md`, `P2-04-AGENT-RUNTIME.md`, `P2-08-DASHBOARDS-AND-EVIDENCE.md`, `P2-09-MODE-C-AGENT.md` |
| `pqc-platform` | `THIRD_PARTY_POLICY.md`, `P2-00` … `P2-10` (all eleven) + `PHASE1_COLLECTOR_SPEC.md` (contract reference) + `PQC_UI_Mockups.pdf` in `docs/design/` |
| `pqc-scanner-template` | `THIRD_PARTY_POLICY.md`, `P2-00-OVERVIEW.md`, `P2-05-GITHUB-AND-MODE-B.md` |

Also copy `THIRD_PARTY_POLICY.md` to `docs/THIRD_PARTY_POLICY.md` in each repo (it is a living policy, not just a spec).

When a spec changes, update it in **every** repo that holds it (same commit message: `docs(spec): …`).

### 0.4 `CLAUDE.md` in each repo root

Claude Code reads this automatically every session. Use this template (adjust the first line and commands per repo):

```markdown
# CLAUDE.md

## Project
PQC readiness — <pqc-collector: open-source scanner + agent | pqc-platform: control plane | pqc-scanner-template: Mode B workflow>.
Specs are in docs/specs/. The task prompt names the step and spec section to build.

## Working rules
1. Build ONLY the step named in the prompt. Anything else → docs/OPEN_QUESTIONS.md.
2. Plan first: list test IDs + files you will create; wait for approval.
3. Test-first: write the step's acceptance tests before the implementation. Put the test ID in
   the method name (`IN07_idempotentUpload`) or Playwright title (`'UI-04 bulk scan'`).
4. Frozen contracts — change only with an ADR in docs/adr/ AND my explicit approval:
   findings.json schema, fingerprint v1, RawFinding schema, agent protocol, trust principles T1–T7.
5. Collector never uses the network. Never read private keys. Never log tokens, payloads or file contents.
6. Commit in small conventional commits. Run the full build before saying "done".
7. Finish every step by writing docs/steps/<STEP>-report.md (template in docs/specs/PQC_BUILD_RUNBOOK.md §1.4).
8. Dependencies follow docs/THIRD_PARTY_POLICY.md. Any new library, tool or data set: fill the §6 checklist in the PR and STOP for approval unless it is Green tier. Never add org.sonarsource.*, MinIO, Semgrep rules, CodeQL or Moderne MSAL modules.

## Commands
- Build + all tests: ./mvnw verify
- (platform) Frontend: cd frontend && npm ci && npm run lint && npm run typecheck && npm test && npx playwright test
- (platform) Local stack: docker compose -f deploy/docker-compose.yml up -d
- Test-ID coverage: scripts/check-test-ids.sh docs/specs/<spec>.md
```

Also copy this runbook into `docs/specs/` of each repo so the report template is available.

### 0.5 Test-ID coverage script (add to every repo as `scripts/check-test-ids.sh`)

It reads the acceptance-test IDs from a spec's tables/lists and fails if any ID has no test.

```bash
#!/usr/bin/env bash
# Usage: scripts/check-test-ids.sh <spec.md> [--only '<regex>'] [test-root ...]
#   --only  limits the check to the IDs of the current step, e.g. --only '^(J|N|FP)-|^O-0[1-8]$'
# Exemptions (manual/perf/workflow-only tests): one ID per line in docs/test-exemptions.txt with a reason.
set -euo pipefail
spec="$1"; shift
only='.*'
if [[ "${1:-}" == "--only" ]]; then only="$2"; shift 2; fi
roots=("${@:-.}")
exempt="docs/test-exemptions.txt"
missing=0; total=0
ids=$(grep -oE '^ *(\| *|- )[A-Z]{1,5}-[0-9]{2}\b' "$spec" | grep -oE '[A-Z]{1,5}-[0-9]{2}' | grep -E "$only" | sort -u || true)
for id in $ids; do
  total=$((total+1))
  if [[ -f "$exempt" ]] && grep -qE "^${id}\b" "$exempt"; then echo "EXEMPT : $id"; continue; fi
  m="${id/-/}_"
  # Accepted forms: method name prefix (J01_), quoted ID ('UI-04 …', @DisplayName("J-10 …")),
  # fixture label (id: J-10 in expected-findings.yaml), workflow step (name: AC-02 …), comment (# MP-01 in invoker.properties)
  if ! grep -rqE "(\b${m}|['\"\`]${id}\b|\bid: *${id}\b|\bname: *${id}\b|# *${id}\b)" "${roots[@]}" \
       --exclude-dir=docs --exclude-dir=node_modules --exclude-dir=target --exclude-dir=.git \
       --include='*.java' --include='*.ts' --include='*.tsx' --include='*.yml' --include='*.yaml' \
       --include='*.sh' --include='*.properties'; then
    echo "MISSING: $id"; missing=$((missing+1))
  fi
done
echo "IDs: $total, missing: $missing"
[[ $total -gt 0 ]] || { echo "No IDs matched — check the --only filter"; exit 1; }
[[ $missing -eq 0 ]]
```

### 0.6 Your machine
JDK 21, Maven 3.9, Docker, Node 20 LTS, `gh` CLI, Claude Code. Optional: `cloudflared` (tunnel for S11), `cyclonedx` CLI (CBOM validation).

---

## Part 1 — The loop you repeat for every step

### 1.1 Start
1. `git checkout -b step/SNN-<name>` in the step's repo.
2. **Start a fresh Claude Code session** for each step (clean context; the specs and `CLAUDE.md` carry continuity, not chat history).
3. Paste the step's prompt from Part 2.

### 1.2 Plan gate (before any code)
Ask Claude Code to use plan mode and produce: test IDs it will implement, files/modules it will create, migrations, ADRs it expects to write, and anything in the spec it finds ambiguous. **You approve or correct the plan.** If the plan touches modules outside the step, stop it.

### 1.3 Build
Let it implement. For large steps (marked ⚠ below) tell it to commit and report after each sub-part and wait for "continue".

### 1.4 Completion report (Claude Code writes `docs/steps/SNN-report.md`)

```markdown
# SNN — <name> — completion report
- Spec: docs/specs/<file> (sections …)
- Test IDs: <output of scripts/check-test-ids.sh>
- CI run: <link>   Build: ./mvnw verify = PASS
- Deviations from spec (each with ADR link):
- New open questions (docs/OPEN_QUESTIONS.md):
- Known limitations / deferred:
- How to demo it (exact commands):
```

### 1.5 Exit gate — all must be true

| # | Check | How |
|---|---|---|
| G1 | CI green on the PR | GitHub checks |
| G2 | Every acceptance-test ID of this step implemented | `scripts/check-test-ids.sh docs/specs/<spec> --only '<step regex>'` → `missing: 0` (regex per step in `PQC_STEP_PROMPTS.md`; exemptions reviewed by you) |
| G3 | Tests actually assert behaviour | Open 3 random tests: do they check the outcome, not just "status 200"? |
| G4 | Independent review clean | Fresh Claude Code session with the reviewer prompt (§1.6) → no unmet "must" requirements |
| G5 | Your manual check passes | The step's "You check" list in Part 2 |
| G6 | Decisions recorded | ADRs written for listed decisions; `OPEN_QUESTIONS.md` reviewed (answer or defer each) |
| G7 | No scope creep | PR diff only touches the step's modules |
| G8 | Licence & supply chain green | `supply-chain.yml` passes (allowlist, banned artifacts, SBOM, OSV, NOTICE); every new dependency has the policy checklist in the PR |

All pass ⇒ merge, then `git tag sNN-done && git push --tags`.
Any fail ⇒ paste the failure into the **same** step session and fix. If the **spec** is wrong, fix the spec first (all repos), add an ADR, then the code.

### 1.6 Reviewer prompt (new session, read-only)

> You are reviewing branch `step/SNN-<name>` against `docs/specs/<file>` sections <…>. **Do not modify any files.** Produce: (1) a table — requirement (spec section) | implemented? | evidence (file:line or test ID) | gap; (2) tests that exist but assert too little; (3) code outside the step's scope; (4) any violation of trust principles T1–T7 or frozen contracts. Be strict; "partially" counts as a gap.

---

## Part 2 — The steps

Legend: **Repo** · **Hand over** (files Claude Code must read) · **Prompt** · **Automated gate** · **You check** (manual, 15–45 min) · ⚠ = large, build in sub-parts.

### Handover sequence at a glance

| Step | Repo | Hand these files to Claude Code | Build spec sections | Tests that must pass |
|---|---|---|---|---|
| S01 | collector | `THIRD_PARTY_POLICY.md`, `PHASE1_COLLECTOR_SPEC.md`, `PHASE1_TEST_PLAN.md` | M0 (§13), §7.1, §5.4, §17 | TP §15 ARCH-01…05, §16 LIC-01…05 |
| S02 | collector | same three | M1 | TP §3.1, §5, §6.1, ARCH-06/07, synthetic + cbomkit-derived gates |
| S03 | collector | same three | M2 | TP §3.2–3.6, §4, §7, ARCH-08/09, polyglot gate |
| S04 | collector | same three | M3 | TP §6.2–6.4 |
| S05 | collector | same three | M4 | TP §8.1, §8.2, §9 |
| S06 | collector | same three | M5 | TP §8.3, §8.4, §10, §11 (incl. §11.3 CB-01…03), §16 LIC-06 |
| S07 | platform | `THIRD_PARTY_POLICY.md`, `P2-00`, `P2-01` | WP-01 | F-01…F-20 |
| S08 | platform | `P2-00`, `P2-02`, `PHASE1_COLLECTOR_SPEC.md` | WP-02 | IN-01…IN-26 |
| S09a | collector | `P2-00`, `P2-03` | WP-03 (`agent-protocol` only) | AP-17 + contract fixtures |
| S09b | platform | `P2-00`, `P2-03` | WP-03 (rest) | AP-01…AP-20 |
| S10 | collector | `P2-00`, `P2-03`, `P2-04` | WP-04 | AG-01…AG-21 |
| S11a/b/c | platform + template | `P2-00`, `P2-05` | WP-05 | GH-01…GH-16 |
| S12 | platform | `P2-00`, `P2-06`, `docs/design/PQC_UI_Mockups.pdf` | WP-06 | UI-01…UI-14 |
| S13 | platform | `P2-00`, `P2-07` | WP-07 | IS-01…IS-15 |
| S14a | collector | `P2-00`, `P2-08` | WP-08 §4.7 (`verify-evidence`) | DB-06 (verifier side) |
| S14b | platform | `P2-00`, `P2-08`, `docs/design/PQC_UI_Mockups.pdf` | WP-08 §4.0 prototype on demo data | DB-14…DB-20, DB-22, DB-24, DB-26, DB-27 on demo data + **DB-25 usability round 1** |
| S14c | platform | `P2-00`, `P2-08`, `docs/ux/review-1.md`, `docs/ux/usability-round-1.md` | WP-08 rest (real data, goals, digests, evidence) | DB-01…DB-27 (DB-25 round 2 on release build) |
| S15 | platform | `THIRD_PARTY_POLICY.md`, `P2-00`, `P2-10` | WP-10 | HD-01…HD-13 |
| S16 | platform | `P2-00`, this runbook (Part 3) | Golden path automation | Suite green 3 nights |
| S17 | both | `P2-00`, `P2-03`, `P2-04`, `P2-09` | WP-09 (when needed) | MC-01…MC-17 |

The prompt for each step is the base prompt below plus the step-specific notes that follow.

Base prompt used by every step (fill the blanks):

> Read `CLAUDE.md`, then fully read: <hand-over files>. Read `docs/THIRD_PARTY_POLICY.md` before adding any dependency. Implement **only** <step / milestone / WP>. Start in plan mode and wait for my approval. Write the acceptance tests listed for this step first, then the implementation. Stop when all of them pass and `docs/steps/<SNN>-report.md` is written.

### Phase 1 — `pqc-collector`

#### S01 — Skeleton, module boundaries, licence guardrails (Phase 1 M0)
- **Hand over:** `THIRD_PARTY_POLICY.md`, `PHASE1_COLLECTOR_SPEC.md`, `PHASE1_TEST_PLAN.md`
- **Prompt:** base prompt with "Phase 1 milestone M0 (spec §13) — module boundaries §7.1, RawFinding schema §5.4, supply-chain controls §17 and `THIRD_PARTY_POLICY.md` §5, `NOTICE`, ADR-0001 (record the decided engine choice in §7.2 — do not re-evaluate it), ADR-0002, ADR-0003, fixture project skeletons".
- **Automated gate:** `./mvnw verify`; TP §15 ARCH-01…05; TP §16 LIC-01…05; `supply-chain.yml` green.
- **You check:**
  - Add `import com.github.javaparser.*;` to a class in `collector-core` → build must fail. Revert.
  - Add `org.sonarsource.java:sonar-java-plugin` to any module → build must fail (LIC-02). Revert.
  - `./mvnw dependency:tree | grep -i sonar` → nothing.
  - ADR-0001 states: own JavaParser detector; cbomkit only for rule knowledge, test cases and a CI-only benchmark; reasons (SSALv1).
  - `benchmark/fixtures/acme-payments` compiles with `mvn -q compile`.

#### S02 — Core pipeline + Java detector (M1) ⚠
- **Hand over:** same three files.
- **Prompt:** base prompt with "M1". Sub-parts: (a) model, catalog loader, fingerprint; (b) catalog knowledge for JCA/BouncyCastle informed by IBM's cbomkit rules (data reuse per spec §7.2 — reimplement, don't copy Sonar-dependent code); (c) Java AST detector; (d) pipeline + findings.json + `--dump-raw`; (e) port IBM/PQCA-authored test sources into `benchmark/fixtures/cbomkit-derived/` with attribution and labels.
- **Automated gate:** test plan §3.1, §5, §6.1 (O-01…O-08), ARCH-06/07; harness synthetic gate **precision = 1.00, recall ≥ 0.95**; cbomkit-derived gate **precision ≥ 0.98, recall ≥ 0.95**.
- **You check:**
  - Open `findings.json` for the fixture: J-01 is RSA-1024 HIGH; N-05 (fake `Cipher` class) is **absent**.
  - Add 20 blank lines above J-01, rerun: fingerprint unchanged.
  - **Srikanth reviews every entry in `catalog/algorithms.yaml` and `catalog/java/apis.yaml`** and signs off in the PR.
  - Every file in `benchmark/fixtures/cbomkit-derived/` keeps its IBM/PQCA Apache-2.0 header; none mentions SonarSource; `NOTICE` has the attribution.

#### S03 — Other detectors, context, scoring (M2) ⚠
- **Hand over:** same three files.
- **Prompt:** base prompt with "M2". Sub-parts: (a) Spring config + Maven deps; (b) keystore + infra-tls; (c) `.pqc.yml`, suppressions, severity, scoring.
- **Automated gate:** §3.2–3.6, §4, §7, ARCH-08/09; polyglot gate precision/recall = 1.00.
- **You check:**
  - Scan `polyglot-shop` (no Java): only certificate/TLS findings, no errors.
  - Search all outputs for `FAKEKEYBODY` → zero hits.
  - `acme-payments-nocontext`: risk shows unknown factors and lower confidence.
  - Srikanth signs off `catalog/tls.yaml` and `catalog/infra/*`.

#### S04 — Outputs: CBOM, SARIF, HTML (M3)
- **Hand over:** same three files.
- **Prompt:** base prompt with "M3".
- **Automated gate:** §6.2–6.4.
- **You check:**
  - `cyclonedx validate --input-file cbom.cdx.json` passes.
  - Turn Wi-Fi off, open `report.html`: works fully; filter HIGH; open a finding; risk breakdown shows 5 factors.
  - Upload `results.sarif` to a scratch repo in `pqc-e2e-acme` (code scanning): alerts appear on the right lines.

#### S05 — CLI, Docker, baseline (M4)
- **Hand over:** same three files.
- **Prompt:** base prompt with "M4".
- **Automated gate:** §8.1, §8.2, §9.
- **You check:**
  - Exit codes: fixture with default config → 1; `--fail-on NONE` → 0; bad config → 2.
  - `docker run --rm --network none -v "$PWD/benchmark/fixtures/acme-payments:/src" <image> scan /src --out /src/out --fail-on NONE` → works offline.
  - Baseline: `--write-baseline`, add one `DES` call, rescan with baseline → only that finding NEW, exit 1.

#### S06 — Maven plugin, GitHub Action, release candidate (M5) ⚠
- **Hand over:** same three files.
- **Prompt:** base prompt with "M5 except the manual acceptance §12 (that runs in parallel with design partners)".
- **Automated gate:** §8.3, §8.4, §10 (perf budgets), §11 real-world corpus gates, **§11.3 cbomkit comparison lane (CB-01…CB-03)**, §16 LIC-06; `docs/test-exemptions.txt` lists only §12 items and workflow-only checks.
- **You check:**
  - Run `mvn pqc:scan` on **your own** Spring Boot project (or a public one) — findings make sense.
  - Action runs in `pqc-e2e-acme/acme-payments` and uploads SARIF.
  - Read `benchmark/results/cbomkit-compare-<date>.md`: our recall ≥ cbomkit's on JCA/BC; every "only cbomkit found" item triaged.
  - Release artifacts contain no cbomkit/Sonar classes (LIC-03); SBOM and `NOTICE` attached to the release.
  - Tag `v0.1.0-rc.1`; publish image to GHCR.
- **In parallel (Srikanth):** run the manual acceptance checklist (test plan §12) with 2 design partners. Their feedback may change the catalog before `v0.1.0` final; Phase 2 continues meanwhile.

### Phase 2 — control plane

#### S07 — Platform foundation (WP-01) ⚠ · `pqc-platform`
- **Hand over:** `P2-00-OVERVIEW.md`, `P2-01-FOUNDATION.md`
- **Prompt:** base prompt with "WP-01". Sub-parts: (a) skeleton + compose + DB roles + RLS; (b) auth, orgs, members, RBAC; (c) audit chain, scheduler, blob store; (d) frontend shell + Members/Audit pages + CI.
- **Automated gate:** F-01…F-20 (local stack uses SeaweedFS for S3; no MinIO).
- **You check:**
  - `docker compose up`, log in as each Keycloak test user; menus differ per role.
  - Create two orgs with two users: neither sees the other's members or audit log.
  - In `psql` as `pqc_app` without setting the tenant: `SELECT count(*) FROM membership;` → 0.
  - Audit log → "Verify chain" → OK.

#### S08 — Domain model & ingestion (WP-02) ⚠ · `pqc-platform`
- **Hand over:** `P2-00`, `P2-02-DOMAIN-AND-INGESTION.md`, `PHASE1_COLLECTOR_SPEC.md` (§5, findings 1.1)
- **Prompt:** base prompt with "WP-02". Sub-parts: (a) tables + ingest tokens + validation pipeline; (b) reconciliation + guards; (c) context/risk + deep links + read APIs + retention.
- **Automated gate:** IN-01…IN-26.
- **You check (using the real collector from S05):**
  - Create an ingest token, scan `acme-payments` with the CLI, upload:
    `curl -sS -X POST "$URL/ingest/v1/results" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" --data @envelope.json` → 202; issues appear via `GET /api/v1/issues`.
  - Add `"snippet":"x"` to one finding and upload → 422 `code-content-not-accepted`.
  - Remove the DES call in a copy of the fixture, rescan, upload → that issue is FIXED; put it back → REOPENED.
  - Change catalog version + remove many findings → result `NEEDS_REVIEW`.

#### S09 — Orchestration & agent protocol (WP-03) · two repos
- **S09a `pqc-collector`:** `agent-protocol` module only.
  - **Hand over:** `P2-00`, `P2-03-ORCHESTRATION-AND-AGENT-PROTOCOL.md` · **Prompt:** "WP-03, only the `agent-protocol` module in this repo (DTOs, JSON schemas, JWS sign/verify, fixtures, AP-17)". Publish the artifact (GitHub Packages).
- **S09b `pqc-platform`:** everything else in WP-03.
  - **Hand over:** `P2-00`, `P2-03` · **Prompt:** "WP-03 platform part, consuming the published `agent-protocol` artifact".
- **Automated gate:** AP-01…AP-20 (AP-17 in collector repo).
- **You check:**
  - Create a scan run of 3 repos via API with `FakeExecutor` → 3 jobs; stop sending events → jobs requeue then `TIMED_OUT`.
  - Fetch `/agent/v1/keys`; verify a job spec offline with the library; change one character → verification fails.
  - Create a schedule for 2 minutes from now (Asia/Kolkata) → run appears with trigger "Schedule".

#### S10 — Agent runtime (WP-04) · `pqc-collector`
- **Hand over:** `P2-00`, `P2-03` (§4.4–4.6), `P2-04-AGENT-RUNTIME.md`
- **Prompt:** base prompt with "WP-04".
- **Automated gate:** AG-01…AG-21.
- **You check:**
  - `pqc-agent preview --findings out/findings.json` with network off → prints payload; compare with an actual upload's local audit sha256.
  - Run the agent image with `--read-only --tmpfs /work`; `pqc-agent version` shows agent + collector + protocol versions.
  - Read `pqc-agent/README.md` as if you were a bank's security reviewer: is "what we send" crystal clear?

#### S11 — GitHub integration & Mode B (WP-05) ⚠ · `pqc-platform` + `pqc-scanner-template`
- **Pre-requisite:** the platform must be reachable from GitHub (webhooks, OIDC uploads from Actions). Use a tunnel (`cloudflared tunnel`) for development, and stand up a minimal **staging** environment (pull this small piece of WP-10 forward) for the nightly GH-15 test.
- **S11a platform:** **Hand over:** `P2-00`, `P2-05-GITHUB-AND-MODE-B.md` · **Prompt:** "WP-05 platform part; start with the spike in §4.1 and write its ADR before anything else".
- **S11b template repo:** **Hand over:** `P2-00`, `P2-05` · **Prompt:** "WP-05 §4.4 — the `pqc-scanner-template` repo and its self-check workflow (GH-13)".
- **S11c real end-to-end:** register a **dev** GitHub App with exactly the §4.1 permissions; install on `pqc-e2e-acme`; create `pqc-scanner` from the template; create the customer-side reader app; add secrets; run GH-15.
- **Automated gate:** GH-01…GH-16 (GH-15 green on staging).
- **You check:**
  - GitHub's app installation screen for `pqc-e2e-acme` shows **no Contents permission**.
  - Selftest → `VERIFIED`. Scan 4 repos → 3 succeed, `acme-restricted` fails with `CLONE_AUTH_FAILED` and a link to the Actions run.
  - Download the `pqc-audit-*` artifact from the Actions run: payload sha256 equals `payloadSha256` of the stored result (`GET /api/v1/results/{id}`).

#### S12 — Scans & inventory UI (WP-06) · `pqc-platform`
- **Hand over:** `P2-00`, `P2-06-SCAN-AND-INVENTORY-UI.md`, `docs/design/PQC_UI_Mockups.pdf`
- **Automated gate:** UI-01…UI-14.
- **You check (as each persona):** onboarding checklist on a fresh org; repositories table shows last scan / status / triggered by for manual, schedule and CI runs; scoped manager sees only their Application; failure messages are understandable to a non-developer.

#### S13 — Issue management (WP-07) ⚠ · `pqc-platform`
- **Hand over:** `P2-00`, `P2-07-ISSUE-MANAGEMENT.md`
- **Prompt sub-parts:** (a) status workflow, teams, assignment, SLA; (b) exceptions, comments, notifications; (c) GitHub Issues adapter, saved views, CSV.
- **Automated gate:** IS-01…IS-15.
- **You check:** assign → developer sees "My issues"; developer cannot approve own exception; Mailpit shows emails with no code; GitHub issue created in `acme-payments` contains only path/line/remediation/links and closes itself after a fix + rescan.

#### S14 — Dashboards, digests & evidence (WP-08) — design-first · `pqc-platform` + small `pqc-collector` part
- **S14a collector:** `pqc-agent verify-evidence` command (WP-08 §4.7).
- **S14b platform — prototype on demo data (WP-08 §4.0 steps 1–3):**
  - **Hand over:** `P2-00` (§13 UX principles), `P2-08`, `docs/design/PQC_UI_Mockups.pdf`.
  - **Prompt:** "WP-08 §4.0 steps 1–3 only: seeded 'Acme Payments' demo tenant, all six persona pages + Application page with headline sentence, tiles, click-through, freshness banner, Top-3 actions, goals/projection, glossary, View-as-table, presentation mode — backed by demo data. Do not build digests or evidence packs yet."
  - **Gate:** DB-14…DB-20, DB-22, DB-24, DB-26, DB-27 green on demo data; visual snapshots captured.
  - **You and Srikanth:** 30-min walkthrough as each persona → `docs/ux/review-1.md`. Then run **usability round 1 (DB-25)** with ≥ 5 people (≥ 2 non-technical, e.g. a finance or ops person, ideally one design-partner CISO): read each task aloud, time it, don't help, collect SUS. Record in `docs/ux/usability-round-1.md`.
- **S14c platform — real data and the rest:**
  - **Hand over:** `P2-00`, `P2-08`, `docs/ux/review-1.md`, `docs/ux/usability-round-1.md`.
  - **Prompt:** "Fix every issue from the review and usability round 1, then implement the rest of WP-08 (real metrics, snapshots, goals, weekly digest, monthly PDF, evidence packs)."
  - **Gate:** DB-01…DB-27 (DB-25 round 2 on the release build: every task ≥ 4/5, SUS ≥ 80).
- **You check:**
  - The **10-second test**: open the executive overview on your phone, cover the screen, show it to someone for 10 seconds — can they say whether things are getting better and which Application is worst?
  - Hand-calculate readiness % for Payments from the issue list; compare with the dashboard.
  - Click five random numbers: each list adds up to the number shown.
  - Receive the weekly digest in Gmail and Outlook with images off — still readable.
  - Generate an evidence pack, run `pqc-agent verify-evidence pack.zip` → OK; edit one CSV in the zip → FAIL.

#### S15 — Production hardening (WP-10) · `pqc-platform`
- **Hand over:** `P2-00`, `P2-10-PRODUCTION-HARDENING.md`
- **Automated gate:** HD-01…HD-11 (HD-12 is the external VAPT).
- **You check:** staging and production in an India region; restore drill done; ZAP report clean; trust docs read by both founders. **Book the CERT-In empanelled VAPT auditor early** (lead times are weeks).

#### S16 — Golden-path automation · `pqc-platform`
- **Hand over:** `P2-00`, this runbook (Part 3).
- **Prompt:** "Automate Part 3 scenarios A–L of `PQC_BUILD_RUNBOOK.md` as an API + Playwright suite under `e2e/golden-path/`, running nightly against staging using the `pqc-e2e-acme` org. Scenarios that need a human (GitHub UI screens) become checklist items in `e2e/golden-path/MANUAL.md`."
- **Gate:** suite green 3 nights in a row.

#### S17 — Mode C agent (WP-09) — only when a design partner needs it
- **S17a collector** (agent `register`/`run`, providers, packaging) and **S17b platform** (registry, endpoints, UI). **Hand over:** `P2-00`, `P2-03`, `P2-04`, `P2-09-MODE-C-AGENT.md`.
- **Gate:** MC-01…MC-16 + MC-17 pilot sign-off with the partner's InfoSec.

### Order at a glance

```
S01 → S02 → S03 → S04 → S05 → S06 ──(partner acceptance in parallel)
                                  ↓
S07 → S08 → S09a → S09b → S10 → S11a → S11b → S11c → S12 → S13 → S14a → S14b → (review + usability round 1) → S14c → S15 → S16
                                                                          (S17 when needed)
Optional overlap: S07 can start after S03 if you want, because WP-01 needs nothing from the collector.
```

---

## Part 3 — Verifying the entire flow (golden path)

Run on **staging**, against the fake customer org `pqc-e2e-acme`, with six test users: Admin, Security Lead, Manager (scoped to "Payments"), Developer, Executive, Auditor — plus one user in a **second org** for isolation checks.

### 3.1 Prepare the canaries (proves "no code ever reaches us")
In the test repos, plant unique strings that must **never** appear on the platform:
- `acme-payments/src/main/java/.../KeyUtil.java`: comment `// PQC_CANARY_COMMENT_7c1e` and a string literal `"PQC_CANARY_LITERAL_7c1e"` next to a crypto call.
- `polyglot-shop/secrets/dev.key` body containing `PQC_CANARY_KEY_7c1e`.
- `acme-payments/README.md`: `PQC_CANARY_README_7c1e`.

### 3.2 Scenarios

| # | Scenario (persona) | Pass when |
|---|---|---|
| **A** | **Onboarding** (Admin): create org, invite 5 users, connect GitHub, pick scanner repo, reader app secrets, selftest | All invites accepted; GitHub permission screen shows no Contents; connection `VERIFIED` |
| **B** | **Inventory** (Admin): repos appear; create Application "Payments" (PCI, INTERNET, 10 y retention); assign `acme-payments` | Repo count matches the org; context saved; audit entries present |
| **C** | **First bulk scan** (Security Lead): scan all 4 repos | 3 succeed; `acme-restricted` fails `CLONE_AUTH_FAILED` with a clear hint; repo table shows last scan, status, "triggered by Security Lead" |
| **D** | **Result correctness**: compare with `expected-findings.yaml` | `acme-payments` issue counts per severity match expectations; `polyglot-shop` shows only cert/TLS/key findings; `acme-clean` has 0 findings ≥ MEDIUM; "View in GitHub" opens the right file and line |
| **E** | **Trust checks** (you) | (1) canary search returns **zero** hits across: `pg_dump` of the staging DB, all object-storage objects, application logs, Mailpit/email logs, created GitHub issues, evidence pack contents; (2) Actions audit artifact sha256 = stored `payloadSha256`; (3) upload with a snippet → 422; (4) `GET /app` on our GitHub App lists no `contents` |
| **F** | **CI mode** (Developer): add the collector Action with `upload: true` to `acme-payments`; open a PR adding `Cipher.getInstance("DES/CBC/PKCS5Padding")` | PR shows a SARIF alert on that line and the check fails on the new finding; after merge, a `CI_PUSH` run appears "triggered by <developer's GitHub login>" |
| **G** | **Triage and fix** (Manager → Developer): new DES issue auto-assigned to the Payments team; manager assigns developer; developer sets In progress, replaces DES with AES-GCM, sets Ready for validation | Validation scan runs automatically; issue becomes FIXED; SLA shows MET; linked GitHub issue is commented and closed |
| **H** | **Accepted risk** (Developer → Security Lead): developer requests an exception for an RSA signature issue (partner constraint, 90 days) | Developer cannot approve it; Security Lead approves; status ACCEPTED_RISK with expiry; approver recorded |
| **I** | **Schedule** (Security Lead): schedule "Payments nightly" a few minutes ahead | Run appears with trigger "Schedule: Payments nightly" |
| **J** | **Leadership & audit** (Executive, Auditor) | Executive lands on the executive overview; headline sentence matches the tiles; readiness % for Payments equals your hand calculation; coverage banner and gaps list `acme-restricted`; every clicked number matches its list; executive overview usable on a phone; Monday weekly digest received with correct numbers and no code; Auditor generates an evidence pack; `pqc-agent verify-evidence` → OK; tampered copy → FAIL |
| **K** | **Access control** | Scoped Manager cannot see `polyglot-shop`; Developer cannot trigger scans; second-org user gets "not found" for any first-org URL; Executive cannot change anything |
| **L** | **Audit and recovery** (Admin) | Audit log shows every action above with the right actor; chain verification OK; uninstall the GitHub App → connection `DISCONNECTED`, data kept; reinstall → `VERIFIED` again |

### 3.3 Beta readiness checklist (all must be ticked)

- [ ] S01–S16 tagged `sNN-done`; every step report in `docs/steps/`.
- [ ] Golden path A–L passed manually once and the automated suite green 3 nights running.
- [ ] Canary search: zero hits (scenario E).
- [ ] Phase 1 manual acceptance (test plan §12) signed off by 2 design partners; catalog signed off by Srikanth.
- [ ] Dashboard usability round 2 (DB-25) passed on the release build: every task ≥ 4/5 participants, SUS ≥ 80.
- [ ] Licence & supply-chain checks green in all repos; `NOTICE`, SBOM and `THIRD_PARTY_POLICY.md` shipped with releases; cbomkit comparison report triaged.
- [ ] VAPT by a CERT-In empanelled auditor: no open high/critical findings.
- [ ] Trust docs (`docs/trust/`) reviewed by both founders.
- [ ] Restore drill done within the last 30 days.

When every box is ticked, you are ready to onboard design partners onto the platform.
