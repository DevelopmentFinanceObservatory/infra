project_id                = "dev-fin-observatory"
region                    = "northamerica-northeast1"
namespace                 = "dfo-dev"
allowed_consumer_projects = ["dev-fin-observatory"]

# Room for ten API instances, whose budget in infra/stacks/platform/main.tf is
# 275, so that dev can test at production's size again. A change restarts the
# instance.
max_connections = 300
