# cloud-run-service

A reusable Cloud Run v2 service: the service, a dedicated runtime service account, per-secret IAM grants, and the grants an owning repo's CI needs to push image-only updates. The `ai`, `apis` and `website` stacks use it. `variables.tf` describes each input. This page gives the reasons behind the less obvious ones.

## The image seam

The owning repo's CI updates the running image with an image-only `gcloud run services update --image=...`. Terraform sets `bootstrap_image` on the first apply and then ignores the field. It also ignores `client` and `client_version`, which that command stamps, and the revision template labels, which the stack READMEs change to roll a service onto a new revision. Without these, every plan after a deploy would propose to undo them.

## Sizing

- `startup_http_probe` replaces Cloud Run's TCP startup probe, which passes once the port opens. Cloud Run sends a new instance traffic, and throttles its CPU under `cpu_idle`, only after `path` answers 200. The path must answer 200 on `bootstrap_image` too, or the first apply fails. The default `gcr.io/cloudrun/hello` answers 200 on every path.
- `liveness_http_probe` is called on each instance, idle ones included, with CPU allocated while the call is open, so a service can run periodic work inside it under `cpu_idle`. After `failure_threshold` failures in a row Cloud Run restarts the instance. So the serving image must answer `path` before the probe is set, and the probe must be removed before a rollback to an image without it.

## Session affinity

`session_affinity` is best-effort, so a consumer that keeps per-client state in memory must still tolerate a request landing on another instance.

## Ingress

A service behind a load balancer's serverless NEG still needs `allow_unauthenticated`, because the NEG calls Cloud Run without an identity token. `INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER` is what closes its `run.app` URL.

## Service-level instance cap

`max_instances` bounds each revision on its own, so during a rollout the old and new revisions together can reach twice that count. `service_max_instances` is one ceiling across every revision that receives traffic. `apis` sets it to `apis_max_instances` (5 by default, 3 in dev and 10 in prod), `website` to `5` and `ai` to `2`, the totals the platform stack's `max_connections` budget counts (`infra/stacks/platform/main.tf`).

## Ordering a revision on out-of-module resources

`readiness_dependencies` takes ids of resources that the revision must wait for and that no other input names, such as the runtime account's database grants. It writes them into an annotation that nothing reads. A `depends_on` on the whole `module` block would close a cycle, since those grants read `runtime_service_account_email` from the module. Only the service waits, not the module's other resources.

## Runtime service account

The module creates a runtime service account, `<service_name>-run`, with `roles/secretmanager.secretAccessor` on exactly the secrets in `secret_env_vars`, `secret_file_mounts` and `retained_secret_ids`, and nothing else. `retained_secret_ids` lists secrets a previous revision still mounts after the stack moves a mount to a new secret, so that revision can start instances and take rollback traffic. Empty the list once the rollback window passes.

## Direct VPC egress

`vpc_access` puts the service on a `consumer-psc-network` subnet, to reach the shared Cloud SQL instance. Egress is fixed to `PRIVATE_RANGES_ONLY`, because those subnets have no NAT gateway: `ALL_TRAFFIC` would send calls to public APIs, such as Gemini, onto a network with no path out.

### Secret files

`secret_file_mounts` is keyed by volume name. Each entry names a secret and version, an absolute `mount_path` directory, and a relative `file_name`. Use a directory reserved for the mount, because Cloud Run overlays its contents.
