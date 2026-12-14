terraform {
  backend "gcs" {
    bucket = "tf-state-v2-fin-observatory"
    prefix = "terraform/state/dfo-v2/platform"
  }
}
