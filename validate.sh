#!/bin/bash
# ==============================================================================
# validate.sh — prove the VPN from both clouds
#
#   Tunnels   Azure's status for each connection (Connected), GCP's for each
#             tunnel (ESTABLISHED) and each Cloud Router BGP session (UP),
#             and the GCP BGP peers the Azure gateway has up (its two
#             instances also peer with each other; those are left out).
#   Routes    what each side learned from the other over BGP.
#   Traffic   from each VM to the other VM's private IP: a ping and an HTTP
#             request, which must answer "Hello from" the other cloud.
#
# Commands run on the VMs through Run Command (Azure) and SSH over IAP
# (GCP): neither VM has a public IP.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
source ./lab-common.sh

rg=$(tf_out azure_resource_group)
az_vm=$(tf_out azure_vm_name)
az_ip=$(tf_out azure_vm_ip)
az_gw=$(tf_out azure_gateway)
gcp_vm=$(tf_out gcp_vm_name)
gcp_ip=$(tf_out gcp_vm_ip)
zone=$(tf_out gcp_zone)
region=$(tf_out gcp_region)
router=$(tf_out gcp_router)

pass=0
fail=0

row() {
  local check=$1 result=$2 ok=$3
  if [[ "${ok}" == "yes" ]]; then
    pass=$((pass + 1)); printf "%-24s %-36s %s\n" "${check}" "${result}" "PASS"
  else
    fail=$((fail + 1)); printf "%-24s %-36s %s\n" "${check}" "${result}" "FAIL"
  fi
}

echo ""
echo "============================================================"
echo "Azure <-> GCP Site-to-Site VPN Lab - Validation Output"
echo "============================================================"
echo ""
printf "NOTE: %-7s %-14s %s\n" "Azure:" "172.16.0.0/16" "VM ${az_ip}"
printf "NOTE: %-7s %-14s %s\n" "GCP:" "10.0.0.0/16" "VM ${gcp_ip}"
echo "NOTE: 2 tunnels, BGP on each."
echo ""
printf "%-24s %-36s %s\n" "Check" "Result" ""
printf "%-24s %-36s %s\n" "-----" "------" ""

# ------------------------------------------------------------------------------
# Tunnels and BGP, both sides
# ------------------------------------------------------------------------------

for c in $(tf_json azure_connections | jq -r '.[]'); do
  status=$(az network vpn-connection show -g "${rg}" -n "${c}" --query connectionStatus -o tsv)
  row "Azure connection ${c##*-tunnel}" "${status}" "$([[ ${status} == Connected ]] && echo yes)"
done

for t in $(tf_json gcp_tunnels | jq -r '.[]'); do
  status=$(gcloud compute vpn-tunnels describe "${t}" --region "${region}" --format 'value(status)')
  row "GCP tunnel ${t##*-tunnel}" "${status}" "$([[ ${status} == ESTABLISHED ]] && echo yes)"
done

router_status=$(gcloud compute routers get-status "${router}" --region "${region}" --format json)

while read -r name status; do
  row "GCP BGP peer ${name##*-tunnel}" "${status}" "$([[ ${status} == UP ]] && echo yes)"
done < <(jq -r '.result.bgpPeerStatus[] | "\(.name) \(.status)"' <<<"${router_status}" | sort -V)

az_peers=$(az network vnet-gateway list-bgp-peer-status -g "${rg}" -n "${az_gw}" \
  --query "value[?state=='Connected' && starts_with(neighbor, '169.254.')].neighbor" -o tsv |
  sort -uV | tr '\n' ' ' | sed 's/ $//')
row "Azure BGP peers up" "${az_peers:-none}" \
  "$([[ ${az_peers} == *169.254.21.2* && ${az_peers} == *169.254.22.2* ]] && echo yes)"

# ------------------------------------------------------------------------------
# Routes learned over BGP
# ------------------------------------------------------------------------------

az_learned=$(az network vnet-gateway list-learned-routes -g "${rg}" -n "${az_gw}" \
  --query "value[?origin=='EBgp'].network" -o tsv | sort -u | tr '\n' ' ' | sed 's/ $//')
row "Azure learned via BGP" "${az_learned:-nothing}" \
  "$([[ ${az_learned} == *10.0.* ]] && echo yes)"

gcp_learned=$(jq -r '[.result.bestRoutesForRouter[]?.destRange] | unique | join(" ")' <<<"${router_status}")
row "GCP learned via BGP" "${gcp_learned:-nothing}" \
  "$([[ ${gcp_learned} == *172.16.0.0/16* ]] && echo yes)"

# ------------------------------------------------------------------------------
# Traffic, both directions
# ------------------------------------------------------------------------------
#
# probe TARGET prints two lines:
#   PING <received>/<sent> <avg ms>
#   HTTP <page text>
# ------------------------------------------------------------------------------

probe() {
  cat <<PROBE
p=\$(ping -c 3 -W 2 $1 2>&1)
rx=\$(echo "\$p" | sed -n 's/.* \([0-9]*\) received.*/\1/p')
avg=\$(echo "\$p" | sed -n 's|.*= [0-9.]*/\([0-9.]*\)/.*|\1|p')
echo "PING \${rx:-0}/3 \${avg:--}"
echo "HTTP \$(curl -s -m 5 http://$1/ || echo none)"
PROBE
}

check_traffic() {
  local label=$1 out=$2 want=$3
  local ping http rx avg
  ping=$(grep '^PING ' <<<"${out}" || true)
  http=$(grep '^HTTP ' <<<"${out}" | sed 's/^HTTP //' || true)
  rx=$(awk '{print $2}' <<<"${ping}")
  avg=$(awk '{print $3}' <<<"${ping}")

  row "${label} ping" "${rx:-0/3} replies, ${avg:--} ms" \
    "$([[ ${rx:-0} != 0/3 && -n ${rx} ]] && echo yes)"
  row "${label} HTTP" "${http:-no answer}" \
    "$([[ ${http} == "${want}" ]] && echo yes)"
}

az_out=$(az_run "${rg}" "${az_vm}" "$(probe "${gcp_ip}")" || true)
check_traffic "Azure -> GCP" "${az_out}" "Hello from GCP"

gcp_out=$(gcp_run "${gcp_vm}" "${zone}" "$(probe "${az_ip}")" || true)
check_traffic "GCP -> Azure" "${gcp_out}" "Hello from Azure"

echo ""
if [[ ${fail} -eq 0 ]]; then
  echo "NOTE: All ${pass} checks passed."
else
  echo "ERROR: ${fail} of $((pass + fail)) checks failed."
  exit 1
fi
