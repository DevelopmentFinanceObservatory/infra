# modules — DFO-owned reusable Terraform modules

- `github-deployer/`: a deployer service account for one repo's GitHub Actions, with its role grants and the Workload Identity binding that lets the repo, or only one git ref or GitHub Environment of it, impersonate the account. The `foundation` and `website` stacks use it. The WIF pool and provider are in `foundation`.
- `cloud-run-service/`: a Cloud Run service, its runtime service account and per-secret grants, with the image left to the owning repo's CI. The `ai`, `apis` and `website` stacks use it.
- `consumer-psc-network/`: a consumer's VPC, subnet, Private Service Connect endpoint and private DNS zone against the shared Cloud SQL instance. The `ai`, `apis` and `website` stacks use it, and its README assigns the subnet ranges.
- `principals-secret/`: reads and checks a stack's hand-made `<namespace>-<stack>-principals` secret.
- `graph-document-check/`: checks both published graph manifests and, for warm API revisions, the exact Graph document pair. The `apis` stack uses it.
