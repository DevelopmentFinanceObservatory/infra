# Without readonly.tfvars, consumers.tfvars would reverse the replay's read-only
# graph settings while mounting the /v2 route groups, so the plan refuses it.
# use_dev_mixer is the one setting of readonly.tfvars that the stack's
# validations tie to the rest of that file.
#
# The precondition sits on a root output because override files cannot add a
# precondition or validation to the stack's blocks.
locals {
  consumer_mounts = [for name in local.v2_flag_settings : name if startswith(name, "DFO_V2_MOUNT_")]
}

output "consumer_mounts" {
  description = "The consumer route mounts this plan turns on, which the read-only replay alone may carry."
  value       = [for name in local.consumer_mounts : name if lookup(var.v2_settings, name, "false") == "true"]

  precondition {
    condition = var.use_dev_mixer || alltrue([
      for name in local.consumer_mounts : lookup(var.v2_settings, name, "false") != "true"
    ])
    error_message = "The DFO_V2_MOUNT_* settings turn on only on the read-only replay. Layer consumers.tfvars after readonly.tfvars: -var-file=readonly.tfvars -var-file=consumers.tfvars."
  }
}
