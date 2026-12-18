# Isolated ai harness

This root runs the shared ai stack in `v2-fin-observatory` as one private service, `dfo-v2-ai`, with 2 vCPUs and 2 GiB, zero to two instances and request-based CPU. Its ADK session store is the `ai-sessions` database on `dfo-v2-platform-postgres`. It mounts no Langfuse key (`langfuse_tracing_enabled = false`) and has no export Job. Applying it incurs charges, so obtain approval first.

## Order

Apply ../foundation, ../platform, ../apis and ../deploy-identity first. The service sends its egress onto the API root's `dfo-v2-apis-psc` subnet and uses that root's endpoint and private zone for the database (network.tf), so this root leaves out the stack's network.tf and builds no network. It reads the API root's principal secrets by id.

## Owner inputs

Create these secrets by hand before the plan:

- `dfo-v2-ai-gemini-api-key`, holding a Gemini API key version for this service alone.
- `dfo-v2-ai-principals`, written with `scripts/bootstrap-principals.sh`. Start with `{"mcp_token_readers":{},"studio_token_readers":{}}`.

Terraform creates `dfo-v2-studio-api-token` and `dfo-v2-mcp-api-token` with generated values.

## Access

Only a caller with `roles/run.invoker` on the service reaches it. The members of the `invokers` object in `dfo-v2-apis-principals` get the invoker and viewer roles here as well as on the API (access.tf), and open the service with `gcloud run services proxy dfo-v2-ai --region=northamerica-northeast1 --project=v2-fin-observatory`. A call through the proxy still needs the studio or MCP bearer token. The runtime account `dfo-v2-ai-run@v2-fin-observatory.iam.gserviceaccount.com` invokes the API through the stack's own grant.

## Checks

Run these without credentials:

```sh
terraform init -backend=false -lockfile=readonly
terraform validate
terraform test
bash tests/v2.sh
```

The tests mock Google resources. `tests/v2.sh` checks the mocked plan: the service is private, has no warm instance, uses the API root's network, mounts no Langfuse setting, and the root plans no network resource.
