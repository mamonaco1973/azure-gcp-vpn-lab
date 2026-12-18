#!/bin/bash
# ==============================================================================
# gcp.sh — curl the Azure VM from the GCP VM, across the VPN
#
# The command runs on the GCP VM over SSH through IAP (the VM has no public
# IP). The answer comes from the Azure VM's private IP.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
source ./lab-common.sh

az_ip=$(tf_out azure_vm_ip)
gcp_ip=$(tf_out gcp_vm_ip)

echo "NOTE: Azure VM instance is ${az_ip}."
echo "NOTE: GCP VM instance is ${gcp_ip}."
echo "NOTE: On the GCP VM instance: curl http://${az_ip}/"
echo ""

gcp_run "$(tf_out gcp_vm_name)" "$(tf_out gcp_zone)" \
  "curl -s -m 5 http://${az_ip}/ || echo 'ERROR: no answer from ${az_ip}'" |
  sed '/^$/d'
