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
# register_mcp.sh
# =============================================================================
# Registers the FactSet AI-Ready Data MCP server in Google Cloud Agent Registry.
#
# Usage: ./register_mcp.sh <PROJECT_ID> [REGION]
#
# REGION defaults to "us-central1". Note: "us" and "eu" multi-region locations
# are NOT supported for external MCP server registration.
# =============================================================================

set -euo pipefail

PROJECT_ID="${1:?Error: PROJECT_ID is required. Usage: ./register_mcp.sh PROJECT_ID [REGION]}"
REGION="${2:-us-central1}"
SERVER_NAME="factset-ai-ready-data-mcp"
MCP_SERVER_URL="https://mcp.factset.com/content/v1"
TOOLSPEC_FILE="$(dirname "$0")/../toolspec.json"

# ---------------------------------------------------------------------------
# Validate toolspec file exists and is valid JSON
# ---------------------------------------------------------------------------
if [[ ! -f "${TOOLSPEC_FILE}" ]]; then
  echo "Error: toolspec.json not found at ${TOOLSPEC_FILE}"
  echo "  Expected location: extensions/factset-mcp/toolspec.json"
  exit 1
fi

if ! python3 -c "import json, sys; json.load(open('${TOOLSPEC_FILE}'))" 2>/dev/null; then
  echo "Error: toolspec.json is not valid JSON. Please validate the file."
  exit 1
fi

# Validate toolspec size (Agent Registry limit: 10KB)
TOOLSPEC_SIZE=$(wc -c < "${TOOLSPEC_FILE}")
if [[ ${TOOLSPEC_SIZE} -gt 10240 ]]; then
  echo "Error: toolspec.json exceeds the 10KB Agent Registry limit (current: ${TOOLSPEC_SIZE} bytes)."
  echo "Please reduce the number of tools or shorten descriptions."
  exit 1
fi

echo "Toolspec validated ✓ (${TOOLSPEC_SIZE} bytes)"

# ---------------------------------------------------------------------------
# Enable required APIs
# ---------------------------------------------------------------------------
echo "Ensuring required APIs are enabled..."
gcloud services enable \
  agentregistry.googleapis.com \
  --project="${PROJECT_ID}" \
  --quiet

# ---------------------------------------------------------------------------
# Check if the server is already registered
# ---------------------------------------------------------------------------
if gcloud agent-registry services describe "${SERVER_NAME}" \
    --project="${PROJECT_ID}" \
    --location="${REGION}" &>/dev/null; then
  echo "⚠️  MCP server '${SERVER_NAME}' already exists in Agent Registry."
  echo "   Use scripts/update_mcp.sh to update the toolspec."
  echo ""
  gcloud agent-registry services describe "${SERVER_NAME}" \
    --project="${PROJECT_ID}" \
    --location="${REGION}"
  exit 0
fi

# ---------------------------------------------------------------------------
# Register the FactSet MCP server
# ---------------------------------------------------------------------------
echo ""
echo "Registering FactSet MCP server in Agent Registry..."
echo "  Project:    ${PROJECT_ID}"
echo "  Region:     ${REGION}"
echo "  Server:     ${SERVER_NAME}"
echo "  Endpoint:   ${MCP_SERVER_URL}"
echo ""

gcloud agent-registry services create "${SERVER_NAME}" \
  --project="${PROJECT_ID}" \
  --location="${REGION}" \
  --mcp-server-url="${MCP_SERVER_URL}" \
  --mcp-server-spec-content="${TOOLSPEC_FILE}"

# ---------------------------------------------------------------------------
# Verify registration
# ---------------------------------------------------------------------------
echo ""
echo "Verifying registration..."
gcloud agent-registry services describe "${SERVER_NAME}" \
  --project="${PROJECT_ID}" \
  --location="${REGION}"

echo ""
echo "✅ FactSet MCP server registered successfully!"
echo ""
echo "   Registry name: ${SERVER_NAME}"
echo "   Location:      ${REGION}"
echo "   Project:       ${PROJECT_ID}"
echo ""
echo "Next steps:"
echo "  1. Grant agent service account Agent Registry viewer role: scripts/iam_setup.sh"
echo "  2. Deploy your ADK agent: agent/agent.py"
echo "  3. Verify end-to-end: scripts/verify_registration.sh"
