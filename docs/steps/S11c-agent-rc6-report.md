# S11c-agent-rc6 — pin pqc-agent 0.2.0-rc.6 — completion report

- Spec: `docs/specs/P2-05-GITHUB-AND-MODE-B.md` §4.4 (agent image pinned by `@sha256:` digest); README "Updating
  pins". Requested by the owner after pqc-collector v0.2.0-rc.6 (4 Dec 2026). Branch `fix/agent-0.2.0-rc.6` from
  `master` 986ee45.
- Test IDs: GH-13 self-check and its tests (no new IDs; no rule change).
- CI run: see the PR checks. Self-check: see below.

## What changed
- Both jobs of `.github/workflows/pqc-scan.yml` pin
  `ghcr.io/ranjithkumar-noone/pqc-agent@sha256:f85d6f91e0c8cc6c01d623b0ed7e5f5adfb92422365a14c790aa74ba1bd65847`
  (tag `0.2.0-rc.6`, cosign keyless signed + SBOM attested by pqc-collector release run 47344713959; verified with
  `docker buildx imagetools inspect ghcr.io/ranjithkumar-noone/pqc-agent:0.2.0-rc.6`). Version comments and README
  updated.
- Why (OQ-17): rc.5 ran git's askpass script from the `noexec` `/work` tmpfs, so every private repository failed
  with `CLONE_AUTH_FAILED` (S11c manual run 3). rc.6 runs a read-only helper from the image root. The template's
  `docker run --read-only --tmpfs /work:rw,size=4g` line, permissions, pins policy and self-check allowlist are
  unchanged.

## Deviations from spec
- None. §4.4 safety properties unchanged.

## New open questions
- OQ-17 (resolved here).

## Known limitations / deferred
- The image is still private (pqc-collector OQ 67): the registry login steps stay.
- Behaviour on a real run is confirmed by the next S11c manual run (pqc-platform).

## How to demo it
```sh
scripts/template-selfcheck.sh .github/workflows
docker buildx imagetools inspect ghcr.io/ranjithkumar-noone/pqc-agent:0.2.0-rc.6   # Digest: sha256:f85d6f91…
```
