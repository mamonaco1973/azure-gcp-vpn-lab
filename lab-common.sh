# ==============================================================================
# lab-common.sh — helpers sourced by the lab's scripts
#
# Both VMs are private with no internet path, so commands reach them through
# each cloud's own access path:
#
#   az_run    Azure Run Command (RunShellScript) through the VM agent
#   gcp_run   SSH through IAP's TCP forwarding, with the key Terraform made
#
# Each prints the command's standard output only.
# ==============================================================================

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PROJECT_ID="$(jq -r '.project_id' "${LAB_DIR}/credentials.json" 2>/dev/null || true)"
export CLOUDSDK_CORE_PROJECT="${PROJECT_ID}"

tf_out() { terraform -chdir="${LAB_DIR}/01-vpn" output -raw "$1"; }
tf_json() { terraform -chdir="${LAB_DIR}/01-vpn" output -json "$1"; }

# az_run RESOURCE_GROUP VM SCRIPT
az_run() {
  local rg=$1 vm=$2 script=$3 msg err
  # stderr goes to a file: on a terminal az draws a "Running .." spinner there.
  err=$(mktemp)
  if ! msg=$(az vm run-command invoke -g "${rg}" -n "${vm}" \
      --command-id RunShellScript --scripts "${script}" \
      --query "value[0].message" -o tsv 2>"${err}"); then
    cat "${err}" >&2
    rm -f "${err}"
    return 1
  fi
  rm -f "${err}"
  sed -n '/^\[stdout\]/,/^\[stderr\]/p' <<<"${msg}" | sed '1d;$d'
}

# gcp_run VM ZONE SCRIPT
#
# gcloud's IAP SSH sometimes fails on its own ("Authentication backend
# unavailable"), so a gcloud error is retried up to three times.
gcp_run() {
  local vm=$1 zone=$2 script=$3 err rc
  # stderr goes to a file: gcloud prints IAP tunnel notices there.
  err=$(mktemp)
  for try in 1 2 3; do
    rc=0
    gcloud compute ssh "vpnlab@${vm}" --zone "${zone}" --tunnel-through-iap \
      --ssh-key-file "${LAB_DIR}/01-vpn/azure-gcp-vpn-key.pem" \
      --strict-host-key-checking=no --quiet --command "${script}" \
      -- -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR 2>"${err}" || rc=$?
    [[ ${rc} -eq 0 ]] && break
    # Retry only gcloud's own errors, not a failing command on the VM.
    grep -q "^ERROR: (gcloud" "${err}" || break
    sleep 5
  done
  [[ ${rc} -ne 0 ]] && cat "${err}" >&2
  rm -f "${err}"
  return ${rc}
}
