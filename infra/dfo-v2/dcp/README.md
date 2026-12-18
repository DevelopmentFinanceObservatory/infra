# Data Commons and application stores for the v2 gate

This root uses the v2 project and its own state. The shared DFO files define the two SQL databases, their migrators, garbage collection access and the private buckets. The Spanner and serving modules come from the same upstream DCP v1.1.7 commit as the other environments. Using these modules directly leaves out ingestion jobs, the prototype, Maps and the auth module that stores key material in Terraform state.

## Review before spending

Run `terraform init -backend=false -lockfile=readonly`, `terraform validate` and `terraform test` from this directory. The tests plan with mocked Google providers. With empty state, the default first phase plans 27 additions and the full configuration plans 34 in total. Replay alone plans 15 additions. No mock plan checks live IAM, quota, regional availability, image compatibility or the contents of a snapshot.

Before a live plan, use the v2 state backend and confirm the foundation and platform roots have completed. Only the two SQL provision scripts use the v2 applier identity. Review the saved plan and obtain spend approval before applying anything. In the default configuration, Spanner Enterprise runs at 1,000 processing units, and the BigQuery reservation has zero baseline slots and can scale to 100. The serving phase adds one to two Cloud Run instances at 4 CPUs and 16 GB each.

## Replay with an approved read-only dev mixer

Start with empty v2 DCP state. Supply `-var-file=replay.tfvars` on every plan and leave `serving` unset. This sets `application_stores_only = true`. Terraform rejects a serving configuration in this mode. Omitting the file on a later plan would add the dedicated backend. Enabling it against an existing dedicated backend would propose removals. Stop if the plan includes any deletion or replacement.

The two databases and migrators use the v2 platform instance. The working and pinned dataset buckets and garbage collection permissions stay in v2. This root skips the DCP APIs, Spanner, BigQuery connection and reservation, ingestion artifacts bucket, mixer and DC key. It grants no access to dev and copies no data. Arrange approved mixer access and copies of published artifacts separately before exercising the API. Skip the dedicated backend steps below for replay.

## Dedicated backend after approval

1. Leave `serving` unset for the first plan. This creates empty stores and the empty `dfo-v2-dc-api-key` secret. The migrators use fresh generated passwords through write-only fields.
2. Obtain separate data approval before loading a sanitized snapshot into the empty Spanner database. Include the DCP schema and the corresponding import record in `IngestionHistory`, including `IngestedImports`. Verify that `IngestionLock` has no active owner. The release builder and catalogue use these tables to identify the import. Stage only matching, approved serving artifacts in the v2 bucket. Keep credentials, sessions and user data out.
3. Seed a new v2-only Data Commons key outside Terraform. Supply `serving.image` as a reviewed digest from `northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image` and `serving.key_version` as its numeric Secret Manager version in the ignored `terraform.tfvars`. Keep both inputs on later plans. Review the second plan before serving.
4. Check the mixer revision and its data before running the API stack. The mixer requires IAM authentication. The API root grants invocations on the mixer to the v2 callers. There is no ingestion schedule in this root.

## Browser downloads in Step 6

The default and read-only replay leave bucket CORS empty. For the native Step 6 rehearsal, supply the isolated website gateway separately as described in the [API rollout](../apis/README.md#step-6-component-rehearsal). If the browser SDK needs to download a signed file, set `datasets_cors_origins` in the reviewed native DCP plan to a one-item list containing the gateway page's exact origin, such as `["https://gateway.example.test"]` with the approved hostname substituted. Use the gateway's HTTPS hostname on the standard port, with no path or trailing slash. Serve the page and its initial `/v2` request from that same origin.

Both private dataset buckets will allow cross-origin GET responses to that origin when the caller has a valid signed URL. Review the saved plan for the CORS changes on both buckets. In the approved rehearsal, open a working version and a pinned version from the gateway page using the browser SDK and compare their decoded rows with the expected records.
