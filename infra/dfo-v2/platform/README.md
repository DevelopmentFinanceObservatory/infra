# Isolated v2 platform

This root uses the shared platform stack for one zonal Cloud SQL PostgreSQL 18 instance with two vCPUs, 7.5 GiB of memory and a 300-connection limit. It enables backups, point-in-time recovery and deletion protection. The instance has no public IP. Only `v2-fin-observatory` may create a Private Service Connect endpoint.

## Plan review

Run these checks here without connecting to the state bucket or Google Cloud.

```sh
terraform init -backend=false -lockfile=readonly
terraform validate
terraform test
```

The test uses a mock Google provider. A fresh plan includes two service registrations, one instance, the SQL user for the applier and a script revoking public access to the default database. Check the real state and plan before approving spend. This root provisions no data copies.

The foundation must supply `dfo-infra-applier@v2-fin-observatory.iam.gserviceaccount.com`. This identity runs the SQL provisioning scripts. The DCP root creates the Datasets and Presentation databases and artifact buckets. Use the platform outputs `instance_name`, `connection_name`, `psc_service_attachment_uri` and `dns_name` for the consumer stacks.
