# Adopts the Maps key that an apply deleted and gcloud restored. Google keeps a
# deleted key's id reserved for 30 days, and random_id.api_key_suffix, which
# names the key, stayed in state, so Terraform must import the key and cannot
# create it.
import {
  to = module.stack.module.auth.google_apikeys_key.maps_api_key[0]
  id = "projects/dev-fin-observatory/locations/global/keys/dfo-dev-dc-google-maps-key-f1c75504"
}
