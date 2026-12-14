# Step 1 deployment review

Use only project `v2-fin-observatory` (950587840944) in `northamerica-northeast1`. Its private state bucket is `tf-state-v2-fin-observatory`. The rehearsal in [infra #322](https://github.com/DevelopmentFinanceObservatory/infra/pull/322) has a separate state and runs the fixture journey. This proposal adds the application path for [APIs #806](https://github.com/DevelopmentFinanceObservatory/apis/pull/806). The shared dev and production apply workflows do not provision these roots.

## Plan record, 14 December 2026

| Root or phase                           | Evidence                   | Resources                                                             | Decision                                          |
| --------------------------------------- | -------------------------- | --------------------------------------------------------------------- | ------------------------------------------------- |
| [Deployment identity](deploy-identity/) | Live apply and repeat plan | 4 created, no drift                                                   | Complete. No project roles                        |
| [Foundation](foundation/)               | Live plan                  | 15 additions                                                          | Pending approval                                  |
| [Platform](platform/)                   | Live plan                  | 5 additions                                                           | Pending approval. SQL account lookup during apply |
| [Empty stores](dcp/)                    | Live plan                  | 27 additions                                                          | Pending approval. Includes Spanner and BigQuery   |
| [Data Commons serving](dcp/)            | Mock provider plan         | 34 total including stores                                             | Needs sanitized inputs, digest and v2 key         |
| [API and worker](apis/)                 | Mock provider plan         | 181 bootstrap or 176 with measurement settings, each from empty state | Needs actual private endpoint and secrets         |

The live plans proposed no changes or deletions. The mock counts describe separate configurations. Do not add them together or infer a transition plan from the difference. Review a new saved plan at each stage using actual predecessor outputs. Keep plan binaries out of Git. A plan against empty state cannot verify a quota, an IAM grant, an image or a database connection.

## Approval boundaries

Before granting the deployer registry or service access, queuing a deploy or applying any paid resources, record the exact protected v2 tip. Verify that CI passed on that commit and that it contains both [the Docker context exclusion and rebuild rule](https://github.com/DevelopmentFinanceObservatory/apis/pull/809) and [the mandatory probe and scoped measurement](https://github.com/DevelopmentFinanceObservatory/apis/pull/810). Bring #809 from dev through the regular update PR. Recheck the combined tip before the first deployment. Do not retry an obsolete run. The identity alone has no resource access.

1. Record the regional estimate, approved spending ceiling and dated shutdown window before the first paid apply. Serialize infrastructure updates with deployments. The graph and origin schedules can start approximately 5,040 and 672 jobs per week respectively. Review the billed footprint before applying the foundation or stores. The main standing costs are the 2-vCPU Cloud SQL instance with 7.5 GiB RAM, 1,000 Spanner processing units, the minimum Cloud Run instances and the network endpoints. BigQuery can scale to 100 slots. Storage, logs, network transfer, model calls and job execution add usage charges. Pausing schedules leaves standing costs.
2. After approval, follow the linked roots in order. Confirm the state prefix, the project number and the absence of cross-project principals. Confirm the SQL operator can impersonate the v2 database provisioner. Review the live plans again before each apply.
3. Data movement needs separate approval of the source, sanitized contents, retention period and disposal owner. Exclude sessions, tokens, private keys, caller records and credentials. Use only independently provisioned v2 secrets. Verify the approved data and import metadata before enabling serving. No copy job runs from these roots.
4. Review the API plan with real Private Service Connect outputs. Start with schedules paused and the memo off. Confirm both migrations, an authenticated API probe, worker operation, the served graph revision and the publication jobs. Re-run the protected deploy workflow for the current green branch tip after provisioning.
5. Review the measurement configuration separately. Compare the weekly sample with the memo off and on, record hits and misses per instance, release flips and lookup p95 below 20 ms. Complete the rollback drill through the shared deployment workflow. Disable the memo and pause schedules after measurement. Keep cleanup running while rows remain. Review shutdown and protected store retention separately.

The public API remains unchanged. This branch neither turns on production settings nor authorizes copying a production store.

## Evidence required before measurement

- Approve the replay corpus and provider egress separately. Use sanitized questions. The serialized answer can include the original question for seven days. Check access to backups, model traces, request logs and query results, including inherited permissions. Record expiry and disposal for each copy. Disable messaging and never use production credentials.
- Verify that the newest import succeeded, has no active lock and completed before every serving mixer revision. Verify the origin, graph and Search catalogues. Confirm authenticated probes succeed and anonymous invocations fail. Exercise a real queued worker operation. A warm API response alone tells us nothing about the worker.
- Confirm the isolated log link receives both event types. Record the exact revision and time boundaries for each comparison. Replay the same requests, recording answers, errors, client timings and model usage in both runs. A static snapshot alone cannot establish release behavior. Arrange a controlled same-content mixer change and a second approved changed input. Verify the same API process observes transitions. Record a gap if it does not.
- For rollback prepare a reviewed push restoring the prior application behavior with the switch off. Keep the deploy caller, migration files and ledger, answer-version guard and working offline memo checks. Prove the rollback tree with CI before the drill. Record both bank runs explicitly because CI skips the bank when the approved digest is absent. Drain enabled instances and empty the memo before removing its cleanup. Keep the schema for roll-forward. A v2 push uses strict migrations. It cannot use the manual omitted-migration exception available on dev and production.
