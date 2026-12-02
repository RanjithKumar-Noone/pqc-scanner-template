# Third-Party Components Policy

> **Applies to:** `pqc-collector` (collector + agent, open source, shipped into customer networks), `pqc-platform` (SaaS and future self-host package), `pqc-scanner-template`.
> **Status:** Approved — 7 Nov 2026. Owner: Ranjith (engineering). Red-tier exceptions need both founders **and** a written legal opinion.
> **Place a copy at `docs/THIRD_PARTY_POLICY.md` in every repo.** Claude Code must follow it for every new dependency, tool, data set or code snippet.

---

## 1. Why this exists

Our collector and agent run inside banks and fintechs, and their security and legal teams will review our dependency tree. Licences also change: MinIO (archived Feb 2026, AGPL), Semgrep (rules relicensed Dec 2024) and SonarSource analyzers (moved to SSALv1 Dec 2024) all relicensed within two years. So every third-party component sits behind our own interfaces and contracts, which keeps it replaceable.

---

## 2. Licence tiers

| Tier | Licences | Collector / agent (distributed, Apache-2.0) | Platform SaaS | Self-host package (distributed) | Tests / CI only (never shipped) |
|---|---|---|---|---|---|
| **Green** | Apache-2.0, MIT, BSD-2/3-Clause, ISC, Zlib, CC0, Bouncy Castle licence, PostgreSQL licence, Unicode | ✅ in-process | ✅ | ✅ | ✅ |
| **Amber** | LGPL-2.1/3.0 (unmodified, separate JAR, replaceable), MPL-2.0 (publish changes to MPL files), EPL-2.0, CDDL | ⚠ allowed with conditions; listed in NOTICE | ✅ | ⚠ same conditions | ✅ |
| **Separate program** | GPL tools run as **separate executables** inside a container image (e.g. `git`, OpenJDK with Classpath Exception, distro packages) | ✅ as aggregation; image documents where sources come from | ✅ | ✅ | ✅ |
| **Red** | GPL/AGPL **linked in-process**, AGPL services, SSPL, BUSL, Elastic, **SSALv1** (SonarSource), **MSAL** (Moderne), Commons Clause, Semgrep Rules License, CodeQL terms, any "non-commercial / no SaaS / no competing / no AI" clause, unknown or missing licence | ❌ never | ❌ never | ❌ never | ✅ only if not distributed and not used on customer data |

Rules:
1. Anything not clearly in a tier is **Red until reviewed**.
2. Data and text (rule knowledge, test cases, registries) follow their own licence: Green/Amber data may be reused **with attribution in `NOTICE`**; Red data must not be copied.
3. Snippets copied from the internet (Stack Overflow, blogs, AI output that reproduces third-party code) are not allowed in source. Write it yourself or use a Green library.

---

## 3. Integration patterns (safest first)

| # | Pattern | When | Requirements |
|---|---|---|---|
| P1 | **Data only** | Standards, registries, test cases, rule knowledge | Licence allows reuse; attribution in `NOTICE`; source URL + version recorded in the data file header |
| P2 | **In-process library** | Green (or Amber with conditions) | Pinned version + checksum; passes licence allowlist and vulnerability scan; behind our own interface where it does domain work |
| P3 | **External process via our contract** | Engines in other ecosystems (Node, Go, …) | Runs as a child process in the collector sandbox; output mapped to `RawFinding` (§5.4 of Phase 1 spec) — the engine never classifies, our core and catalog do; pinned version + sha256 of the binary/package; `--network none` proven by test; timeout and memory limit; version recorded in `findings.json` `scan.detectors[]`; its own precision/recall gate |
| P4 | **Bring-your-own engine** | Valuable tools we cannot ship (licence) | Customer installs it themselves; we ship only an adapter; disabled by default; documented licence notice; written legal opinion before release |

---

## 4. Decisions register

### 4.1 Approved

| Component | Licence | Tier | Pattern | Where | Notes |
|---|---|---|---|---|---|
| JavaParser + symbol solver | Apache-2.0 (dual LGPL/Apache — we use Apache) | Green | P2 | collector (Java detector) | Our Java detection engine (ADR-0001) |
| cyclonedx-core-java, CycloneDX schemas | Apache-2.0 | Green | P2 | collector, platform | CBOM model and validation |
| Jackson, picocli, JMustache, networknt json-schema-validator, nimbus-jose-jwt | Apache-2.0 / BSD | Green | P2 | collector, agent, platform | JSON, CLI, templates, schema validation, JWS/OIDC |
| BouncyCastle | Bouncy Castle (MIT-style) | Green | P2 | tests (fixtures), optional PEM parsing | |
| Spring Boot/Security/Session, Flyway, db-scheduler, springdoc | Apache-2.0 | Green | P2 | platform | |
| openhtmltopdf | LGPL-2.1+ | Amber | P2 (unmodified JAR) | platform (PDF) | Listed in NOTICE |
| React, React Router, TanStack Query, Tailwind, shadcn/ui, Recharts, MSW, openapi-typescript | MIT | Green | P2 | platform frontend | |
| Playwright, Testcontainers, WireMock, ArchUnit, JUnit, AssertJ | Apache-2.0 / MIT / EPL-2.0 | Green/Amber | tests | all repos | Test-only |
| axe-core | MPL-2.0 | Amber | tests | platform | Test-only |
| Keycloak | Apache-2.0 | Green | service | dev, optional self-host IdP | |
| **SeaweedFS** | Apache-2.0 | Green | service | local dev + tests (S3-compatible) | Replaces MinIO. Production uses managed S3-compatible storage |
| Gitea, GitLab CE, Squid, OWASP ZAP | MIT / MIT / GPL / Apache-2.0 | test-only | tests | collector, platform | Never shipped |
| git (in agent image), OpenJDK/Temurin JRE | GPL-2.0 / GPL-2.0+CPE | Separate program | image | agent, collector images | Aggregation; base-image source location documented |
| cosign, Syft, OSV-Scanner, actionlint, CycloneDX Maven plugin, `license-maven-plugin`, `license-checker` | Apache-2.0 / MIT | Green | CI | all repos | Supply-chain controls (§5) |
| actions/checkout, actions/create-github-app-token, actions/upload-artifact | MIT | Green | workflow (SHA-pinned) | scanner template | |
| IANA TLS parameter registries | Public registry | Data | P1 | `catalog/tls.yaml` | Cite registry + date |
| NIST FIPS 203/204/205, SP 800-131A, IR 8547 | US Government work | Data | P1 | catalog `sources:` | |
| Mozilla server-side TLS guidelines | Verify licence at adoption (MPL-2.0 expected) | Data | P1 | `catalog/tls.yaml` cross-check | Attribution in NOTICE |
| **IBM/PQCA cbomkit & sonar-cryptography — IBM-authored rule logic and test sources** | Apache-2.0 | Data | P1 | `catalog/java/apis.yaml` knowledge; `benchmark/fixtures/cbomkit-derived/` | Copy **only** files whose header is IBM/PQCA Apache-2.0; never anything from SonarSource; attribution in NOTICE |
| **cbomkit (full plugin) as a benchmark** | Bundles SSALv1 parts | Red → CI-only | internal CI lane | collector `benchmark/` | Run in CI on our own fixtures and public corpora only; never shipped, never on customer code |

### 4.2 Planned (approve at adoption, pattern fixed now)

| Component | Licence | Pattern | Purpose | Phase |
|---|---|---|---|---|
| cdxgen (OWASP) | Apache-2.0 | P3 | Node.js/TypeScript crypto inventory (`node:crypto`, WebCrypto, JWT) — candidate engine for language #2 | After Phase 1 |
| cbomkit-theia | Apache-2.0 (Go) | P3 | Container image / directory crypto assets | On demand |
| Syft | Apache-2.0 | P3 | npm/pip/Go package inventory | With language #2 |
| tree-sitter (+ Java bindings) | MIT | P2 | In-process parsing for future languages | Language #2/#3 |
| Opengrep | LGPL-2.1 | P3 with **our own rules only** | Pattern engine for future languages | Optional |
| OpenRewrite **core + Java bindings + Maven plugin** | Apache-2.0 | P2 | Engine for Phase 3 automated Java fix PRs with **our own recipes** | Phase 3 |

### 4.3 Rejected

| Component | Reason |
|---|---|
| sonar-java / sonar-python / sonar-go and anything bundling them at runtime (sonar-cryptography plugin JAR, cbomkit-lib as a dependency) | SSALv1: no products with substantially similar functionality to SonarQube, no external AI interacting with its output, derivative works must be SSAL. Conflicts with our Apache-2.0 collector, commercial platform and Phase 3 AI plans |
| Semgrep-maintained rules | Semgrep Rules License v1.0: internal, non-competing, non-SaaS only |
| CodeQL and tools built on it (e.g. cryptobom-forge) | CodeQL terms do not allow use on private commercial code without a paid GitHub licence |
| OpenRewrite MSAL / proprietary modules (JS/TS, Python, Go, C# bindings; Moderne-heavy recipe modules) | "May not be commercialized or provided to others as a managed service" |
| MinIO server | AGPL-3.0; binaries/images discontinued Oct 2025; repository archived Feb 2026 |
| testssl.sh cipher mapping data | GPL-2.0 data; build our mapping from IANA + OpenSSL docs instead |

---

## 5. Controls (enforced in CI)

| ID | Control | Implementation |
|---|---|---|
| C1 | Licence allowlist (Java) | `org.codehaus.mojo:license-maven-plugin` (`add-third-party`, `failOnBlacklist`) with the Green/Amber list; build fails on anything else |
| C2 | Licence allowlist (npm) | `license-checker --onlyAllow "<green+amber list>"` in frontend CI |
| C3 | Banned artifacts | Maven enforcer `bannedDependencies`: `org.sonarsource.*`, `com.sonarsource.*`, `org.openrewrite:*` modules under MSAL (explicit list), any `*:*:*-SNAPSHOT` in releases; image scan fails if a banned package is present |
| C4 | SBOM | CycloneDX SBOM for every JAR and image; attached to releases |
| C5 | Vulnerabilities | OSV-Scanner on SBOMs; no HIGH/CRITICAL at release (documented exceptions only) |
| C6 | Pinning | Exact versions + checksums (Maven `checksumPolicy=fail`, npm lockfile, actions by SHA, images by digest) |
| C7 | NOTICE | `NOTICE` generated from C1 output + manual data attributions; CI fails if out of date |
| C8 | External engines (P3) | Network-none test, timeout test, version recorded in `scan.detectors[]`, per-engine accuracy gate |
| C9 | Health | New dependency: maintained in last 6 months, has a security policy, OpenSSF Scorecard reviewed (prefer ≥ 6) |

---

## 6. Process

1. **Adding a dependency/tool/data set:** the PR description includes: name, version, licence (link), tier, pattern, why needed, alternatives considered, Scorecard result. Claude Code must fill this and stop for approval if the tier is not Green.
2. **Amber:** Ranjith approves. **Red:** not allowed; exception only with both founders + written legal opinion + ADR.
3. **Quarterly review** (Jan/Apr/Jul/Oct): re-check licences and maintenance of everything in §4; record changes in this file.
4. **Customer requests:** `NOTICE`, SBOM and this policy are shared with customer security reviews on request.
