# The API is a child module. Inspect the final container environment alongside
# the worker and jobs, including resources added outside the root module.
def check($ok; $message): if $ok then . else error($message) end;
def dev: "dev-fin-observatory";
def mixer: "dfo-dev-dc-datacommons-service";
def generation: "projects/\(dev)/locations/northamerica-northeast1/services/\(mixer)";
def base: "https://\(mixer)-zms5lj4zhq-nn.a.run.app";
def api: base + "/core/api";

def grants:
  [("apis-run", "datasets-worker-run", "search-catalogue-job") as $id
   | ("roles/run.invoker",
      (select($id == "apis-run" or $id == "datasets-worker-run")
       | "roles/run.viewer")) as $role
   | [$role, "serviceAccount:dfo-v2-\($id)@v2-fin-observatory.iam.gserviceaccount.com"]] | sort;

def check_plan($memo):
  map(select(.mode == "managed") | {type, address} + .change.after)
  | check(all(.[]; (.type | startswith("google_spanner") or startswith("google_bigquery") | not)
                    and .role != "roles/bigquery.jobUser"); "Unexpected publisher access")
  | check(all(.[]; .project == null or .project == "v2-fin-observatory" or .project == dev);
          "Unexpected application project")
  | check(all(.[] | select(.project == dev);
              .type == "google_cloud_run_v2_service_iam_member" and
              .location == "northamerica-northeast1" and .name == mixer);
          "Unexpected dev resource or IAM scope")
  | check(([.[] | select(.project == dev) | [.role, .member]] | sort) == grants;
          "Unexpected mixer IAM principals or roles")
  | check(([.[] | select(.type == "google_cloud_scheduler_job" and
                         (.name | test("graph-release|origin-catalogue|search-catalogue")))
            | [.name, .paused]] | sort) ==
          [["dfo-v2-graph-release-tick", true], ["dfo-v2-origin-catalogue-tick", true]];
          "Expected paused publication jobs and no search tick")
  | [.[] | select(.type == "google_cloud_run_v2_job" or .type == "google_cloud_run_v2_service")
     | {key: .name, value: (.template[0] | (.template[0] // .).containers[0].env | from_entries)}]
    | from_entries as $env
    | $env["dfo-v2-apis"] as $apis
    | $env["dfo-v2-datasets-worker"] as $worker
    | $env["dfo-v2-graph-release"] as $builder
    | check($apis.DFO_V2_ANSWER_MEMO == (if $memo then "true" else null end); "Wrong memo mode")
    | check(all($apis, $worker; .DFO_GRAPH_GENERATION_SERVICE == generation and
                .GOOGLE_CLOUD_PROJECT == "v2-fin-observatory" and
                .GRAPH_RELEASE_URI == "gs://dfo-v2-graph-release-v2-fin-observatory/" and
                .ORIGIN_CATALOGUE_URI == "gs://dfo-v2-origin-catalogue-v2-fin-observatory/" and
                .DATASETS_ARTIFACT_BUCKET_WORKING == "v2-fin-observatory-datasets-working" and
                .DATASETS_ARTIFACT_BUCKET_PINNED == "v2-fin-observatory-datasets-pinned" and
                .DATASET_STORE_INSTANCE_CONNECTION_NAME == "v2-fin-observatory:northamerica-northeast1:dfo-v2-platform-postgres");
            "Incorrect serving generation or application data")
    | check($apis.PRESENTATION_STORE_INSTANCE_CONNECTION_NAME == $apis.DATASET_STORE_INSTANCE_CONNECTION_NAME and
            $apis.SEARCH_CATALOGUE_URI == "gs://dfo-v2-search-catalogue-v2-fin-observatory/";
            "Incorrect presentation database or search catalogue")
    | check(($builder.GRAPH_RELEASE_WITHHOLD_DATASETS // "") == ""; "Replay must match dev declarations")
    | check($builder.DATACOMMONS_SERVICE_NAME == generation and $builder.GRAPH_RELEASE_SPANNER_PROJECT == "v2-fin-observatory";
            "Wrong release job generation or database project")
    | check($apis.GRAPH_DCP_BASE_URL == api and
            all($apis, $worker, $env["dfo-v2-search-catalogue"]; .SEARCH_GRAPH_BASE == base) and
            all($apis, $worker, $builder, $env["dfo-v2-datasets-maintenance"];
                .DATASETS_GRAPH_BASE_URL == api and .DATASETS_SDMX_BASE_URL == api) and
            all($env["dfo-v2-origin-catalogue"], $env["dfo-v2-origin-catalogue-candidate"];
                .DATASETS_GRAPH_BASE_URL == api); "Incorrect mixer endpoint")
    | check(all($env[][] | strings | select(test("dev-fin-observatory|dfo-dev-|dc-datacommons-service"));
                . == base or . == api or . == generation); "Unexpected dev data or mixer reference")
    | true;

[inputs | if .type == "test_plan" and (."@testrun" == "readonly" or ."@testrun" == "readonly_memo")
          then ."@testrun" as $run | .test_plan.resource_changes | check_plan($run == "readonly_memo") | $run
          elif .type == "diagnostic" and (.diagnostic.summary != "Invalid value for variable" or
                                           (."@testrun" // "" | startswith("reject_") | not))
          then .diagnostic | debug | empty
          else empty end]
| check(sort == ["readonly", "readonly_memo"]; "Missing replay plans")
