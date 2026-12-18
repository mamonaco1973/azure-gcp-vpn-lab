#!/bin/bash
# ==============================================================================
# apply.sh — build the Azure <-> GCP site-to-site VPN lab
#
# 01-vpn: Azure VNet + VM + active-active VPN gateway + two connections,
#         GCP VPC + VM + HA VPN gateway + Cloud Router + two tunnels + BGP.
#
# Then waits for both VMs to serve their page and both tunnels and BGP
# sessions to come up, and runs validate.sh. The Azure VPN gateway is most
# of the time: 20-45 minutes.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
./check_env.sh
source ./lab-common.sh

# ==============================================================================
# BUILD
# ==============================================================================

echo "NOTE: Building both networks, both VMs and the VPN."

cd 01-vpn
terraform init
terraform apply -auto-approve
cd ..

rg=$(tf_out azure_resource_group)
az_vm=$(tf_out azure_vm_name)
conns=$(tf_json azure_connections | jq -r '.[]')
gcp_vm=$(tf_out gcp_vm_name)
zone=$(tf_out gcp_zone)
region=$(tf_out gcp_region)
router=$(tf_out gcp_router)
tunnels=$(tf_json gcp_tunnels | jq -r '.[]')

# ==============================================================================
# WAIT FOR THE VMS
# ==============================================================================
#
# Each VM's startup script writes /opt/azure-gcp-vpn/ready once the page is
# up.
# ==============================================================================

ready='test -f /opt/azure-gcp-vpn/ready && echo READY || echo WAITING'

echo "NOTE: Waiting for the Azure VM to serve its page."

for i in $(seq 1 30); do
  if [[ "$(az_run "${rg}" "${az_vm}" "${ready}" 2>/dev/null || true)" == READY* ]]; then
    echo "NOTE: Azure VM is serving its page."
    break
  fi
  if [[ $i -eq 30 ]]; then
    echo "ERROR: Azure VM page not ready after about 15 minutes."
    exit 1
  fi
  sleep 10
done

echo "NOTE: Waiting for the GCP VM to serve its page."

for i in $(seq 1 30); do
  if [[ "$(gcp_run "${gcp_vm}" "${zone}" "${ready}" 2>/dev/null || true)" == READY* ]]; then
    echo "NOTE: GCP VM is serving its page."
    break
  fi
  if [[ $i -eq 30 ]]; then
    echo "ERROR: GCP VM page not ready after about 5 minutes."
    exit 1
  fi
  sleep 10
done

# ==============================================================================
# WAIT FOR THE TUNNELS AND BGP
# ==============================================================================
#
# Azure reports each connection Connected or NotConnected. GCP reports each
# tunnel ESTABLISHED and each Cloud Router BGP peer UP.
# ==============================================================================

echo "NOTE: Waiting for both tunnels and BGP sessions on both sides."

for i in $(seq 1 60); do
  az_up=0
  for c in ${conns}; do
    s=$(az network vpn-connection show -g "${rg}" -n "${c}" --query connectionStatus -o tsv 2>/dev/null || true)
    [[ "${s}" == "Connected" ]] && az_up=$((az_up + 1))
  done
  gcp_up=0
  for t in ${tunnels}; do
    s=$(gcloud compute vpn-tunnels describe "${t}" --region "${region}" --format 'value(status)' 2>/dev/null || true)
    [[ "${s}" == "ESTABLISHED" ]] && gcp_up=$((gcp_up + 1))
  done
  bgp_up=$(gcloud compute routers get-status "${router}" --region "${region}" --format json 2>/dev/null |
    jq '[.result.bgpPeerStatus[]? | select(.status == "UP")] | length' || echo 0)

  echo "NOTE: Azure connections up: ${az_up}/2, GCP tunnels up: ${gcp_up}/2, BGP sessions up: ${bgp_up}/2."
  if [[ "${az_up}" == "2" && "${gcp_up}" == "2" && "${bgp_up}" == "2" ]]; then
    break
  fi
  if [[ $i -eq 60 ]]; then
    echo "ERROR: Tunnels not up after 15 minutes."
    exit 1
  fi
  sleep 15
done

# ==============================================================================
# VALIDATE
# ==============================================================================

./validate.sh
