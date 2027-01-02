# Runs the origin catalogue schedule alone (gate_override.tf), for a test
# period in which the graph release, search catalogue and render-ahead
# schedules stay paused. replay_drained overrides it.
variable "origin_catalogue_schedule_enabled" {
  description = "Run the 15-minute origin catalogue schedule while graph_release_enabled is false. catalogue-schedule.tfvars turns it on."
  type        = bool
  default     = false
  nullable    = false
}
