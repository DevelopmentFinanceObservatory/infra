# v2 API deployment identity

Only a push to the protected `v2` branch of `DevelopmentFinanceObservatory/apis` that runs `deploy-v2.yml` through the reusable `deploy.yml` job in the `v2` environment can use this provider. The rehearsal uses a different pool. This root gives the deployer no resource permissions.

Use the private state bucket in `v2-fin-observatory`. Run `terraform init -lockfile=readonly`, `terraform validate` and `terraform plan` from here. Compare the numeric repository ID and both [workflow claims](https://docs.github.com/en/actions/reference/security/oidc) with the reviewed caller and reusable workflow. Keep the environment restricted to the branch named `v2`.

The environment secrets `WIF_PROVIDER` and `WIF_SA` hold the provider name and service account email from the outputs. No account key is needed. Verify authentication on the push run separately from resource authorization. Check the provider and account before granting registry or service access.
