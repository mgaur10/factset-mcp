#!/usr/bin/env bash
# Copyright 2024 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# This code is for PoC environment only.
# This demo code is not built for production workload.

# =============================================================================
# store_secrets.sh
# =============================================================================
# Securely stores FactSet OAuth credentials in Google Cloud Secret Manager.
# Usage: ./store_secrets.sh <PROJECT_ID> [--client-id <id>] [--client-secret <secret>]
#
# If --client-id and --client-secret are not provided, the script will prompt
# interactively (credentials are never echoed to terminal or stored in history).
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Args & defaults
# ---------------------------------------------------------------------------
PROJECT_ID="${1:?Error: PROJECT_ID is required. Usage: ./store_secrets.sh PROJECT_ID}"
CLIENT_ID_SECRET_NAME="factset-oauth-client-id"
CLIENT_SECRET_SECRET_NAME="factset-oauth-client-secret"
CLIENT_ID=""
CLIENT_SECRET=""

# Parse optional flags
shift
while [[ $# -gt 0 ]]; do
  case "$1" in
    --client-id)    CLIENT_ID="$2";     shift 2 ;;
    --client-secret) CLIENT_SECRET="$2"; shift 2 ;;
    *) echo "Unknown flag: $1"; exit 1 ;;
  esac
done

# ---------------------------------------------------------------------------
# Interactive credential prompts if not provided via flags
# ---------------------------------------------------------------------------
if [[ -z "$CLIENT_ID" ]]; then
  echo -n "Enter FactSet OAuth Client ID: "
  read -rs CLIENT_ID
  echo ""
fi

if [[ -z "$CLIENT_SECRET" ]]; then
  echo -n "Enter FactSet OAuth Client Secret: "
  read -rs CLIENT_SECRET
  echo ""
fi

if [[ -z "$CLIENT_ID" || -z "$CLIENT_SECRET" ]]; then
  echo "Error: Both Client ID and Client Secret must be provided."
  exit 1
fi

# ---------------------------------------------------------------------------
# Enable Secret Manager API if not already enabled
# ---------------------------------------------------------------------------
echo "Ensuring Secret Manager API is enabled..."
gcloud services enable secretmanager.googleapis.com --project="${PROJECT_ID}" --quiet

# ---------------------------------------------------------------------------
# Create or update the Client ID secret
# ---------------------------------------------------------------------------
echo "Storing FactSet Client ID in Secret Manager..."
if gcloud secrets describe "${CLIENT_ID_SECRET_NAME}" --project="${PROJECT_ID}" &>/dev/null; then
  echo "Secret '${CLIENT_ID_SECRET_NAME}' already exists — adding a new version..."
  echo -n "${CLIENT_ID}" | gcloud secrets versions add "${CLIENT_ID_SECRET_NAME}" \
    --data-file=- \
    --project="${PROJECT_ID}"
else
  echo "Creating secret '${CLIENT_ID_SECRET_NAME}'..."
  echo -n "${CLIENT_ID}" | gcloud secrets create "${CLIENT_ID_SECRET_NAME}" \
    --replication-policy="automatic" \
    --data-file=- \
    --project="${PROJECT_ID}"
fi

# ---------------------------------------------------------------------------
# Create or update the Client Secret secret
# ---------------------------------------------------------------------------
echo "Storing FactSet Client Secret in Secret Manager..."
if gcloud secrets describe "${CLIENT_SECRET_SECRET_NAME}" --project="${PROJECT_ID}" &>/dev/null; then
  echo "Secret '${CLIENT_SECRET_SECRET_NAME}' already exists — adding a new version..."
  echo -n "${CLIENT_SECRET}" | gcloud secrets versions add "${CLIENT_SECRET_SECRET_NAME}" \
    --data-file=- \
    --project="${PROJECT_ID}"
else
  echo "Creating secret '${CLIENT_SECRET_SECRET_NAME}'..."
  echo -n "${CLIENT_SECRET}" | gcloud secrets create "${CLIENT_SECRET_SECRET_NAME}" \
    --replication-policy="automatic" \
    --data-file=- \
    --project="${PROJECT_ID}"
fi

# ---------------------------------------------------------------------------
# Clear credentials from memory (best effort)
# ---------------------------------------------------------------------------
CLIENT_ID=""
CLIENT_SECRET=""

# ---------------------------------------------------------------------------
# Verify secrets exist
# ---------------------------------------------------------------------------
echo ""
echo "Verifying secrets..."
gcloud secrets describe "${CLIENT_ID_SECRET_NAME}" --project="${PROJECT_ID}" \
  --format="table(name, createTime, replication.automatic)"
gcloud secrets describe "${CLIENT_SECRET_SECRET_NAME}" --project="${PROJECT_ID}" \
  --format="table(name, createTime, replication.automatic)"

echo ""
echo "✅ FactSet credentials stored securely in Secret Manager (project: ${PROJECT_ID})."
echo "   Secret: ${CLIENT_ID_SECRET_NAME}"
echo "   Secret: ${CLIENT_SECRET_SECRET_NAME}"
echo ""
echo "Next step: Grant your agent service account access using scripts/iam_setup.sh"
