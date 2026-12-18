# Production with v2 on. Layer it after env.auto.tfvars once the owner has
# filled every OWNER value below; each placeholder fails its validation until
# then. DFO_V2_ANSWER_MEMO stays off: the memo runs only in the v2 project.
v2_settings = {
  DFO_V2_MOUNT_SERVICE      = "true"
  DFO_V2_MOUNT_DATASETS     = "true"
  DFO_V2_MOUNT_JOBS         = "true"
  DFO_V2_MOUNT_SEARCH       = "true"
  DFO_V2_MOUNT_GRAPH        = "true"
  DFO_V2_MOUNT_COMPONENTS   = "true"
  DFO_V2_COMPONENT_WRITES   = "true"
  DFO_V2_IDENTITY           = "true"
  DFO_V2_KEEPING            = "true"
  DFO_V2_DEFINITION_ROWS    = "true"
  DFO_V2_ANSWER_MEMO        = "false"
  DFO_V2_LIVE_SLOT_PASS     = "true"
  DFO_V2_ANSWER_SHARES      = "true"
  DFO_EMIT_V2_PATHS         = "true"
  DFO_TAKEDOWN_COMPONENTS   = "true"
  DFO_SEARCH_CACHE_LAYERS   = "reduced"
  DFO_ADMISSION             = "classes"
  DATASETS_PRINCIPAL_SOURCE = "account"
}

datasets_recover_schedule_enabled              = true
datasets_reconcile_slot_holds_schedule_enabled = true

# The published Secret Manager version of dfo-prod-token-verify-keys, the
# public ES256 JWKS. DFO_V2_MOUNT_COMPONENTS needs it.
token_verify_keys_version = "OWNER: numeric version"

# The API service's bare Cloud Run origin, the audience callers mint their
# Google ID token for. DATASETS_PRINCIPAL_SOURCE = "account" needs it.
datasets_service_token_audience = "OWNER: bare https Cloud Run origin of the API"

# DFO_TAKEDOWN_COMPONENTS needs these four: the digest-pinned dfo-apis image
# with the takedown commands, the people or groups who run takedowns, the
# published version of dfo-prod-cloudflare-datasets-purge and the zone ID.
datasets_takedown_image           = "OWNER: image@sha256 digest"
datasets_takedown_operators       = ["OWNER: group:<address>"]
datasets_edge_purge_token_version = "OWNER: numeric version"
datasets_edge_purge_zone_id       = "OWNER: 32-character zone ID"
