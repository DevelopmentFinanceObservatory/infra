# Isolated v2 rehearsal

This root runs one fixture journey in a Cloud Run job in `v2-fin-observatory`. The job has no public endpoint and its runtime identity receives no IAM grants. Keep production data, credentials and the private evaluation archive out of the image. This check covers the question, dataset version and chart journey. Step 1 still needs its separate database and traffic checks.

## Bootstrap

A v2 project maintainer runs this root from this directory. The shared dev and production workflows do not manage its state or receive access to the project. Set up the private GCS state bucket `tf-state-v2-fin-observatory` first. Enable Artifact Registry, Cloud Run, IAM, IAM Credentials and the Security Token Service in the v2 project.

1. Run `terraform init -lockfile=readonly` and `terraform plan -out=/tmp/v2-bootstrap.tfplan` without `bootstrap_image`. Review the repository, identity and federation changes. Apply the reviewed plan with `terraform apply /tmp/v2-bootstrap.tfplan`.
2. Build the fixture image for Linux AMD64 from a clean checkout of the reviewed API commit. Push it to `northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/rehearsal/apis`. Copy the registry digest into the locally ignored `terraform.tfvars` as `bootstrap_image = "northamerica-northeast1-docker.pkg.dev/v2-fin-observatory/rehearsal/apis@sha256:<digest>"`, replacing `<digest>` with the 64 hexadecimal digits.
3. Run `terraform plan -out=/tmp/v2-job.tfplan`. Check that it adds one job and one job-level IAM grant. Apply the reviewed plan with `terraform apply /tmp/v2-job.tfplan`. Keep the initial image reference in the local variables file. Removing it would request deletion of the protected job.

## Verify and repeat

Use `terraform output -raw workload_identity_provider` and `terraform output -raw service_account` for the GitHub Actions identity. Only pushes to the protected `apis` branch `v2` running `.github/workflows/rehearsal.yml` can exchange a GitHub token. The deployer can publish to the rehearsal repository, attach only the rehearsal runtime account and update and execute the rehearsal job. CI manages the image digest after bootstrap.

Run this command to verify the current image. Check the execution result and fixture assertions before recording timings.

```sh
gcloud run jobs execute v2-rehearsal --wait \
  --project=v2-fin-observatory --region=northamerica-northeast1
```

To back out a failed deployment, pause the deploy step, select the last verified digest in the same repository and run `gcloud run jobs update v2-rehearsal --project=v2-fin-observatory --region=northamerica-northeast1 --image="$IMAGE"` with the complete digest reference in `IMAGE`. Then execute the job again. The job has no schedule and no automatic retries.
