# Data Commons and application stores for the v2 gate

This root uses the v2 project and its own state. The shared DFO files define the two SQL databases, their migrators, garbage collection access and the three private buckets. The Spanner and serving modules come from the same upstream DCP v1.1.7 commit as the other environments. Using these modules directly leaves out ingestion jobs, Maps provisioning and the auth module that stores key material in Terraform state.

The [combined entrypoint](https://github.com/DevelopmentFinanceObservatory/dcp/blob/32c7f4b/build/cdc_services/run.sh#L29-L37) requires a nonempty `MAPS_API_KEY` even for private mixer requests. The value `disabled-for-v2-replay` is deliberately invalid. Keep the service private and use only mixer paths. The image includes the website and prototype. Maps features are unsupported. The output path references the bucket grant so Cloud Run waits for read access to be assigned before startup. Check permission propagation if the first revision fails to read its artifacts.

## Review before spending

Run `terraform init -backend=false -lockfile=readonly`, `terraform validate` and `terraform test` from this directory. The tests plan with mocked Google providers. With empty state, the first phase plans 27 additions and the full configuration plans 34 in total. Neither plan checks live IAM, quota, regional availability, image compatibility or the contents of a snapshot.

Before a live plan, use the v2 state backend and confirm the foundation and platform roots have completed. Only the two SQL provision scripts use the v2 applier identity. Review the saved plan and obtain spend approval before applying anything. Spanner Enterprise runs at 1,000 processing units, and the BigQuery reservation has zero baseline slots and can scale to 100. The serving phase adds one to two Cloud Run instances at 4 CPUs and 16 GB each.

Check the rendered Cloud Run environment with Bash and jq. This reads the mocked plan without saving it.

```bash
set -o pipefail
terraform test -verbose -json | jq -e -f tests/mixer.jq
```

## Order after approval

1. Leave `serving` unset for the first plan. This creates empty stores and the empty `dfo-v2-dc-api-key` secret. The migrators use fresh generated passwords through write-only fields.
2. Obtain separate data approval before loading a sanitized snapshot into the empty Spanner database. Include the DCP schema and the corresponding import record in `IngestionHistory`, including `IngestedImports`. Verify that `IngestionLock` has no active owner. The release builder and catalogue use these tables to identify the import. Stage only matching, approved serving artifacts in the v2 bucket. Keep credentials, sessions and user data out.
3. Seed a new v2-only Data Commons key outside Terraform. Supply `serving.image` as a reviewed digest from `northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image` and `serving.key_version` as its numeric Secret Manager version in the ignored `terraform.tfvars`. Keep both inputs on later plans. Review the second plan before serving.
4. Check the mixer revision and its data before running the API stack. The mixer requires IAM authentication. The API root grants invocations on the mixer to the v2 callers. There is no ingestion schedule in this root.
