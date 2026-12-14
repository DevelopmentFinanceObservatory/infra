# Isolated v2 prerequisites

Apply only after approval. Run `terraform init -lockfile=readonly`, `terraform validate` and `terraform plan` here with v2 maintainer access. Keep the existing logging and monitoring APIs enabled. Confirm the deployer from the identity root exists. Check that the generated auth file exclusion in [APIs #809](https://github.com/DevelopmentFinanceObservatory/apis/pull/809) has reached v2 before granting registry access.

The registry writer can publish images in this project. Pin the Data Commons image by digest. Cloud Run permissions belong to the API root. The unused AI deployer and planner identities satisfy shared stack lookups without trusting any external workflow.

The applier account is the IAM database user used by the SQL provider aliases. It has `roles/cloudsql.instanceUser` only. An authorized v2 operator needs permission to impersonate that specific account for the SQL statements. Check access before planning the platform. Keep Terraform state access with the operator. No dev or production applier should receive a grant here.
