# The values that turn v2 on in production. No workflow loads this file: the
# turn-on copies every value below into env.auto.tfvars, in place of its off
# values, with the owner's value for each OWNER placeholder, and merges that
# edit to main. Each placeholder fails its validation, so a copy that keeps one
# fails the plan. The first edit leaves DFO_V2_DEFINITION_ROWS, DFO_V2_IDENTITY
# and DFO_V2_LIVE_SLOT_PASS "false", and a second turns the three on (README.md,
# "Operator inputs"). scripts/apis-settings-parity.test.sh refuses an edit that
# skips a step, and any other map.
# DFO_V2_ANSWER_MEMO stays off: the memo runs only in the v2 project.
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
  DFO_V2_DAILY_LIMIT_SCALE  = "1"
  DFO_EMIT_V2_PATHS         = "true"
  DFO_TAKEDOWN_COMPONENTS   = "true"
  DFO_SEARCH_CACHE_LAYERS   = "reduced"
  DFO_ADMISSION             = "classes"
  DATASETS_PRINCIPAL_SOURCE = "account"
}

# The search query parser service (parser_service.tf): dev's image, copied by
# digest into this project's repository, so production reads a question with
# the model dev and v2 read it with. The image must be there before the apply
# (README.md, "Search query parser").
parser_service = {
  image = "europe-west1-docker.pkg.dev/prod-fin-observatory/search-parser/parser-serve@sha256:9aad2a5ef92e7d369d226137f1835836d592c234c8c0bb8f61425a2d1f5f37a0"
  model = "exp9-D-all-Q8_0+exp9-D-all-65k-Q8_0"
}

datasets_recover_schedule_enabled              = true
datasets_reconcile_slot_holds_schedule_enabled = true

# The website's origin (../website website_url). The website's v2 switches
# make its pages post to /v2 through its gateway, which forwards the browser's
# Origin, and the API refuses a /v2 POST from an Origin this list lacks. The
# same list is the CORS allow-list the API answers every mounted surface with.
dfo_cors_origins = "https://developmentfinance.org"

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
