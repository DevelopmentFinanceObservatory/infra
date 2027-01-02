project_id                = "dev-fin-observatory"
region                    = "northamerica-northeast1"
namespace                 = "dfo-dev"
allowed_consumer_projects = ["dev-fin-observatory"]

# Room for the ten API instances that dev tests with. The budget in
# infra/stacks/platform/main.tf is then 275. A change restarts the instance.
max_connections = 300
