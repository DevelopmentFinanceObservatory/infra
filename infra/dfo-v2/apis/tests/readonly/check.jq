# The API is a child module. Inspect the final container environment alongside
# the worker and jobs, including resources added outside the root module.
def check($ok; $message): if $ok then . else error($message) end;
def dev: "dev-fin-observatory";
def mixer: "dfo-dev-dc-datacommons-service";
def generation: "projects/\(dev)/locations/northamerica-northeast1/services/\(mixer)";
def base: "https://\(mixer)-zms5lj4zhq-nn.a.run.app";
def api: base + "/core/api";

def sa($id): "serviceAccount:dfo-v2-\($id)@v2-fin-observatory.iam.gserviceaccount.com";
def deployer: "serviceAccount:dfo-apis-deployer@v2-fin-observatory.iam.gserviceaccount.com";

# Each dev resource as [role, member, scope]. The scope names the mixer, the
# Data Commons database, its instance, its BigQuery connection or the project.
def scope:
  if .type == "google_cloud_run_v2_service_iam_member" then "\(.location)/\(.name)"
  elif .type == "google_spanner_database_iam_member" then "\(.instance)/\(.database)"
  elif .type == "google_spanner_instance_iam_member" then .instance
  elif .type == "google_bigquery_connection_iam_member" then "\(.location)/\(.connection_id)"
  elif .type == "google_project_iam_member" then "project"
  else error("Unexpected dev resource \(.address)") end;

def service: "northamerica-northeast1/\(mixer)";
def database: "dfo-dev-dc-instance/dfo-dev-dc-db";
def connection: "northamerica-northeast1/dfo_dev_dc_spanner_connection";

# Every reader invokes the mixer. The serving identities and the graph builder
# read its revision, and so does the origin catalogue job where it publishes
# Graph documents. Only the two builders read Spanner and BigQuery.
def grants($documents):
  [(("apis-run", "datasets-worker-run", "search-catalogue-job", "graph-release-job",
     "origin-catalogue-job") | ["roles/run.invoker", sa(.), service]),
   (("apis-run", "datasets-worker-run", "graph-release-job") | ["roles/run.viewer", sa(.), service]),
   (("graph-release-job", "origin-catalogue-job") | ["roles/spanner.databaseReader", sa(.), database]),
   ["roles/spanner.viewer", sa("origin-catalogue-job"), "dfo-dev-dc-instance"],
   ["roles/bigquery.connectionUser", sa("origin-catalogue-job"), connection],
   ["roles/bigquery.jobUser", sa("origin-catalogue-job"), "project"],
   (if $documents then ["roles/run.viewer", sa("origin-catalogue-job"), service] else empty end)] | sort;

def check_plan($run):
  map(select(.mode == "managed") | {type, address} + .change.after)
  | check(all(.[] | select((.type | startswith("google_spanner") or startswith("google_bigquery"))
                           or .role == "roles/bigquery.jobUser"); .project == dev);
          "Unexpected publisher access outside dev")
  | check(all(.[]; .project == null or .project == "v2-fin-observatory" or .project == dev);
          "Unexpected application project")
  | check([.[] | select(.address == "google_cloud_run_v2_service.parser[0]")
           | .template[0].containers[0].image
           | startswith("northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/search-parser/")] == [true];
          "The search query parser must run an image from the v2 project")
  # Without the probe an idle instance swaps its release with hardly any CPU.
  | check([.[] | select(.type == "google_cloud_run_v2_service" and .name == "dfo-v2-apis")
           | .template[0].containers[0].liveness_probe[]
           | [.http_get[0].path, .period_seconds, .timeout_seconds, .failure_threshold]]
            == [["/internal/refresh", 60, 60, 5]];
          "The API must have the refresh route as its liveness probe")
  | any(.[]; .address == "google_cloud_run_v2_service_iam_member.catalogue_documents_viewer[0]") as $documents
  | check($documents == ($run | IN("load_test", "publish_documents_first")); "Only the load test may publish Graph documents")
  | check(([.[] | select(.project == dev) | [.role, .member, scope]] | sort) == grants($documents);
          "Unexpected dev IAM principals, roles or scopes")
  | check(([.[] | select(.type == "google_cloud_scheduler_job" and
                         (.name | test("graph-release|origin-catalogue|search-catalogue")))
            | [.name, .paused]] | sort) ==
          [["dfo-v2-graph-release-tick", true], ["dfo-v2-origin-catalogue-tick", true]];
          "Expected paused publication jobs and no search tick")
  # The takedown account can delete every object in both Datasets buckets, so
  # no principal, the apis deployer included, may act as it or change its Job.
  # The account's name must be known in the plan, or a grant on it would not
  # be seen.
  | check(all(.[] | select(.address == "google_service_account.datasets_takedown[0]");
              (.name // "") | endswith("/dfo-v2-datasets-takedown@v2-fin-observatory.iam.gserviceaccount.com")) and
          ([.[] | select((.type | startswith("google_service_account_iam_")) and
                         ((.service_account_id // "") | contains("dfo-v2-datasets-takedown@")))] == []) and
          all(.[] | select((.type | startswith("google_cloud_run_v2_job_iam_")) and .name == "dfo-v2-datasets-takedown");
              .role == "roles/run.jobsExecutorWithOverrides" and .member == "group:operators@example.invalid");
          "Only the operators may hold a role on the takedown Job, and nobody on its account")
  # A project-wide role would reach the same account. The deployer holds the
  # quiesce role alone, with these seven permissions. Every predefined role
  # granted on a project is listed, and no custom role reaches an account, a
  # Job or a service. Not seen here: a grant in another root or made by hand,
  # and one whose target the plan does not know.
  | check([.[] | select((.type | startswith("google_project_iam_")) and .member == deployer) | .address]
            == ["google_project_iam_member.apis_deployer_quiesce"] and
          ([.[] | select(.address == "google_project_iam_custom_role.apis_deployer_quiesce") | .permissions | sort]
            == [["cloudscheduler.jobs.enable", "cloudscheduler.jobs.list", "cloudscheduler.jobs.pause",
                 "cloudsql.instances.get", "run.executions.get", "run.executions.list", "run.tasks.list"]]);
          "The apis deployer may hold only the quiesce role on the project")
  | check(all(.[] | select(.type | startswith("google_project_iam_"));
              if .type == "google_project_iam_member"
              then .role == null or (.role | IN("roles/cloudsql.client", "roles/bigquery.jobUser"))
              else .type == "google_project_iam_custom_role" and
                   all(.permissions[]; test("^(iam|resourcemanager|run\\.(jobs|services))\\.") | not) end);
          "Unexpected project-wide role")
  | [.[] | select(.type == "google_cloud_run_v2_job" or .type == "google_cloud_run_v2_service")
     | {key: .name, value: (.template[0] | (.template[0] // .).containers[0].env | from_entries)}]
    | from_entries as $env
    | $env["dfo-v2-apis"] as $apis
    | $env["dfo-v2-datasets-worker"] as $worker
    | $env["dfo-v2-graph-release"] as $builder
    | [$env["dfo-v2-origin-catalogue"], $env["dfo-v2-origin-catalogue-candidate"]] as $catalogues
    | check($apis.DFO_V2_ANSWER_MEMO == (if $run == "readonly_memo" then "true" else "false" end); "Wrong memo mode")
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
    | check($builder.DATACOMMONS_SERVICE_NAME == generation and $builder.GRAPH_RELEASE_SPANNER_PROJECT == dev and
            $builder.GRAPH_RELEASE_SPANNER_INSTANCE == "dfo-dev-dc-instance" and
            $builder.GRAPH_RELEASE_SPANNER_DATABASE == "dfo-dev-dc-db";
            "Wrong release job generation or database")
    | check(all($catalogues[]; .ORIGIN_CATALOGUE_BQ_CONNECTION == "\(dev).northamerica-northeast1.dfo_dev_dc_spanner_connection");
            "Wrong origin catalogue connection")
    | check($apis.GRAPH_DCP_BASE_URL == api and
            all($apis, $worker, $env["dfo-v2-search-catalogue"]; .SEARCH_GRAPH_BASE == base) and
            all($apis, $worker, $builder, $env["dfo-v2-datasets-maintenance"];
                .DATASETS_GRAPH_BASE_URL == api and .DATASETS_SDMX_BASE_URL == api) and
            all($env["dfo-v2-origin-catalogue"], $env["dfo-v2-origin-catalogue-candidate"];
                .DATASETS_GRAPH_BASE_URL == api); "Incorrect mixer endpoint")
    | check(all($env | to_entries[] | .key as $job | .value | to_entries[]
                | select(.value | strings | test("dev-fin-observatory|dfo-dev-|dc-datacommons-service"))
                | [$job, .key, .value];
                .[2] == base or .[2] == api or .[2] == generation or
                (.[0] == "dfo-v2-graph-release" and (.[1] | test("^GRAPH_RELEASE_SPANNER_"))) or
                ((.[0] | test("^dfo-v2-origin-catalogue(-candidate)?$")) and .[1] == "ORIGIN_CATALOGUE_BQ_CONNECTION"));
            "Unexpected dev data or mixer reference")
    | true;

# $runs names the runs whose plans to check, sorted.
[inputs | if .type == "test_plan" and (."@testrun" as $run | $runs | index($run))
          then ."@testrun" as $run | .test_plan.resource_changes | check_plan($run) | $run
          elif .type == "diagnostic" and (.diagnostic.summary != "Invalid value for variable" or
                                           (."@testrun" // "" | startswith("reject_") | not))
          then .diagnostic | debug | empty
          else empty end]
| check(sort == $runs; "Missing replay plans")
