# Isolated API and worker

Follow the [approval boundaries](../README.md#approval-boundaries) before granting any resource access. Verify that the same green v2 commit includes both APIs #809 and #810 before the first deploy.

This root uses the shared API stack in `v2-fin-observatory`. The API requires authenticated invocation. Only the internal task queue invokes the worker. The API has one to five instances with one CPU and 4 GiB each. The worker has one to four with two CPUs and 6 GiB each. Even with publication paused, applying this plan incurs charges. Obtain approval before applying any paid resources or copying data.

## Prerequisites

Plan after the v2 foundation, platform and DCP roots. Pass the platform outputs `psc_service_attachment_uri` and `dns_name` as `TF_VAR_platform_psc_service_attachment_uri` and `TF_VAR_platform_dns_name`. Check the DCP service name, connection, database, users and bucket names against `env.auto.tfvars`. Use the isolated network and sanitized inputs only.

Supply fresh v2 credentials in Secret Manager. The API and search catalogue read `dfo-v2-apis-gemini-api-key`. The Jev binder reads `dfo-v2-typesafe-api-key`. Start `dfo-v2-apis-principals` with `{"invokers":{}}` unless a specific operator needs access. The deployer has an invoker grant on this service and permission to mint its own ID token for the candidate probe. The public website address uses a reserved invalid domain for rendered links. This plan has no public website or workshop backend.

## Review and activation

1. Run `terraform init -backend=false -lockfile=readonly`, `terraform validate` and `terraform test` for offline checks. The tests mock Google resources. They do not prove IAM access, publication, service startup or latency.
2. With authorized credentials, initialize the GCS backend and review `terraform plan` against the isolated project. The initial plan pauses publication and render-ahead, enables request metrics and keeps the answer memo off. The placeholder containers ignore the graph flags. The first deployment through the protected v2 branch must publish and verify the origin catalogue and graph release before either application starts. Verify an authenticated warm probe and check that both migration jobs passed. Confirm that the maintenance job has the deployed image before worker tests. Daily `sweep` and `age-operations` and the five-minute `sweep-export-claims` stay enabled throughout bootstrap, measurement and drain. Budget for those executions until shutdown.
3. Review `terraform plan -var-file=gate.tfvars` after publication and before the weekly sample. This starts the graph, origin and render-ahead schedules. Search catalogue builds follow graph publication. Use `-var=v2_answer_memo=false` after the file for the comparison with the same schedules. Require the deployed lookup p95, per-instance hit and miss counts, and release changes from `scripts/step_one_weekly.sql` in the APIs repository.
4. To end the sample, plan without the gate file. This pauses publication and render-ahead and disables the memo while preserving release access. Drain enabled revisions and verify scheduled cleanup continues until rows and claims are gone. Empty the memo before reverting to an image without cleanup. Keep the migration history intact.
