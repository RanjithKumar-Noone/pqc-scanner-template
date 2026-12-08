# pqc-scanner-template

The template for your **PQC scanner repo** (the PQC platform's "Mode B").

You create one private repo in your GitHub organisation from this template. When someone triggers a scan in the PQC platform, the platform starts the `pqc-scan` workflow in **your** repo. The workflow runs on GitHub Actions runners in **your** organisation. It clones each repo with a read-only GitHub App that **you** create and only you hold. It runs the open-source `pqc-agent` and collector on that code, then uploads the findings to the platform. The findings hold no code.

**The PQC platform never receives your source code and holds no credential that can read it.** The PQC GitHub App has no *Contents* permission, so it cannot read code. The only thing it can do here is start this one workflow.

---

## What is in this repo

| File | Purpose |
|---|---|
| `.github/workflows/pqc-scan.yml` | The scanner workflow, started by the platform through `workflow_dispatch` |
| `pqc-scanner.yml` | Your configuration: platform URL, which repos may be scanned, the platform's signing keys |
| `.github/workflows/template-selfcheck.yml` | Checks that the workflow keeps its safety properties (below). Read-only. You may delete it, but it is a cheap guard for your own edits |
| `.github/dependabot.yml` | Opens PRs in your repo that bump the pinned actions. You decide whether to merge them |

---

## Set-up (about 15 minutes)

### 1. Create your scanner repo
1. On this template's GitHub page, click **Use this template → Create a new repository**.
2. **Owner:** your organisation. **Name:** e.g. `pqc-scanner`. **Visibility:** Private.
3. Click **Create repository**.

Creating the repo is the first commit to `pqc-scan.yml`. That commit only registers the workflow with GitHub so the platform can start it; no job runs on it.

### 2. Edit `pqc-scanner.yml`
- `platformUrl`: the URL shown in the platform under **Integrations → GitHub**.
- `allowRepos`: the repos this scanner may scan, e.g. `["your-org/*"]` or a list of specific repos. The agent **refuses** any job outside this list, even when the platform asks for it.
- `platformKeys`: paste the public keys shown in the platform (they come from `/agent/v1/keys`). The agent runs only job specs signed with one of these keys.
- `maxParallel`: how many repos are scanned at once. If you change it, also change `max-parallel` in `.github/workflows/pqc-scan.yml` to the same value.
- `scm.allowedHosts`: the git hosts the agent may clone from, `["github.com"]` for GitHub.com. The agent refuses a job whose repo is on any other host, so your reader app token is never sent elsewhere. With no host listed, every job fails with `CLONE_HOST_NOT_ALLOWED`.
- `audit.dir`: leave it at `/audit`. That is where the workflow mounts the `pqc-audit/` folder it uploads as your record; the agent refuses to start a scan if it cannot write there.

### 3. Create your read-only "reader" GitHub App
This app is yours: the PQC platform never sees it.

1. Go to **Organisation settings → Developer settings → GitHub Apps → New GitHub App**.
2. **GitHub App name:** e.g. `your-org-pqc-reader`. **Homepage URL:** your org URL.
3. **Webhook:** untick **Active**.
4. **Repository permissions:**
   - **Contents: Read-only**
   - **Metadata: Read-only** (this one is mandatory)
   - Leave every other permission at **No access**.
5. **Where can this GitHub App be installed?** Choose **Only on this account**.
6. Click **Create GitHub App**. Note the **App ID** shown at the top of the page.
7. Under **Private keys**, click **Generate a private key**. A `.pem` file downloads.
8. In the left menu, click **Install App → Install** next to your organisation. Choose **Only select repositories** and pick the repos to be scanned (or **All repositories**).

### 4. Add the reader app as secrets in the scanner repo
In your scanner repo, open **Settings → Secrets and variables → Actions → New repository secret** and add:
- `PQC_READER_APP_ID`: the App ID from step 3.6.
- `PQC_READER_PRIVATE_KEY`: the full contents of the `.pem` file from step 3.7.

Then delete the `.pem` file from your computer.

### 4b. Registry secrets (only while the agent image is private)
The workflow runs the agent image `ghcr.io/ranjithkumar-noone/pqc-agent` (version 0.2.0-rc.6, pinned by digest). While that image is **private**, GitHub's container registry (GHCR) only serves it to a logged-in account that has been given read access to it. Each job therefore has a **Registry login** step before the agent runs, and a **Registry logout** step at the end that always runs.

Add two more repository secrets:
- `PQC_REGISTRY_USER`: the GitHub username that owns the token below.
- `PQC_REGISTRY_TOKEN`: a **classic** personal access token of that account with the **`read:packages` scope only**. Tick no other scope: this token can then only download packages, and cannot read code or change anything. If your organisation uses SAML single sign-on, authorise the token for it.

You get the account and its read access from the PQC team; it is not your reader app. The token is passed to `docker login` only through standard input, never on the command line or in the log, and the logout step removes it from the runner when the job ends.

**When the image is public, you need neither secret.** Leave them unset: the login step prints `PQC_REGISTRY_TOKEN not set: pulling the agent image anonymously` and does nothing. You may then also delete the Registry login and Registry logout steps, but only both together in a job (see below).

### 5. Register the scanner repo and run the selftest
In the platform, open **Integrations → GitHub**. Choose your scanner repo and click **Run selftest**. The platform starts `pqc-scan` with `mode=selftest`. When the selftest passes, the connection shows **Verified**. If it fails, the platform shows the reason (for example `CLONE_AUTH_FAILED`, meaning the reader app is missing or not installed on that repo) and links to the Actions run.

---

## What this workflow can and cannot do

**It can:**
- Read this scanner repo, which holds only `pqc-scanner.yml` (`contents: read`).
- Get a short-lived GitHub OIDC token (`id-token: write`). The platform uses it to confirm that the call comes from *this* workflow in *this* repo, so no platform secret is stored here.
- Use **your** reader app to clone the repos listed in `allowRepos`, read-only, inside a read-only container. The code stays on the runner and is deleted with it.
- Upload findings to the platform: algorithm, file path, line and remediation, **never code**.

**It cannot:**
- Write to any repository, open pull requests, or change settings, secrets or workflows. The workflow token has no such permission, and the reader app is read-only.
- Run commands chosen by the platform. The agent runs only fixed job types, verifies the platform's signature on every job, and enforces your `allowRepos`.
- Scan a repo your reader app is not installed on.

**Your record of what was sent:** each scan job uploads an Actions artifact, `pqc-audit-<job>`, kept for 30 days. It is the exact payload sent to the platform, with its sha256 hash. You can compare that hash with what the platform stored.

---

## Safety properties (checked by `template-selfcheck`)

**`pqc-scan.yml` is checked against an allowlist.** It may contain only its fixed shape. That means only the top-level keys, the two jobs `plan` and `scan`, and exactly these steps (one of each), in this order:
- `plan` job: checkout, Validate input, Registry login, plan, Registry logout
- `scan` job: checkout, reader token, Registry login, run-once, audit upload, Registry logout

Each job has exactly one checkout, and it is the first step. The Registry login and logout steps are optional, but come as a pair: at most one of each per job, the login before the job's `docker run`, the logout (with `if: always()`) as the job's last step. Their scripts and `env:` must be exactly as in the template. Each step may have only its own keys, `with:` and `env:` entries. Anything else fails the check, however it is written, including an extra step, an extra `env:` variable, a `shell:` override, or a `git clone`.

The two `docker run` scripts must match their templates exactly. Only these may differ:
- the image (pinned by digest, the same image in both)
- the `--tmpfs` size of the `run-once` container

The `run-once` script starts with `mkdir -m 0777 pqc-audit &&`: the agent runs as an unprivileged user (uid 10001) and must be able to write the audit record into the mounted folder.
- an optional `--platform <os/arch>` straight after `--rm`

| Check | Why |
|---|---|
| `actionlint` (with shellcheck) passes | The workflow is valid and its scripts are sound |
| Every `uses:` is pinned to a full 40-character commit SHA | A moved tag cannot change what runs |
| Every container image is pinned by `@sha256:` digest. Outside the two `docker run` templates and the registry login/logout steps, no `run:` script in any workflow may call `docker`, `podman`, `nerdctl` or `buildah` | The exact image you reviewed is the one that runs |
| The registry login step is exactly the template: the token only through `env:` from the two secrets and `--password-stdin`, only to `ghcr.io`; the logout always runs last | The pull credential is never on a command line or in the log, and does not outlive the job |
| No `${{ … }}` in any `run:` script, `with: script:`, or `with:` of a `docker://` step; inputs reach the shell only through the fixed `env:` entries | Prevents script injection through workflow inputs |
| `permissions` is exactly `contents: read` and `id-token: write`, with no job-level permissions | Least privilege |
| `on:` is `workflow_dispatch`, plus only the registration `push` (exactly `branches: [main, master]`, `paths: [.github/workflows/pqc-scan.yml]`) | GitHub can only dispatch a workflow that a commit has touched; the push run exists only to register it. Nothing else (pull requests, schedules, other pushes) starts the workflow |
| Every job has exactly `if: github.event_name == 'workflow_dispatch'` (the `scan` job: `… && needs.plan.outputs.jobs != '[]'`) | A push run starts no job: no runner, no secrets, no image pull. Only the platform's dispatch (or you, by hand) starts a scan |
| `actions/checkout` sets nothing except `persist-credentials: false`, and runs once per job, as its first step | Only this scanner repo is checked out; scanned code is cloned only by the agent with your reader app. A later checkout would clean the workspace and could delete the audit record before it is uploaded |
| The `run-once` container is exactly the read-only, tmpfs template | Scanned code runs in a locked-down, throwaway container |
| The audit upload runs after `run-once` with exactly `if: always()`, `path: pqc-audit/` and `retention-days` of at least 30 | You always keep a record of exactly what was sent |

**Edits that are allowed** (the self-check still passes):

| Where | You may change |
|---|---|
| Top level | `name`, `run-name`, `concurrency`, and the `workflow_dispatch` inputs (not checked: the platform only sends `batch_id`, and the Validate input step still rejects anything that is not a UUID). You may delete the registration `push` trigger, once GitHub has registered the workflow |
| Each job (`plan`, `scan`) | `name`, `runs-on` (e.g. self-hosted runners), `timeout-minutes`, `strategy` (e.g. `max-parallel`, `fail-fast`), `needs`, `outputs` (not checked beyond the key; the scan job needs `needs: plan` and the plan job's `jobs` output to work) |
| Registry login + logout | delete both together in a job (public image) |
| Any step | `name` (keep the `id`s: the plan step needs `id: plan` — checked — and the run-once step reads the token from `id: reader`) |
| Reader token step | `with:` `app-id`, `private-key`, `owner`, `repositories` (e.g. to restrict the token to some repos) |
| Audit upload step | `with:` `name`, and `retention-days` (30 or more) |
| The two `docker run` scripts | the image tag/digest (the same in both), the `run-once` tmpfs size, and an optional `--platform <os/arch>` straight after `--rm` |

Everything else is rejected. That includes:
- `env:`, `defaults:`, `container:`, `services:` or `concurrency:` on a job, or any change to a job's `if:`
- any other trigger, or another branch or path on the registration `push`
- `timeout-minutes`, `continue-on-error`, `shell` or `if` on a step (except `if: always()` on the audit upload and the registry logout)
- a registry login action such as `docker/login-action`, or any change to the login/logout scripts
- any other `with:` entry, such as `if-no-files-found`
- any other `docker run` option, such as `--memory`

A change like that means changing the template itself, including the allowlist in `scripts/template-selfcheck.sh`.

> `--network none` is not an option for the scan container: the agent needs the network to clone your repos with the reader token and to upload findings. The collector itself never uses the network (trust principle T4); that is guaranteed by the agent, not by this workflow.

The checks parse the workflows as YAML (with [yq](https://github.com/mikefarah/yq), run from a digest-pinned image), so they see the workflow the same way GitHub does. To run them locally you need Docker (Linux, macOS, or Git Bash on Windows). If you have `yq` v4 installed you can use it instead with `PQC_YQ=yq`.

```bash
bash scripts/template-selfcheck.sh .github/workflows
bash scripts/tests/run.sh
```

## Updating pins
- **Actions:** merge the Dependabot PRs after review. The self-check confirms that pins stay full SHAs.
- **Agent image:** Dependabot cannot see the digest inside `docker run`. When a new `pqc-agent` release is announced, replace the `@sha256:…` digest in **both** places in `pqc-scan.yml` with the digest from the release notes (and the version in the comment above each), then verify it with `docker buildx imagetools inspect ghcr.io/ranjithkumar-noone/pqc-agent:<version>`. While the image is private, run `docker login ghcr.io` with a `read:packages` token first.
