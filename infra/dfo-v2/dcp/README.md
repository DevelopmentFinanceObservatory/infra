# Data Commons and application stores for the v2 gate

This root uses the v2 project and its own state. The shared DFO files define the two SQL databases, their migrators, garbage collection access and the three private buckets. The Spanner and serving modules come from the same upstream DCP v1.1.7 commit as the other environments. Using these modules directly leaves out ingestion jobs, Maps provisioning and the auth module that stores key material in Terraform state.

The [combined entrypoint](https://github.com/DevelopmentFinanceObservatory/dcp/blob/32c7f4b/build/cdc_services/run.sh#L29-L37) requires both keys. The mixer can forward an unresolved place description to Google Maps. A placeholder still allows an outbound attempt and can fail a resolve. Obtain explicit approval for that fallback and its cost before providing a Maps key or enabling serving. Keep requests to approved, sanitised terms. The combined image includes the website and prototype. Authorised browser routes can expose the Maps key. Restrict it to the required Places API and quota, keep the service private and allow only trusted replay callers. Use only mixer paths.

The output path references the bucket grant so Cloud Run waits for read access to be assigned before startup. Check permission propagation if the first revision fails to read its artifacts.

## Review before spending

Run `terraform init -backend=false -lockfile=readonly`, `terraform validate` and `terraform test` from this directory. The tests plan with mocked Google providers. With empty state, the first phase plans 28 additions and the full configuration plans 36 in total. Neither plan checks live IAM, quota, regional availability, image compatibility or the contents of a snapshot.

Before a live plan, use the v2 state backend and confirm the foundation and platform roots have completed. Only the two SQL provision scripts use the v2 applier identity. Review the saved plan and obtain spend approval before applying anything. Spanner Enterprise runs at 1,000 processing units, and the BigQuery reservation has zero baseline slots and can scale to 100. The serving phase adds one to two Cloud Run instances at 4 CPUs and 16 GB each.

Check the rendered Cloud Run environment with Bash and jq. This reads the mocked plan without saving it.

```bash
set -o pipefail
terraform test -verbose -json | jq -e -f tests/mixer.jq
```

## Order after approval

1. Leave `serving` unset for the first plan. This creates empty stores and empty `dfo-v2-dc-api-key` and `dfo-v2-maps-api-key` secrets. The migrators use fresh generated passwords through write-only fields.
2. Obtain separate data approval before loading a sanitized snapshot into the empty Spanner database. Include the DCP schema and the corresponding import record in `IngestionHistory`, including `IngestedImports`. Verify that `IngestionLock` has no active owner. The release builder and catalogue use these tables to identify the import. Stage only matching, approved serving artifacts in the v2 bucket. Keep credentials, sessions and user data out.
3. After approval, seed separate v2-only Data Commons and restricted Maps keys outside Terraform. Verify the image uses an isolated or reserved invalid `DFO_SITE_ORIGIN` for the bundled prototype. Supply `serving.image` as a reviewed digest from `northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/datacommons/dfo-services-image` and set `serving.key_version` (Data Commons) and `serving.maps_key_version` (Maps) to their numeric Secret Manager versions in the ignored `terraform.tfvars`. Keep all three inputs on later plans. Review the second plan before serving.
4. Before running the API stack, use an operator who already has permission to invoke the private v2 mixer. The API root grants access to its callers later. If no operator has access, stop until a reviewed, temporary service-level invoker grant is in place. Check that anonymous access fails. Verify the authenticated mixer version, a known graph read, and a sanitised place lookup that requires the approved fallback. Remove any temporary grant after the probe. A website health check alone cannot verify the mixer.

## Stop or roll back the mixer

Before an update, record the last working image digest and both numeric secret versions. Keep those versions available. If a probe fails, stop replay and publication, restore all three inputs together, review the plan, apply it, and repeat the probes.

If the first revision fails, leave the API rollout paused. Remove temporary invocation grants and review the shutdown plan immediately. The minimum instance can still incur charges. Clearing `serving` requests deletion of a protected service. To retire it, first drain callers and review a separate change that disables deletion protection on the isolated mixer alone. Apply that change with `serving` still set. Then review the plan with `serving` unset and confirm that it preserves the stores and their protection before applying. Verify the service has gone and record the time. Handle store disposal separately under the approved retention plan.
