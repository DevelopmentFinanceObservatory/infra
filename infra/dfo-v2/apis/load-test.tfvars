# The API settings the load test measures, for the v2 environment alone. Layer
# it last, after readonly.tfvars and consumers.tfvars, and apply it by hand for
# the test (README.md, "Load test"). No workflow loads it.
#
# An instance takes requests only once its Graph documents and indexes are
# loaded. That needs published documents, so the graph release and origin
# catalogue jobs publish them into this project's bucket, and it needs
# warm_start_sample_seconds, the slowest start measured, which the operator
# passes. The plan fails without it.
warm_before_ready       = true
graph_publish_documents = true

# warm_before_ready keeps the CPU allocated too. Set here so a run with it off
# still measures always-allocated CPU.
apis_cpu_always_allocated = true

# Leaving this out later does not undo it: a plan without a value keeps the one
# the service has.
apis_max_request_concurrency = 250
