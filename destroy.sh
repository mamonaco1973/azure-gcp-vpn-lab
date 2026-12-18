#!/bin/bash
# ==============================================================================
# destroy.sh — tear down the Azure <-> GCP site-to-site VPN lab
#
# Terraform owns everything the lab built on both clouds. A last check lists
# anything named azure-gcp-vpn that is still there.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
./check_env.sh > /dev/null
source ./lab-common.sh

echo "NOTE: Destroying the Azure <-> GCP site-to-site VPN lab."

cd 01-vpn
terraform init
terraform destroy -auto-approve
cd ..

# ==============================================================================
# VERIFY
# ==============================================================================

echo "NOTE: Checking for anything the lab left behind."

gf='--filter=name~^azure-gcp-vpn --format=value(name)'

left=$(
  {
    if [[ "$(az group exists -n azure-gcp-vpn-rg)" == "true" ]]; then
      echo "azure-gcp-vpn-rg"
    fi
    gcloud compute instances list ${gf}
    gcloud compute vpn-tunnels list ${gf}
    gcloud compute vpn-gateways list ${gf}
    gcloud compute external-vpn-gateways list ${gf}
    gcloud compute routers list ${gf}
    gcloud compute networks list ${gf}
  } 2>/dev/null | tr '\t' '\n' | sed '/^$/d'
)

if [[ -n "${left}" ]]; then
  echo "ERROR: Still present:"
  sed 's/^/       /' <<<"${left}"
  exit 1
fi

echo "NOTE: Teardown complete."
