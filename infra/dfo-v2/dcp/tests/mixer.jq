# Inspect the actual Cloud Run resource emitted by the pinned child module.
select(.type == "test_plan" and .["@testrun"] == "serve_approved_snapshot")
| [.test_plan.resource_changes[]
   | select(.address == "module.serving[0].google_cloud_run_v2_service.dc_web_service")
   | .change.after.template[0].containers[0].env[]
   | select(.name == "MAPS_API_KEY" or .name == "DC_API_KEY" or .name == "OUTPUT_DIR")] as $env
| ($env | length) == 3
  and any($env[]; .name == "MAPS_API_KEY" and .value_source[0].secret_key_ref == [{"secret":"dfo-v2-maps-api-key","version":"7"}])
  and any($env[]; .name == "DC_API_KEY" and .value_source[0].secret_key_ref == [{"secret":"dfo-v2-dc-api-key","version":"1"}])
  and any($env[]; .name == "OUTPUT_DIR" and .value == "gs://dfo-v2-dc-artifacts-v2-fin-observatory/ingestion/internal")
