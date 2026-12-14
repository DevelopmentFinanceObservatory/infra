#!/usr/bin/env bash
# Run after terraform init -backend=false. Only mocked plans are inspected.
set -euo pipefail
cd "$(dirname "$0")/.."
terraform test -test-directory=tests/readonly -var-file=readonly.tfvars -json -verbose |
    jq -n -e -f tests/readonly/check.jq
