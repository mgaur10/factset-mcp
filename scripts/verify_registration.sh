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
# verify_registration.sh
# =============================================================================
# Verifies that the FactSet MCP server is correctly registered in Agent Registry
# and that its toolspec is accessible.
#
# Usage: ./verify_registration.sh <PROJECT_ID> [REGION]
# =============================================================================

set -euo pipefail

PROJECT_ID="${1:?Error: PROJECT_ID is required}"
REGION="${2:-us-central1}"
SERVER_NAME="factset-ai-ready-data-mcp"

echo "🔍 Verifying FactSet MCP registration in Agent Registry..."
echo "   Project: ${PROJECT_ID}"
echo "   Region:  ${REGION}"
echo ""

# ---------------------------------------------------------------------------
# 1. Check registry entry exists
# ---------------------------------------------------------------------------
echo "[1/3] Checking Agent Registry entry..."
if ! gcloud agent-registry services describe "${SERVER_NAME}" \
    --project="${PROJECT_ID}" \
    --location="${REGION}" \
    --format="table(name, createTime, updateTime)" 2>/dev/null; then
  echo "❌ FAILED: '${SERVER_NAME}' not found in Agent Registry."
  echo "   Run: ./scripts/register_mcp.sh ${PROJECT_ID} ${REGION}"
  exit 1
fi
echo "   ✅ Registry entry found."

# ---------------------------------------------------------------------------
# 2. Verify toolspec is attached
# ---------------------------------------------------------------------------
echo ""
echo "[2/3] Verifying toolspec content..."
TOOL_COUNT=$(gcloud agent-registry services describe "${SERVER_NAME}" \
    --project="${PROJECT_ID}" \
    --location="${REGION}" \
    --format="json" | python3 -c "
import json, sys
data = json.load(sys.stdin)
tools = data.get('mcpServerSpec', {}).get('tools', [])
print(len(tools))
" 2>/dev/null || echo "0")

if [[ "${TOOL_COUNT}" -eq 0 ]]; then
  echo "❌ FAILED: Toolspec has no tools or is missing."
  echo "   Run: ./scripts/update_mcp.sh ${PROJECT_ID} ${REGION}"
  exit 1
fi
echo "   ✅ Toolspec contains ${TOOL_COUNT} tool(s)."

# ---------------------------------------------------------------------------
# 3. List registered tools
# ---------------------------------------------------------------------------
echo ""
echo "[3/3] Registered FactSet MCP tools:"
gcloud agent-registry services describe "${SERVER_NAME}" \
    --project="${PROJECT_ID}" \
    --location="${REGION}" \
    --format="json" | python3 -c "
import json, sys
data = json.load(sys.stdin)
tools = data.get('mcpServerSpec', {}).get('tools', [])
for i, tool in enumerate(tools, 1):
    print(f'  {i:2d}. {tool[\"name\"]:40s} {tool.get(\"description\", \"\")[:60]}...')
" 2>/dev/null

echo ""
echo "✅ Agent Registry verification PASSED."
echo ""
echo "Next: Test MCP connectivity with: ./scripts/test_mcp_connection.sh"
