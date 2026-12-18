#!/bin/bash
# ==============================================================================
# azure.sh — curl the GCP VM from the Azure VM, across the VPN
#
# The command runs on the Azure VM through Azure Run Command (the VM has no
# public IP). The answer comes from the GCP VM's private IP.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
source ./lab-common.sh

az_ip=$(tf_out azure_vm_ip)
gcp_ip=$(tf_out gcp_vm_ip)

echo "NOTE: Azure VM instance is ${az_ip}."
echo "NOTE: GCP VM instance is ${gcp_ip}."
echo "NOTE: On the Azure VM instance: curl http://${gcp_ip}/"
echo ""

az_run "$(tf_out azure_resource_group)" "$(tf_out azure_vm_name)" \
  "curl -s -m 5 http://${gcp_ip}/ || echo 'ERROR: no answer from ${gcp_ip}'" |
  sed '/^$/d'
