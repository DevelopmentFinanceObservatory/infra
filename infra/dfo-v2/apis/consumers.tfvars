# Names the v2 website as the API's site, for testers. Layer it after
# readonly.tfvars, which keeps the graph dev's and read-only. Datasets,
# components, shares and their files live in this project's own Postgres and
# buckets.

# Gives v2's few testers 100 times the daily limits per caller that the /v2
# contract publishes, so they can build more in a day than a production caller.
v2_daily_limit_scale = 100

# The v2 website, which serves the links the API renders into downloads,
# citations and shares.
dfo_public_site_url = "https://dfo-v2-website-950587840944.northamerica-northeast1.run.app"

# The browser origins a /v2 POST may come from (the API refuses any other
# Origin 403), which the website's gateway forwards: the v2 website, and the
# local address `gcloud run services proxy` serves it on for testers. The same
# list is the CORS allow-list the API answers every mounted surface with.
dfo_cors_origins = "https://dfo-v2-website-950587840944.northamerica-northeast1.run.app,http://localhost:8080,http://127.0.0.1:8080"
