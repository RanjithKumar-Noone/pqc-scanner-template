# Open questions — pqc-scanner-template

| # | Raised | Question | Proposed answer | Status |
|---|---|---|---|---|
| OQ-1 | S11b | The `pqc-agent` image digest was not available when S11b was built. `pqc-scan.yml` uses `ghcr.io/pqcready-dev/pqc-agent@sha256:000…0`, which passes the GH-13 format check (with a warning) but cannot run. | Replace it with the digest published in S10, before S11c and before making the template public. | Open — blocks S11c |
| OQ-2 | S11b | The `pqc-agent` org and image name are taken from the runbook's placeholder org `pqcready-dev`. | Confirm the final GHCR org/name. | Open |
| OQ-3 | S11b | Shape of `matrix.job`: the artifact name `pqc-audit-${{ matrix.job }}` assumes `plan` emits a JSON array of job-ID strings (P2-04 is not in this repo). | Confirm against P2-04. If the jobs are objects, use `${{ strategy.job-index }}` in the artifact name. | Open |
| OQ-4 | S11b | `maxParallel` in `pqc-scanner.yml` and `max-parallel: 5` in the workflow must be kept equal by hand. | `pqc-agent plan` could also print `maxParallel=<n>` to `$GITHUB_OUTPUT`, and the workflow would use `max-parallel: ${{ fromJSON(needs.plan.outputs.maxParallel) }}` (an agent-protocol change in pqc-collector). | Deferred |
| OQ-5 | S11b | Dependabot cannot bump the image digest inside a `docker run` line. | Manual bump, documented in the README. Alternatively, a small pin file plus a self-check rule that the workflow matches it. | Deferred |
| OQ-6 | S11b (P2-05 §4.4) | A helper on the customer's machine that creates the reader app through the GitHub manifest flow. | Later improvement. | Deferred |
| OQ-7 | S11b | Licence for the public template repo (the spec does not say). | Apache-2.0, matching pqc-collector. | Open |
| OQ-8 | S11b | `persist-credentials: false` was added to both `actions/checkout` steps (hardening; not in the §4.4 shape). | Keep. | Needs approval |
