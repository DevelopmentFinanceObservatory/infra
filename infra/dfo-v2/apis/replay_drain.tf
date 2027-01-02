variable "replay_drained" {
  description = "Remove dev mixer access after the private sample, worker drain and final cleanup."
  type        = bool
  default     = false
  nullable    = false
  validation {
    condition     = !var.replay_drained || (var.use_dev_mixer && var.v2_settings.DFO_V2_ANSWER_MEMO == "false" && var.datasets_worker_min_instances == 0 && var.parser_min_instances == 0)
    error_message = "Drain with the read-only configuration, memo disabled, and worker and parser minimums zero."
  }
}
