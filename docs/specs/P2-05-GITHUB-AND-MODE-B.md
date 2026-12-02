# WP-05 — GitHub Integration & Mode B (central scanner repo)

> **Repos:** `pqc-platform` (integrations/github + MODE_B executor + OIDC authenticator) and new public template repo `pqc-scanner-template` · **Depends on:** WP-03, WP-04 · **Size:** L
> **Read first:** `P2-00-OVERVIEW.md` (T2, T3, D5).

---

## 1. Goal

A security lead with only GitHub access can connect their org, set up one scanner repo from our template, and trigger scans of any repos from our UI. Code is checked out **only on GitHub Actions runners in the customer's org**, with a credential **only the customer holds**. Our GitHub App cannot read code.

## 2. Scope

1. Our GitHub App definition, installation flow, webhook endpoint.
2. Repo inventory + teams sync (metadata only).
3. `pqc-scanner-template` repo (workflow, config, README, self-checks).
4. `MODE_B` executor: batching, `workflow_dispatch`, run tracking, cancel.
5. `GitHubOidcAuthenticator` for agent endpoints (Mode B) and ingestion (Mode A from GitHub Actions).
6. Scanner-repo registration + selftest; connection health.

## 3. Out of scope

GitHub Enterprise Server, GitLab, Bitbucket (WP-09); GitHub Issues sync (WP-07, which adds the Issues permission usage); PR comments/check runs (Mode A SARIF already covers PRs).

## 4. Design

### 4.1 Our GitHub App — permissions (minimal, verifiable by the customer)

| Permission | Level | Why |
|---|---|---|
| Metadata | Read | Repo inventory (mandatory) |
| Actions | Read & write | Dispatch/cancel the scanner workflow; read run status |
| Issues | Read & write | GitHub Issues sync (used in WP-07; requested now to avoid a later re-approval) |
| Organization → Members | Read | Teams and members for ownership |
| **Contents, Pull requests, Checks, Secrets, Workflows, Administration** | **None** | Not requested — ever |

Webhook events: `installation`, `installation_repositories`, `repository`, `workflow_run`, `workflow_job`, `organization`, `team`, `membership`, `member`, `issues` (WP-07).

**Known consideration (document on the trust page):** Actions write applies to every repo in the installation. The platform dispatches **only** to the tenant's registered scanner repo — enforced by a single code path (GH-04). Alternative (split into two apps) is recorded in `OPEN_QUESTIONS.md`.

**Spike (first task of this WP):** confirm which inventory fields are available with Metadata-only (e.g. default-branch head SHA). Anything requiring Contents is **not** requested; such fields come from scan results instead. Record findings in an ADR.

### 4.2 Installation flow (`integrations.manage`)

1. "Connect GitHub" ⇒ redirect to `https://github.com/apps/<app>/installations/new?state=<signed>`; `state` = JWS(tenantId, userId, nonce, exp 10 min).
2. Callback `GET /api/v1/integrations/github/callback?installation_id&setup_action&state` ⇒ verify state; fetch installation with app JWT; reject if the installation's account is already linked to another tenant (409); create `scm_connection(mode=GITHUB_APP, provider=GITHUB_CLOUD, github_installation_id, account_id, account_login)`.
3. Start full inventory sync.

### 4.3 Inventory and teams sync

- Full sync on install and nightly; incremental via `repository` / `installation_repositories` events. Upsert `repository` by numeric `external_id` (renames keep identity); `archived`, `visibility`, `default_branch`, `pushed_at`, `languages`.
- Teams: `team(id, tenant, source=GITHUB, external_id, slug, name)`, `team_member(team_id, github_login, github_user_id)`. (Mapping to platform users happens in WP-07.)
- Installation tokens cached until 5 min before expiry. Respect rate-limit headers (`x-ratelimit-remaining/reset`, secondary limits) with backoff.

### 4.4 `pqc-scanner-template` (public template repo)

```
pqc-scanner-template/
├── .github/workflows/pqc-scan.yml
├── .github/workflows/template-selfcheck.yml   # actionlint + pin checks (runs in the template repo itself)
├── .github/dependabot.yml                      # customer-controlled PRs to bump pinned digests
├── pqc-scanner.yml                             # allowRepos, platformUrl, pinned platform keys, defaults
└── README.md                                   # setup + "what this workflow can and cannot do"
```

`pqc-scanner.yml` (customer-edited):

```yaml
platformUrl: https://api.example.in
allowRepos: ["acme/*"]                # repos this scanner may scan
platformKeys: [ { kid: "k1", kty: OKP, crv: Ed25519, x: "…" } ]
maxParallel: 5
```

`pqc-scan.yml` (essential shape — implement exactly these safety properties):

```yaml
name: pqc-scan
run-name: pqc-${{ inputs.batch_id }}
on:
  workflow_dispatch:
    inputs:
      batch_id: { required: true, type: string }
      mode:     { required: false, type: choice, options: [scan, selftest], default: scan }
permissions:
  contents: read        # only this scanner repo (for pqc-scanner.yml)
  id-token: write       # GitHub OIDC for platform auth — no stored platform secret
jobs:
  plan:
    runs-on: ubuntu-latest
    outputs: { jobs: ${{ steps.plan.outputs.jobs }} }
    steps:
      - uses: actions/checkout@<pinned-sha>            # checks out ONLY the scanner repo
      - name: Validate input
        env: { BATCH: "${{ inputs.batch_id }}" }
        run: '[[ "$BATCH" =~ ^[0-9a-f-]{36}$ ]] || { echo "invalid batch id"; exit 1; }'
      - id: plan
        env: { BATCH: "${{ inputs.batch_id }}" }
        run: >
          docker run --rm -v "$PWD/pqc-scanner.yml:/cfg.yml:ro"
          -e ACTIONS_ID_TOKEN_REQUEST_URL -e ACTIONS_ID_TOKEN_REQUEST_TOKEN
          ghcr.io/<org>/pqc-agent@sha256:<digest> plan --config /cfg.yml --batch "$BATCH" >> "$GITHUB_OUTPUT"
  scan:
    needs: plan
    if: needs.plan.outputs.jobs != '[]'
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      max-parallel: 5
      matrix: { job: "${{ fromJSON(needs.plan.outputs.jobs) }}" }
    steps:
      - uses: actions/checkout@<pinned-sha>
      - id: reader
        uses: actions/create-github-app-token@<pinned-sha>   # CUSTOMER'S OWN read-only app
        with:
          app-id: ${{ secrets.PQC_READER_APP_ID }}
          private-key: ${{ secrets.PQC_READER_PRIVATE_KEY }}
          owner: ${{ github.repository_owner }}
      - name: Scan
        env: { JOB: "${{ matrix.job }}", PQC_SCM_TOKEN: "${{ steps.reader.outputs.token }}" }
        run: >
          docker run --rm --read-only --tmpfs /work:rw,size=4g
          -v "$PWD/pqc-scanner.yml:/cfg.yml:ro" -v "$PWD/pqc-audit:/audit"
          -e PQC_SCM_TOKEN -e ACTIONS_ID_TOKEN_REQUEST_URL -e ACTIONS_ID_TOKEN_REQUEST_TOKEN
          ghcr.io/<org>/pqc-agent@sha256:<digest> run-once --config /cfg.yml --job "$JOB"
      - if: always()
        uses: actions/upload-artifact@<pinned-sha>          # customer-owned record of exactly what was sent
        with: { name: "pqc-audit-${{ matrix.job }}", path: pqc-audit/, retention-days: 30 }
```

Rules: all actions pinned by SHA, agent image pinned by digest; inputs never interpolated inside `run:` (always via `env`); `selftest` mode follows the same path with a `SELFTEST` job.

**Customer's read-only app ("reader"):** the customer creates their own GitHub App with **Contents: Read, Metadata: Read**, installs it on the repos to be scanned, and stores its ID and private key as Actions secrets in the scanner repo. We never see it. README gives exact click-by-click steps. (A local helper using the GitHub manifest flow on the customer's machine is recorded as a later improvement in `OPEN_QUESTIONS.md`.)

### 4.5 Scanner repo registration & selftest

- UI wizard (built in WP-06) calls: `PUT /api/v1/integrations/github/scanner-repo {repositoryId}` — must be a repo from this installation; stored on the connection as `scanner_repo_id` + `scanner_workflow_path=.github/workflows/pqc-scan.yml`.
- `POST /api/v1/integrations/github/selftest` ⇒ creates a `SELFTEST` job for one chosen repo and dispatches with `mode=selftest`. `SELFTEST_PASSED` ⇒ connection `VERIFIED`; failure ⇒ `NEEDS_ATTENTION` with failure code and GitHub run link.

### 4.6 MODE_B executor

- `canRun`: repository's connection is `GITHUB_APP` and `VERIFIED`.
- Dispatch: group `QUEUED` jobs per connection into batches of ≤ 256 (GitHub matrix limit) ⇒ create `dispatch_batch` ⇒ `POST /repos/{owner}/{scanner}/actions/workflows/pqc-scan.yml/dispatches` `{ref: <scanner default branch>, inputs: {batch_id}}` ⇒ jobs `DISPATCHED`.
- Correlation: if the dispatch API response provides the run ID, store it; otherwise match the `workflow_run` webhook by `run-name == pqc-<batch_id>`.
- Tracking: `workflow_run.completed` with conclusion `failure|cancelled|timed_out` ⇒ remaining non-terminal jobs of that batch `FAILED/RUNNER_FAILED` with the run's `html_url` in `job_event`.
- Cancel: `POST /repos/{o}/{scanner}/actions/runs/{run_id}/cancel`.
- **Single code path** for dispatch: `ScannerDispatchClient.dispatch(connection, batch)` reads the scanner repo from the connection; no method accepts an arbitrary repo.

### 4.7 Webhooks — `POST /webhooks/github`

Verify `X-Hub-Signature-256` (HMAC-SHA256, constant-time compare) ⇒ else 401. Dedupe by `X-GitHub-Delivery` (7-day table). Persist and process asynchronously; respond within 1 s. Map installation ⇒ tenant (`TenantContext.runAs`). `installation.deleted|suspend` ⇒ connection `DISCONNECTED`; active jobs `FAILED/CONNECTION_LOST`; data retained.

### 4.8 `GitHubOidcAuthenticator`

- JWKS from `https://token.actions.githubusercontent.com/.well-known/jwks` (cached, refreshed on unknown `kid`); validate signature, `iss = https://token.actions.githubusercontent.com`, `aud = <configured platform audience>`, `exp/nbf/iat` (60 s skew).
- Map `repository_owner_id` ⇒ tenant connection (numeric IDs only, never names).
- **Agent endpoints (Mode B):** require `repository_id == scanner_repo_id`, `workflow_ref` starting with `<owner>/<scanner>/.github/workflows/pqc-scan.yml@`, `event_name == workflow_dispatch`, and the requested job's batch to be dispatched to this connection ⇒ principal scoped to that batch.
- **Ingestion (Mode A):** require `repository_id` to be a repo of the tenant; the envelope's repository must equal the token's repository (a repo can upload only its own results); `actor` claim ⇒ `triggered_by_display`.

## 5. Acceptance tests

| ID | Test |
|---|---|
| GH-01 | Install callback with valid state ⇒ connection created; invalid/expired state ⇒ 400; account already linked to another tenant ⇒ 409. |
| GH-02 | Inventory sync (WireMock GitHub API): pagination, archived flag, languages; rename via `repository.renamed` keeps `external_id`; removal via `installation_repositories.removed` marks repo detached. |
| GH-03 | **Permission guard:** at startup and nightly, `GET /app` permissions must not include `contents`, `pull_requests`, `checks`, `secrets`, `workflows`, `administration` ⇒ otherwise fail fast and alert. |
| GH-04 | Dispatch only to the scanner repo: ArchUnit (only `ScannerDispatchClient` calls the dispatch endpoint) + unit test that no API accepts a repo parameter. |
| GH-05 | Batching: 600 jobs ⇒ 3 dispatches (256/256/88) with valid `batch_id`; jobs `DISPATCHED`. |
| GH-06 | `workflow_run` failure/cancel ⇒ remaining jobs `RUNNER_FAILED` with run URL; correlation by run-name works when no run ID returned. |
| GH-07 | Cancel scan run ⇒ GitHub cancel API called with correct run ID. |
| GH-08 | Webhook: bad signature ⇒ 401; duplicate delivery ⇒ processed once; slow processing never delays the 2xx response. |
| GH-09 | OIDC agent auth: valid scanner-repo token ⇒ allowed; wrong `repository_id`, wrong `workflow_ref`, wrong `event_name`, wrong `aud`, expired ⇒ rejected; token from another tenant's org ⇒ 404 on job. |
| GH-10 | OIDC Mode A upload: dev repo can upload only its own results; mismatch ⇒ 403; actor recorded on the `CI_PUSH` run. |
| GH-11 | Uninstall/suspend ⇒ connection `DISCONNECTED`, active jobs `CONNECTION_LOST`, repos and issues retained. |
| GH-12 | Rate limit (primary and secondary) ⇒ backoff until reset; no job lost or double-dispatched. |
| GH-13 | Template self-check: `actionlint` clean; every `uses:` pinned to a 40-char SHA; image pinned by digest; no `${{ inputs.` inside any `run:`; `permissions` exactly `contents: read, id-token: write`. |
| GH-14 | Selftest: good reader secrets ⇒ `VERIFIED`; missing/invalid ⇒ `NEEDS_ATTENTION` with `CLONE_AUTH_FAILED` and run link. |
| GH-15 | **End-to-end (nightly, real test GitHub org):** install app ⇒ scanner repo from template ⇒ reader app secrets ⇒ selftest ⇒ scan 3 repos via API ⇒ 3 jobs `SUCCEEDED` ⇒ issues created ⇒ audit artifacts present in the Actions run. Record duration. |
| GH-16 | Tenant mapping from webhooks never crosses tenants (two installations, interleaved events). |

## 6. Done when

All GH-tests pass (GH-15 green on the nightly job); `pqc-scanner-template` published; `docs/trust/github-app.md` lists permissions, what each is used for, and what the app cannot do.
