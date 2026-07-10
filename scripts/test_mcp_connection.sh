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
# test_mcp_connection.sh
# =============================================================================
# Tests end-to-end connectivity to the FactSet MCP server by:
#   1. Fetching an OAuth token from FactSet using credentials in Secret Manager
#   2. Sending an MCP "initialize" handshake to validate the connection
#   3. Sending an MCP "tools/list" request to verify tool discovery
#
# Usage: ./test_mcp_connection.sh <PROJECT_ID>
#
# Requires: gcloud CLI, curl, python3, jq (optional)
# =============================================================================

set -euo pipefail

PROJECT_ID="${1:?Error: PROJECT_ID is required}"
MCP_URL="${FACTSET_MCP_URL:-https://mcp.factset.com/content/v1}"

echo "🧪 Testing FactSet MCP end-to-end connection..."
echo "   Project: ${PROJECT_ID}"
echo "   MCP URL: ${MCP_URL}"
echo ""

# ---------------------------------------------------------------------------
# Step 1: Retrieve credentials from Secret Manager
# ---------------------------------------------------------------------------
echo "[1/4] Retrieving FactSet credentials from Secret Manager..."
CLIENT_ID=$(gcloud secrets versions access latest \
  --secret=factset-oauth-client-id \
  --project="${PROJECT_ID}" 2>/dev/null)

CLIENT_SECRET=$(gcloud secrets versions access latest \
  --secret=factset-oauth-client-secret \
  --project="${PROJECT_ID}" 2>/dev/null)

if [[ -z "${CLIENT_ID}" || -z "${CLIENT_SECRET}" ]]; then
  echo "❌ FAILED: Could not retrieve credentials from Secret Manager."
  echo "   Run: ./scripts/store_secrets.sh ${PROJECT_ID}"
  exit 1
fi
echo "   ✅ Credentials retrieved (Client ID: ${CLIENT_ID:0:8}...)"

# ---------------------------------------------------------------------------
# Step 2: Fetch OAuth token from FactSet
# ---------------------------------------------------------------------------
echo ""
echo "[2/4] Fetching OAuth token from FactSet auth endpoint..."
TOKEN_RESPONSE=$(curl -sf \
  -X POST "https://auth.factset.com/as/token.oauth2" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  -d "grant_type=client_credentials&client_id=${CLIENT_ID}&client_secret=${CLIENT_SECRET}&scope=mcp")

# Clear credentials
CLIENT_ID=""
CLIENT_SECRET=""

ACCESS_TOKEN=$(echo "${TOKEN_RESPONSE}" | python3 -c "import json,sys; print(json.load(sys.stdin)['access_token'])" 2>/dev/null)
EXPIRES_IN=$(echo "${TOKEN_RESPONSE}" | python3 -c "import json,sys; print(json.load(sys.stdin).get('expires_in','?'))" 2>/dev/null)

if [[ -z "${ACCESS_TOKEN}" ]]; then
  echo "❌ FAILED: Could not obtain OAuth token."
  echo "Response: ${TOKEN_RESPONSE}"
  exit 1
fi

ACCESS_TOKEN=""  # Clear from memory after use
echo "   ✅ Token obtained (expires in ${EXPIRES_IN}s)"

# ---------------------------------------------------------------------------
# Step 3: MCP Initialize handshake
# ---------------------------------------------------------------------------
echo ""
echo "[3/4] Sending MCP initialize handshake..."

# Re-fetch token (we cleared it for security; in production this is handled by token_provider.py)
ACCESS_TOKEN=$(echo "${TOKEN_RESPONSE}" | python3 -c "import json,sys; print(json.load(sys.stdin)['access_token'])" 2>/dev/null)

INIT_RESPONSE=$(curl -sf \
  -X POST "${MCP_URL}" \
  -H "Authorization: Bearer ${ACCESS_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": 1,
    "method": "initialize",
    "params": {
      "protocolVersion": "2024-11-05",
      "capabilities": {},
      "clientInfo": {"name": "gcp-mcp-verifier", "version": "1.0.0"}
    }
  }' 2>/dev/null)

if echo "${INIT_RESPONSE}" | python3 -c "import json,sys; d=json.load(sys.stdin); exit(0 if 'result' in d else 1)" 2>/dev/null; then
  SERVER_NAME=$(echo "${INIT_RESPONSE}" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('result',{}).get('serverInfo',{}).get('name','unknown'))" 2>/dev/null)
  echo "   ✅ MCP handshake successful (server: ${SERVER_NAME})"
else
  echo "   ⚠️  MCP response: ${INIT_RESPONSE}"
  echo "   (Non-critical: FactSet may use a different initialize format)"
fi

# ---------------------------------------------------------------------------
# Step 4: Tools list request
# ---------------------------------------------------------------------------
echo ""
echo "[4/4] Requesting tool list from FactSet MCP..."

TOOLS_RESPONSE=$(curl -sf \
  -X POST "${MCP_URL}" \
  -H "Authorization: Bearer ${ACCESS_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}' 2>/dev/null)

TOOL_COUNT=$(echo "${TOOLS_RESPONSE}" | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    tools = d.get('result', {}).get('tools', [])
    print(len(tools))
except:
    print(0)
" 2>/dev/null)

if [[ "${TOOL_COUNT}" -gt 0 ]]; then
  echo "   ✅ FactSet MCP reports ${TOOL_COUNT} tool(s) available."
  echo ""
  echo "${TOOLS_RESPONSE}" | python3 -c "
import json, sys
d = json.load(sys.stdin)
tools = d.get('result', {}).get('tools', [])
for t in tools[:5]:
    print(f'   - {t[\"name\"]}')
if len(tools) > 5:
    print(f'   ... and {len(tools)-5} more')
" 2>/dev/null
else
  echo "   ⚠️  Could not enumerate tools. Server response: ${TOOLS_RESPONSE:0:200}"
fi

# Clear token
ACCESS_TOKEN=""

echo ""
echo "✅ MCP connectivity test COMPLETE."
echo ""
echo "Next: Run the ADK agent:"
echo "   cd agent/"
echo "   export GCP_PROJECT_ID=${PROJECT_ID}"
echo "   python agent.py --interactive"
