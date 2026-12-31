# The v2 website and its testers read the API on the read-only replay alone.
# consumers.tfvars planned without readonly.tfvars would reverse the replay's
# graph settings under them, so the plan refuses it. use_dev_mixer is the one
# setting readonly.tfvars turns on that the stack's own use_dev_mixer
# validations tie to the rest of that file: the dev mixer, Spanner, connection
# and graph bases, and the release builder off.
#
# The precondition sits on a root output because override files cannot add a
# precondition or validation to the stack's blocks. An output creates no
# resource, reads nothing, and stores only its value, the browser origins the
# plan admits.
output "consumer_origins" {
  description = "The browser origins this plan admits, which only the read-only replay may set."
  value       = var.dfo_cors_origins

  precondition {
    condition     = var.use_dev_mixer || var.dfo_cors_origins == ""
    error_message = "The website's origin is admitted only on the read-only replay. Layer consumers.tfvars after readonly.tfvars: -var-file=readonly.tfvars -var-file=consumers.tfvars."
  }
}
