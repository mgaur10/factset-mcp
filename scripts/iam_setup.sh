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
# iam_setup.sh
# =============================================================================
# Grants the Vertex AI Agent Engine managed service identity the minimal IAM
# roles required to run the FactSet financial research agent.
#
# Agent Engine managed identity format:
#   service-{PROJECT_NUMBER}@gcp-sa-aiplatform-re.iam.gserviceaccount.com
#
# This SA is automatically created when aiplatform.googleapis.com is enabled.
# No custom service account or SA key file is needed.
#
# Usage:
#   ./iam_setup.sh <PROJECT_ID> [STAGING_BUCKET_NAME]
#
# Example:
#   ./iam_setup.sh YOUR_PROJECT_ID YOUR_PROJECT_ID-agent-engine-staging
#
# Arguments:
#   PROJECT_ID           Required. Your GCP project ID.
#   STAGING_BUCKET_NAME  Optional. GCS bucket for Agent Engine artifacts.
#                        If provided, grants the Agent Engine SA objectAdmin.
# =============================================================================

set -euo pipefail

PROJECT_ID="${1:?Error: PROJECT_ID is required. Usage: ./iam_setup.sh PROJECT_ID [STAGING_BUCKET]}"
STAGING_BUCKET="${2:-}"

# ---------------------------------------------------------------------------
# Resolve project number → construct Agent Engine managed SA email
# ---------------------------------------------------------------------------
echo "Resolving project number for: ${PROJECT_ID}..."
PROJECT_NUMBER=$(gcloud projects describe "${PROJECT_ID}" \
  --format="value(projectNumber)" 2>/dev/null)

if [[ -z "${PROJECT_NUMBER}" ]]; then
  echo "❌ Error: Could not resolve project number for '${PROJECT_ID}'."
  echo "   Ensure you have 'resourcemanager.projects.get' permission and the project exists."
  exit 1
fi

AGENT_ENGINE_SA="service-${PROJECT_NUMBER}@gcp-sa-aiplatform-re.iam.gserviceaccount.com"

echo ""
echo "Agent Engine managed identity:"
echo "  ${AGENT_ENGINE_SA}"
echo ""
echo "Granting IAM roles..."
echo ""

# ---------------------------------------------------------------------------
# Ensure required APIs are enabled
# ---------------------------------------------------------------------------
echo "[0/5] Enabling required GCP APIs..."
gcloud services enable \
  aiplatform.googleapis.com \
  secretmanager.googleapis.com \
  agentregistry.googleapis.com \
  storage.googleapis.com \
  --project="${PROJECT_ID}" \
  --quiet
echo "  ✅ APIs enabled"

# ---------------------------------------------------------------------------
# 1 & 2. Secret Manager — scoped to the two FactSet secrets only
#         The Agent Engine SA can read ONLY these two secrets, not all
#         secrets in the project (principle of least privilege).
# ---------------------------------------------------------------------------
echo ""
echo "[1/5] Granting Secret Accessor on factset-oauth-client-id..."
gcloud secrets add-iam-policy-binding factset-oauth-client-id \
  --member="serviceAccount:${AGENT_ENGINE_SA}" \
  --role="roles/secretmanager.secretAccessor" \
  --project="${PROJECT_ID}" \
  --quiet
echo "  ✅ Done"

echo ""
echo "[2/5] Granting Secret Accessor on factset-oauth-client-secret..."
gcloud secrets add-iam-policy-binding factset-oauth-client-secret \
  --member="serviceAccount:${AGENT_ENGINE_SA}" \
  --role="roles/secretmanager.secretAccessor" \
  --project="${PROJECT_ID}" \
  --quiet
echo "  ✅ Done"

# ---------------------------------------------------------------------------
# 3. Agent Registry — viewer only (read tool definitions, cannot modify)
# ---------------------------------------------------------------------------
echo ""
echo "[3/5] Granting Agent Registry Viewer (project-level)..."
gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="serviceAccount:${AGENT_ENGINE_SA}" \
  --role="roles/agentregistry.viewer" \
  --quiet
echo "  ✅ Done"

# ---------------------------------------------------------------------------
# 4. Vertex AI — Agent Engine needs to make Gemini API calls via Vertex AI
# ---------------------------------------------------------------------------
echo ""
echo "[4/5] Granting Vertex AI User (project-level, for Gemini calls)..."
gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="serviceAccount:${AGENT_ENGINE_SA}" \
  --role="roles/aiplatform.user" \
  --quiet
echo "  ✅ Done"

# ---------------------------------------------------------------------------
# 5. Staging Bucket — required for Agent Engine to store deployment artifacts
# ---------------------------------------------------------------------------
echo ""
if [[ -n "${STAGING_BUCKET}" ]]; then
  echo "[5/5] Granting Storage Object Admin on gs://${STAGING_BUCKET}..."
  gsutil iam ch \
    "serviceAccount:${AGENT_ENGINE_SA}:roles/storage.objectAdmin" \
    "gs://${STAGING_BUCKET}"
  echo "  ✅ Done"
else
  echo "[5/5] No STAGING_BUCKET provided — skipping bucket IAM."
  echo "  ℹ️  If deploying via deploy.py, create a GCS bucket and re-run:"
  echo "     ./iam_setup.sh ${PROJECT_ID} YOUR_BUCKET_NAME"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "✅ Agent Engine IAM setup complete."
echo ""
echo "┌─────────────────────────────────────────────────────────────────┐"
echo "│  Agent Engine managed identity:                                  │"
echo "│  ${AGENT_ENGINE_SA}"
echo "│                                                                  │"
echo "│  Roles granted:                                                  │"
echo "│  • secretmanager.secretAccessor  → factset-oauth-client-id      │"
echo "│  • secretmanager.secretAccessor  → factset-oauth-client-secret  │"
echo "│  • agentregistry.viewer          → project (${PROJECT_ID})      │"
echo "│  • aiplatform.user               → project                      │"
if [[ -n "${STAGING_BUCKET}" ]]; then
echo "│  • storage.objectAdmin           → gs://${STAGING_BUCKET}       │"
fi
echo "└─────────────────────────────────────────────────────────────────┘"
echo ""
echo "Next: Deploy the agent to Agent Engine:"
echo "  export GCP_PROJECT_ID=${PROJECT_ID}"
echo "  export AGENT_STAGING_BUCKET=${STAGING_BUCKET:-YOUR_BUCKET_NAME}"
echo "  cd agent/ && python deploy.py --deploy"
