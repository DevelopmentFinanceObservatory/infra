project_id                = "prod-fin-observatory"
region                    = "europe-west1"
namespace                 = "dfo-prod"
allowed_consumer_projects = ["prod-fin-observatory"]

# Two dedicated vCPUs and 7.5 GB, zonal. Dev's one vCPU stayed under 15% CPU in
# 99% of minutes, so the second is headroom for public traffic.
tier = "db-custom-2-7680"

# Ten API instances bring the budget in infra/stacks/platform/main.tf to 275, and
# a rollout under full load to 395. Equal to Cloud SQL's default at 7.5 GB. A
# change restarts the instance.
max_connections = 400
