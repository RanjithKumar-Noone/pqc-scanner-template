# Phase 2 — `pqc-platform` Overview, Principles & Handover Guide

> **Status:** Approved for build. Version 1.0 — 27 Oct 2026.
> **Always hand this file to Claude Code together with the work-package (WP) file being built.**
> Phase 1 references: `PHASE1_COLLECTOR_SPEC.md`, `PHASE1_TEST_PLAN.md` (contracts: `findings.json` schema, fingerprint v1, `RawFinding`).

---

## 0. How to use these files

1. Work packages are built **one at a time, in the order in §9**. Each WP is self-contained: goal, scope, out of scope, design, acceptance tests, done-when.
2. Suggested prompt for each handover:

   > Read `P2-00-OVERVIEW.md` and `P2-0X-<name>.md` fully before writing code. Implement **only** WP-0X. Follow every convention and trust principle in P2-00. Write the acceptance tests in WP-0X first, then the implementation. Stop when all WP-0X tests pass in CI. Record any deviation as an ADR in `docs/adr/` and anything unclear in `docs/OPEN_QUESTIONS.md` — do not silently invent scope.

3. Review the PR, merge, then hand over the next WP.
4. Test IDs (e.g. `IN-07`) must appear in test method names (`void IN07_idempotentUpload()`), so coverage is traceable.

---

## 1. Product context

Phase 1 delivered `pqc-collector`: an open-source, network-free scanner that runs inside the customer's environment and emits `findings.json` / CBOM. Phase 2 delivers the **control plane**: a multi-tenant platform where security leads, managers, executives and admins trigger scans, track every repository, assign and fix issues, see dashboards, and produce audit evidence — **without the platform ever reading, receiving or storing customer source code.**

Target customer: Indian mid-market fintech / NBFC / BFSI / SaaS exporters first; global enterprise later.

---

## 2. Trust principles (non-negotiable — apply to every WP)

| ID | Principle | Consequence for implementation |
|---|---|---|
| **T1** | No customer source code ever reaches the platform. | Ingestion rejects any payload containing `snippet` or unknown fields; free-text fields are length-capped. No code viewer — "View code" is a deep link opened in the user's own browser. |
| **T2** | The platform holds no credential able to read customer code. | Our GitHub App has **no Contents permission**. SCM tokens live only on the customer side (their GitHub secrets or their agent config). |
| **T3** | Code is read only in customer-controlled execution. | Mode A (their CI), Mode B (GitHub Actions in **their** org), Mode C (agent in **their** network). |
| **T4** | The collector never touches the network. Only `pqc-agent` talks to the platform. | `pqc-agent` is open source (same public repo as the collector) so customers can audit exactly what is sent. |
| **T5** | The agent never executes server-provided commands. | Fixed job types only; job specs are signed by the platform; customer-side repo allowlist and SCM host allowlist; payload filter in the agent. |
| **T6** | Every state change is attributable. | Append-only, hash-chained audit log; actor recorded for every mutation and every scan trigger. |
| **T7** | Data residency and isolation. | Hosted in an India region; tenant isolation enforced by Postgres row-level security (fail-closed). |

A change to any trust principle requires an ADR approved by both founders.

---

## 3. Architecture

```
 PLATFORM (pqc-platform, private) — control plane, never sees code
 ┌──────────────────────────────────────────────────────────────────────┐
 │ React SPA ──(BFF session)──► Spring Boot modular monolith            │
 │   identity · inventory · scanning · ingestion · issues ·             │
 │   integrations · reporting · notifications                           │
 │ Postgres 16 (RLS) · S3-compatible object store · db-scheduler        │
 └───────▲──────────────────────────────▲───────────────────────────────┘
         │ /ingest/v1 (findings only)   │ /agent/v1 (signed job specs, events, results)
         │                              │
 CUSTOMER SIDE — code stays here        │
 ┌──────────────────────────────────────┴───────────────────────────────┐
 │ Mode A  CI-embedded: collector + `pqc-agent upload`                  │
 │ Mode B  Central scanner repo in their GitHub org (from our template) │
 │         → GitHub Actions runs `pqc-agent run-once` per repo          │
 │ Mode C  Long-running `pqc-agent run` in their network (WP-09)        │
 └──────────────────────────────────────────────────────────────────────┘
```

**One agent, one protocol.** Mode B is the agent in run-once mode inside GitHub Actions; Mode C is the same agent running continuously. Job model, protocol, signing, filtering and upload are built once (WP-03/04) and reused.

---

## 4. Repositories and layout

| Repo | Visibility | Contents |
|---|---|---|
| `pqc-platform` | Private | Backend, frontend, deployment, docs |
| `pqc-collector` (Phase 1) | Public, Apache-2.0 | + new modules `agent-protocol/` (WP-03) and `pqc-agent/` (WP-04, WP-09) |
| `pqc-scanner-template` | Public template | Mode B workflow + config (WP-05) |

```
pqc-platform/
├── backend/                         # Java 21, Spring Boot 3.x, Maven
│   └── src/main/java/io/pqcready/platform/
│       ├── shared/                  # tenancy, security, audit, errors, ids, clock, blob store
│       ├── identity/                # orgs, users, memberships, invitations, roles
│       ├── inventory/               # applications, repositories, scm connections, teams
│       ├── scanning/                # scan runs, jobs, schedules, executors, agent protocol API
│       ├── ingestion/               # results intake, validation, storage
│       ├── issues/                  # issues, occurrences, reconciliation, exceptions, SLA, comments
│       ├── integrations/            # github app, github issues, (jira later)
│       ├── reporting/               # metric snapshots, dashboards, evidence packs
│       └── notifications/           # email, in-app
├── frontend/                        # React 18 + Vite + TypeScript
├── deploy/                          # docker-compose (local), helm + terraform (WP-10)
└── docs/                            # adr/, OPEN_QUESTIONS.md, METRICS.md, trust/, api/openapi.json
```

**Module rules (enforced by ArchUnit in WP-01):** each module exposes a public `api` package (service interfaces + DTOs); other modules may only use that package. No module touches another module's entities or repositories. Cross-module reactions use in-process domain events.

---

## 5. Technology baseline

| Concern | Choice |
|---|---|
| Backend | Java 21, Spring Boot 3.x (latest GA at WP-01 start), Spring Security, Spring Data JPA, Flyway (`ddl-auto: validate`), Postgres 16 |
| Background work | `db-scheduler` (Postgres-backed; clustered-safe) for recurring and one-off tasks |
| Object storage | S3-compatible via a `BlobStore` interface — **SeaweedFS** (Apache-2.0) locally and in tests; managed S3-compatible storage in production; customer-provided S3-compatible storage when self-hosted. **MinIO is not used** (AGPL; repository archived Feb 2026) |
| Shared logic with Phase 1 | Depend on the `collector-core` artifact for the findings schema, catalog and **risk scoring formula** — never re-implement formulas |
| Agent contract | `agent-protocol` artifact (DTOs + JSON Schemas) shared by platform and agent |
| API | REST/JSON; `/api/v1` (UI), `/ingest/v1` (uploads), `/agent/v1` (agents), `/webhooks/*`; errors as RFC 9457 `application/problem+json`; cursor pagination |
| API contract | springdoc-generated OpenAPI committed as `docs/api/openapi.json`; CI fails on drift; frontend client generated from it (`openapi-typescript`) |
| Auth (users) | OIDC login (Keycloak in dev; Google Workspace and Microsoft Entra ID in prod); **BFF pattern**: server-side session (Spring Session JDBC), `HttpOnly; Secure; SameSite=Lax` cookie, CSRF protection; no tokens in browser storage |
| Frontend | React 18, Vite, TypeScript strict, React Router, TanStack Query, Tailwind + shadcn/ui, Recharts, MSW (mocks), Playwright (e2e), axe (accessibility) |
| Tests | JUnit 5, AssertJ, Testcontainers (Postgres, SeaweedFS, Keycloak, Gitea, GitLab where needed), WireMock (GitHub API), ArchUnit |
| Third-party policy | Every library, tool and data set follows `THIRD_PARTY_POLICY.md` (Green/Amber tiers only; no AGPL, SSAL, MSAL, Semgrep rules or CodeQL anywhere in the platform). Enforced by WP-01 tests F-19/F-20 |
| Hosting | Containers + managed Postgres + S3-compatible storage in an India region. Stay cloud-neutral (no proprietary services) so self-hosting stays possible. |

---

## 6. Shared conventions

- **IDs:** UUIDv7. **Time:** UTC `TIMESTAMPTZ`; inject `java.time.Clock` everywhere (tests use a fixed clock). Default display timezone `Asia/Kolkata`, per-tenant configurable.
- **Tenancy:** every tenant-owned table has `tenant_id`, `created_at`, `updated_at`, and an RLS policy (WP-01).
- **Audit:** every mutating service method writes an `AuditEvent` in the same transaction.
- **Logging:** structured JSON, includes `requestId` and `tenantId`; never logs request/response bodies, tokens, or uploaded payloads.
- **Size caps:** every free-text field has a documented maximum length enforced server-side.
- **Migrations:** expand/contract (backward-compatible) so rolling deploys work.
- **Commits:** conventional commits; ADRs for non-trivial decisions.
- **Dependencies:** any new library/tool/data set needs the `THIRD_PARTY_POLICY.md` §6 PR checklist; non-Green tiers stop for approval.
- **UI work (WP-06/07/08):** follows the UX principles in §13.
- **Global definition of done (every WP):** WP tests pass in CI; OpenAPI snapshot updated; Flyway migration added if schema changed; RBAC enforced and tested; mutations audited; docs updated; no TODO without an `OPEN_QUESTIONS.md` entry.

---

## 7. Roles and permissions (baseline — used by all WPs)

Roles are per organisation membership. `ENG_MANAGER` and `DEVELOPER` can be **scoped** to a set of Applications; unscoped means whole org.

| Permission | ORG_ADMIN | SECURITY_LEAD | ENG_MANAGER | DEVELOPER | EXECUTIVE | AUDITOR |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| `org.manage`, `members.manage` | ✓ | | | | | |
| `integrations.manage`, `agents.manage` | ✓ | ✓ | | | | |
| `applications.manage` | ✓ | ✓ | scoped | | | |
| `scans.trigger` | ✓ | ✓ | scoped | | | |
| `scans.schedule`, `policies.manage` | ✓ | ✓ | | | | |
| `scans.view`, `issues.view` | ✓ | ✓ | scoped | scoped | ✓ | ✓ |
| `issues.update` (status, assign, comment) | ✓ | ✓ | scoped | scoped | | |
| `exceptions.request` | ✓ | ✓ | scoped | scoped | | |
| `exceptions.approve` | ✓ | ✓ | | | | |
| `dashboards.view` | ✓ | ✓ | scoped | | ✓ | ✓ |
| `evidence.generate` | ✓ | ✓ | | | | ✓ |
| `audit.view` | ✓ | ✓ | | | | ✓ |

---

## 8. Glossary

| Term | Meaning |
|---|---|
| Organization | A tenant (customer company). |
| Application | A business service grouping repositories; carries owner team and risk context. |
| Repository | A source repo known from inventory (metadata only). |
| SCM connection | How the platform knows a set of repos: `GITHUB_APP` (Mode B) or `AGENT_MANAGED` (Mode C). |
| ScanRun | What someone asked for ("scan payments-* repos"), with trigger type and actor. |
| Job | One repository scanned once by one executor; has attempts and leases. |
| Result | One uploaded `findings.json` for a repo at a commit. |
| Occurrence | A finding at a location within one Result. |
| Issue | A problem that persists across scans, keyed by `(repository, fingerprint)`. |
| Exception | Approved accepted risk with expiry. |
| Executor | `MODE_A_CI`, `MODE_B` (GitHub Actions), `MODE_C` (agent). |

---

## 9. Work packages and order

| WP | Title | Repo(s) | Depends on | Size |
|---|---|---|---|---|
| **01** | Platform foundation | platform | — | L |
| **02** | Domain model & findings ingestion | platform | 01 | L |
| **03** | Scan orchestration & agent protocol (server) | platform + collector (`agent-protocol`) | 02 | M |
| **04** | Agent runtime: run-once, plan, upload | collector (`pqc-agent`) | 03 | M |
| **05** | GitHub integration & Mode B | platform + `pqc-scanner-template` | 03, 04 | L |
| **06** | Scans & inventory UI | platform | 05 | M |
| **07** | Issue management (triage, assignment, SLA, exceptions, GitHub Issues) | platform | 02, 06 | L |
| **08** | Dashboards, digests & evidence packs (design-first, usability-tested) | platform (+ small agent command) | 07 | L |
| **09** | Mode C long-running agent | collector + platform | 05 | L — start when a design partner needs it |
| **10** | Production hardening & release | platform | 08 | M |

**Design-partner beta** = WP-01…08 + WP-10. WP-09 is pulled in when the first customer needs on-prem SCM or strict network isolation.

---

## 10. Default decisions (founders may override via ADR)

| ID | Decision |
|---|---|
| D1 | Code snippets are **never** accepted by the platform. |
| D2 | Mode B first; Mode C (WP-09) later. |
| D3 | GitHub Issues is the first ticket integration; Jira later via the same adapter interface. |
| D4 | The platform is designed self-host-capable (no cloud lock-in); a self-host package is produced only when the first enterprise deal needs it. |
| D5 | Mode B supports github.com only; GitHub Enterprise Server, GitLab, Bitbucket come via Mode C. |
| D6 | Only default-branch scans change issue status. |
| D7 | Notifications: email + in-app in v1; Slack/Teams later. |

---

## 11. Prerequisite change to Phase 1 (`findings.json` 1.1, additive)

WP-02 needs the collector to report what was actually scanned, so "not found" can be safely interpreted as "fixed". Add to the `scan` block of `findings.json` (schema bump to `1.1`, additive only):

```json
"scan": {
  "...": "existing fields",
  "detectors": [ { "id": "java-ast", "version": "0.1.0", "module": "collector-detector-java" } ],
  "configHash": "sha256 of the effective .pqc.yml after defaults",
  "scope": { "include": ["..."], "exclude": ["..."], "includeTests": false }
}
```

This change is already applied in the updated `PHASE1_COLLECTOR_SPEC.md` (§5.2).

---

## 12. Global non-functional targets (beta)

| Area | Target |
|---|---|
| UI list APIs | p95 < 300 ms at 50k issues / 2k repos per tenant |
| Ingestion | 5k findings processed < 10 s |
| Dashboards | p95 < 500 ms |
| Tenant isolation | Fail-closed RLS; tested in every WP that adds tables |
| Availability | Best-effort for beta; RPO 15 min / RTO 4 h (WP-10) |
| Accessibility | No serious axe violations; keyboard navigable; WCAG 2.2 AA for dashboards |

---

## 13. UX principles (apply to every screen; dashboards add more in WP-08 §4.1)

| ID | Principle | What it means in practice |
|---|---|---|
| UX-1 | **Plain language first** | Words a non-technical manager understands ("Can be broken by future quantum computers"), with the technical term second ("quantum-vulnerable"). Acronyms expanded on first use; every technical term has a tooltip from one shared glossary (`frontend/src/glossary.ts`). |
| UX-2 | **One primary question per page** | Each page states the question it answers in its subtitle (e.g. "Which repositories need attention?"). |
| UX-3 | **Every number is clickable** | Clicking a count opens the filtered list that adds up to exactly that number. |
| UX-4 | **Status never by colour alone** | Icon + word + colour (On track / At risk / Off track). Colour-blind-safe palette. |
| UX-5 | **Show freshness and completeness** | Pages with metrics show "Data as of …" and coverage ("based on 142 of 180 repositories"). |
| UX-6 | **Guide the next action** | Empty and error states say what to do next and offer the button to do it. |
| UX-7 | **Consistent controls** | Scope (Organisation / Application / Team) and period selectors in the same place on every page; remembered per user. |
| UX-8 | **Fast and calm** | Skeleton loaders, no layout shift, pages usable in < 2.5 s; no auto-playing animation. |
| UX-9 | **Local conventions** | Dates as `07 Nov 2026`, tenant timezone (default Asia/Kolkata), `en-IN` number formatting. |
| UX-10 | **Accessible by default** | Keyboard reachable, screen-reader labels, every chart has "View as table". Light and dark themes. |

