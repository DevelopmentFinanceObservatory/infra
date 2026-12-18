# The /v2 service, datasets, jobs and search routes that consumers.tfvars
# mounts serve the four consumers on the read-only replay alone. Planned
# without readonly.tfvars, the same overlay would reverse the replay's
# read-only graph settings while mounting those route groups, so the plan
# refuses it. use_dev_mixer is the one setting readonly.tfvars turns on that
# the stack's own use_dev_mixer validations tie to the rest of that file: the
# dev mixer, Spanner, connection and graph bases, and the release builder off.
#
# Graph and component mounts are outside this rule: step6.tfvars mounts them
# on native data, and the stack refuses DFO_V2_MOUNT_COMPONENTS on the dev
# mixer.
#
# The precondition sits on a data source because override files cannot add a
# precondition or validation to the stack's blocks, and a data source keeps
# the plan's resources unchanged. google_client_config reads the provider's
# own configuration and calls no API.
data "google_client_config" "consumer_mounts" {
  lifecycle {
    precondition {
      condition = var.use_dev_mixer || alltrue([
        for name in ["DFO_V2_MOUNT_SERVICE", "DFO_V2_MOUNT_DATASETS", "DFO_V2_MOUNT_JOBS", "DFO_V2_MOUNT_SEARCH"] :
        lookup(var.v2_settings, name, "false") != "true"
      ])
      error_message = "DFO_V2_MOUNT_SERVICE, _DATASETS, _JOBS and _SEARCH mount only on the read-only replay. Layer consumers.tfvars after readonly.tfvars: -var-file=readonly.tfvars -var-file=consumers.tfvars."
    }
  }
}
