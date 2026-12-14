# Data Commons and application stores for the v2 gate

This root uses the v2 project and its own state. The shared DFO files define the two SQL databases, their migrators, garbage collection access and the three private buckets. The Spanner and serving modules come from the same upstream DCP v1.1.7 commit as the other environments. Using these modules directly leaves out ingestion jobs, the prototype, Maps provisioning and the auth module that stores key material in Terraform state.

## Review before spending

Run `terraform init -backend=false -lockfile=readonly`, `terraform validate` and `terraform test` from this directory. The tests plan with mocked Google providers. With empty state, the first phase plans 28 additions and the full configuration plans 36 in total. Neither plan checks live IAM, quota, regional availability, image compatibility or the contents of a snapshot.

Before a live plan, use the v2 state backend and confirm the foundation and platform roots have completed. Only the two SQL provision scripts use the v2 applier identity. Review the saved plan and obtain spend approval before applying anything. Spanner Enterprise runs at 1,000 processing units, and the BigQuery reservation has zero baseline slots and can scale to 100. The serving phase adds one to two Cloud Run instances at 4 CPUs and 16 GB each.

## Order after approval

1. Leave `serving` unset for the first plan. This creates empty stores and empty `dfo-v2-dc-api-key` and `dfo-v2-maps-api-key` secrets. The migrators use fresh generated passwords through write-only fields.
2. Obtain separate data approval before loading a sanitized snapshot into the empty Spanner database. Include the DCP schema and the corresponding import record in `IngestionHistory`, including `IngestedImports`. Verify that `IngestionLock` has no active owner. The release builder and catalogue use these tables to identify the import. Stage only matching, approved serving artifacts in the v2 bucket. Keep credentials, sessions and user data out.
3. Seed separate v2-only Data Commons and restricted Maps keys outside Terraform. The [combined image](https://github.com/DevelopmentFinanceObservatory/dfo-dcp/blob/32c7f4b/build/cdc_services/run.sh#L29-L37) checks both variables before starting the mixer, even with no public UI. Keep Maps usage disabled for replay. Supply `serving.image` as a reviewed digest from `northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image` and set `serving.key_version` (Data Commons) and `serving.maps_key_version` (Maps) to their numeric Secret Manager versions in the ignored `terraform.tfvars`. Keep all three inputs on later plans. Review the second plan before serving.
4. Check the mixer revision and its data before running the API stack. The mixer requires IAM authentication. The API root grants invocations on the mixer to the v2 callers. There is no ingestion schedule in this root.
