#!/usr/bin/env bash
# Checks that the Terraform module and template.yaml create the same resources,
# names, policies and tags. Run from anywhere; needs Python 3 with PyYAML and
# Terraform >= 1.7. No AWS access needed: the AWS provider is mocked.
set -euo pipefail
cd "$(dirname "$0")/.."

rendered="$(mktemp)"
trap 'rm -f "$rendered"' EXIT
python3 scripts/render_template.py > "$rendered"
if ! diff -u tests/expected.json "$rendered"; then
  echo "tests/expected.json is stale: run python3 scripts/render_template.py > tests/expected.json" >&2
  exit 1
fi

terraform init -backend=false -input=false > /dev/null
terraform test
