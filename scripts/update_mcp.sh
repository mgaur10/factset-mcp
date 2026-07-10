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
# update_mcp.sh
# =============================================================================
# Updates the toolspec for an already-registered FactSet MCP server.
# Run this whenever FactSet releases new tools or you change toolspec.json.
#
# Usage: ./update_mcp.sh <PROJECT_ID> [REGION]
# =============================================================================

set -euo pipefail

PROJECT_ID="${1:?Error: PROJECT_ID is required. Usage: ./update_mcp.sh PROJECT_ID [REGION]}"
REGION="${2:-us-central1}"
SERVER_NAME="factset-ai-ready-data-mcp"
TOOLSPEC_FILE="$(dirname "$0")/../toolspec.json"

if [[ ! -f "${TOOLSPEC_FILE}" ]]; then
  echo "Error: toolspec.json not found at ${TOOLSPEC_FILE}"
  exit 1
fi

echo "Updating FactSet MCP toolspec in Agent Registry..."
echo "  Project:  ${PROJECT_ID}"
echo "  Region:   ${REGION}"
echo "  Server:   ${SERVER_NAME}"
echo ""

gcloud agent-registry services update "${SERVER_NAME}" \
  --project="${PROJECT_ID}" \
  --location="${REGION}" \
  --mcp-server-spec-content="${TOOLSPEC_FILE}"

echo "✅ Toolspec updated successfully."
