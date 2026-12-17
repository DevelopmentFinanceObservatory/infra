# Serve publications copied into the v2 buckets or built in v2 from dev data.
use_dev_mixer            = true
graph_release_enabled    = false
search_catalogue_tick    = false
datacommons_service_name = "dfo-dev-dc-datacommons-service"
search_graph_base        = "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app"
datasets_graph_base_url  = "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app/core/api"
datasets_sdmx_base_url   = "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app/core/api"
graph_dcp_base_url       = "https://dfo-dev-dc-datacommons-service-zms5lj4zhq-nn.a.run.app/core/api"
# The builders read dev's Data Commons tables, read-only.
dc_spanner_instance_id   = "dfo-dev-dc-instance"
dc_spanner_database_id   = "dfo-dev-dc-db"
dc_spanner_connection_id = "dfo_dev_dc_spanner_connection"
# Match the published dev declaration set, including IATI.
graph_release_withhold_datasets = []
