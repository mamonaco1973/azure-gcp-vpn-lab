#!/bin/bash
# ==============================================================================
# check_env.sh — confirm tools, Azure login and GCP login
#
# Azure: a service principal in ARM_CLIENT_ID, ARM_CLIENT_SECRET,
#        ARM_SUBSCRIPTION_ID and ARM_TENANT_ID, which Terraform's azurerm
#        provider reads too.
# GCP: the service account key in ./credentials.json, which Terraform's
#      google provider reads too.
# ==============================================================================

cd "$(dirname "$0")"

echo "NOTE: Validating that required commands are found in your PATH."
commands=("az" "gcloud" "terraform" "jq")

all_found=true
for cmd in "${commands[@]}"; do
  if ! command -v "$cmd" &> /dev/null; then
    echo "ERROR: $cmd is not found in the current PATH."
    all_found=false
  else
    echo "NOTE: $cmd is found in the current PATH."
  fi
done

if [ "$all_found" = true ]; then
  echo "NOTE: All required commands are available."
else
  echo "ERROR: One or more commands are missing."
  exit 1
fi

# ------------------------------------------------------------------------------
# Azure service principal login
# ------------------------------------------------------------------------------

echo "NOTE: Validating that required environment variables are set."
required_vars=("ARM_CLIENT_ID" "ARM_CLIENT_SECRET" "ARM_SUBSCRIPTION_ID" "ARM_TENANT_ID")

all_set=true
for var in "${required_vars[@]}"; do
  if [ -z "${!var}" ]; then
    echo "ERROR: $var is not set or is empty."
    all_set=false
  else
    echo "NOTE: $var is set."
  fi
done

if [ "$all_set" != true ]; then
  echo "ERROR: One or more environment variables are missing."
  exit 1
fi

echo "NOTE: Logging in to Azure using Service Principal..."
if ! az login --service-principal \
    --username "$ARM_CLIENT_ID" \
    --password "$ARM_CLIENT_SECRET" \
    --tenant "$ARM_TENANT_ID" > /dev/null 2>&1; then
  echo "ERROR: Azure login failed. Verify credentials and environment variables."
  exit 1
fi
az account set --subscription "$ARM_SUBSCRIPTION_ID"
echo "NOTE: Successfully logged into Azure."

# ------------------------------------------------------------------------------
# GCP service account login and APIs
# ------------------------------------------------------------------------------

if [[ ! -f "./credentials.json" ]]; then
  echo "ERROR: The file './credentials.json' does not exist."
  exit 1
fi

source ./lab-common.sh

echo "NOTE: Logging in to GCP with the service account in credentials.json."
if ! gcloud auth activate-service-account --key-file="./credentials.json" > /dev/null 2>&1; then
  echo "ERROR: GCP login failed. Check credentials.json."
  exit 1
fi
gcloud config set project "${PROJECT_ID}" > /dev/null 2>&1
echo "NOTE: Successfully logged into GCP project ${PROJECT_ID}."

echo "NOTE: Enabling the Compute Engine and IAP APIs."
gcloud services enable compute.googleapis.com iap.googleapis.com
