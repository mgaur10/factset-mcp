<!--
 Copyright 2024 Google LLC

 Licensed under the Apache License, Version 2.0 (the "License");
 you may not use this file except in compliance with the License.
 You may obtain a copy of the License at

     https://www.apache.org/licenses/LICENSE-2.0

 Unless required by applicable law or agreed to in writing, software
 distributed under the License is distributed on an "AS IS" BASIS,
 WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 See the License for the specific language governing permissions and
 limitations under the License.

 This code is for PoC environment only.
 This demo code is not built for production workload.
-->

# Walkthrough: FactSet MCP → Agent Registry → ADK Agent Runtime

> ⚠️ **Disclaimer:** This code is for **PoC environment only**.
> This demo code is **not built for production workload**.

## What Was Built

A complete integration that registers the **FactSet AI-Ready Data MCP server**
(`https://mcp.factset.com/content/v1`) in **Google Cloud Agent Registry** and
provides a secure **ADK (Agent Development Kit)**-based agent that connects to
it at runtime using OAuth 2.0 credentials stored in Secret Manager.

---

## File Structure

```
extensions/factset-mcp/
├── LICENSE                    # Apache 2.0
├── CONTRIBUTING.md            # Contribution guidelines + CLA
├── README.md                  # Quick-start guide
├── README_auth_setup.md       # FactSet OAuth setup walkthrough
├── toolspec.json              # Agent Registry tool declarations (10 tools)
│
├── docs/
│   ├── implementation-plan.md # This architecture decision record
│   └── walkthrough.md         # This file
│
├── scripts/
│   ├── store_secrets.sh       # Stores FactSet credentials in Secret Manager
│   ├── register_mcp.sh        # Registers MCP server in Agent Registry
│   ├── update_mcp.sh          # Updates toolspec when FactSet adds tools
│   ├── iam_setup.sh           # Grants IAM roles to agent service account
│   ├── verify_registration.sh # Validates Agent Registry entry + toolspec
│   └── test_mcp_connection.sh # End-to-end connectivity + tool discovery test
│
├── agent/
│   ├── agent.py               # Main ADK agent (LlmAgent + MCPToolset)
│   ├── token_provider.py      # OAuth token fetching, caching, and refresh
│   ├── requirements.txt       # Python dependencies
│   ├── test_agent.py          # Unit + integration test suite
│   └── README.md              # Agent quick-start guide
│
└── terraform/
    ├── main.tf                # Secret Manager, Service Account, IAM, registry
    ├── variables.tf           # Configurable inputs with validations
    └── outputs.tf             # SA email, secret names, next-steps guide
```

---

## End-to-End Data Flow

```mermaid
sequenceDiagram
    participant SA as Agent SA
    participant SM as Secret Manager
    participant FS_Auth as FactSet Auth<br/>(auth.factset.com)
    participant AR as Agent Registry
    participant FS_MCP as FactSet MCP<br/>(mcp.factset.com)
    participant Gemini as Gemini 2.5 Pro

    SA->>SM: Access factset-oauth-client-id
    SA->>SM: Access factset-oauth-client-secret
    SM-->>SA: Credentials (in-memory only)
    SA->>FS_Auth: POST /token (client_credentials grant)
    FS_Auth-->>SA: Bearer token (expires ~1h)
    SA->>AR: Discover tools for factset-ai-ready-data-mcp
    AR-->>SA: toolspec (10 tools)
    SA->>FS_MCP: MCPToolset connect + Bearer token
    FS_MCP-->>SA: Confirmed tool list
    Note over SA,Gemini: Agent now ready for queries
    Gemini->>SA: Tool call: get_equity_prices(ids=["AAPL-US"])
    SA->>FS_MCP: MCP tool invocation + Bearer token
    FS_MCP-->>SA: AAPL price data
    SA-->>Gemini: Tool result
```

---

## Security Analysis

| Control | Implementation | File |
|:---|:---|:---|
| **No hardcoded secrets** | Credentials read from Secret Manager at runtime | `token_provider.py` |
| **Secret-level IAM** | `secretAccessor` bound to specific secrets, not project-wide | `scripts/iam_setup.sh`, `terraform/main.tf` |
| **Token caching + refresh** | 5-min buffer before expiry; auto-refresh on next call | `token_provider.py` |
| **Tool allow-list** | `tool_filter=ALLOWED_TOOLS` restricts agent surface | `agent/agent.py` |
| **HTTPS only** | FactSet MCP uses Streamable HTTP (TLS) | Protocol-level |
| **Dedicated SA** | `factset-mcp-agent@…` service account, not default SA | `terraform/main.tf` |
| **Least privilege** | Only 3 IAM roles: secretAccessor, agentregistry.viewer, aiplatform.user | `scripts/iam_setup.sh` |
| **Model Armor** | Folder-level floor settings enforced by the project's existing infra | Separate layer |
| **Audit logging** | Cloud Audit Logs captures all Secret Manager + Agent Registry access | GCP-native |

---

## Activation Runbook

Once you have your GCP project ID and FactSet credentials:

### Step 1 – Store credentials
```bash
export PROJECT_ID="YOUR_PROJECT_ID"
cd extensions/factset-mcp/
./scripts/store_secrets.sh "$PROJECT_ID"
# Prompts interactively — credentials never touch shell history
```

### Step 2 – Register in Agent Registry
```bash
./scripts/register_mcp.sh "$PROJECT_ID" "us-central1"
```

### Step 3 – Set up IAM
```bash
# Option A: Terraform (creates the dedicated SA for you)
cd terraform/
terraform init
terraform apply -var="project_id=$PROJECT_ID"

# Option B: Existing SA
cd ..
export AGENT_SA="YOUR_SA@${PROJECT_ID}.iam.gserviceaccount.com"
./scripts/iam_setup.sh "$PROJECT_ID" "$AGENT_SA"
```

### Step 4 – Verify
```bash
./scripts/verify_registration.sh "$PROJECT_ID" "us-central1"
./scripts/test_mcp_connection.sh "$PROJECT_ID"
```

### Step 5 – Run the agent
```bash
export GCP_PROJECT_ID="$PROJECT_ID"
cd agent/
pip install -r requirements.txt
python agent.py --interactive
```

---

## Toolspec Coverage

The [`toolspec.json`](../toolspec.json) declares **10 FactSet tools**:

| Tool | Dataset |
|:---|:---|
| `get_equity_prices` | Global end-of-day equity prices |
| `get_company_fundamentals` | Revenue, EBITDA, EPS, margins, balance sheet |
| `get_consensus_estimates` | Sell-side analyst estimates (EPS, revenue, EBITDA) |
| `search_entities` | Company/fund/index search by name or identifier |
| `get_ownership_data` | Institutional and insider ownership |
| `get_ma_intelligence` | M&A transaction data and deal status |
| `get_people_data` | Executives, board members, compensation |
| `get_geographic_revenue` | Revenue breakdown by region/country |
| `get_supply_chain` | Supplier and customer relationship data |
| `get_events` | Earnings calls, dividends, splits, conferences |

---

## Key Design Decisions

1. **`null_resource` for Terraform registry registration** — Native
   `google_agent_registry_service` Terraform resource is not yet GA in all
   provider versions; `null_resource` + `local-exec` is idempotent and
   re-triggers on `toolspec.json` hash changes.

2. **`StreamableHTTPConnectionParams` over SSE** — FactSet uses Streamable
   HTTP (MCP 2024-11-05 transport), not legacy Server-Sent Events.

3. **Token refresh buffer of 5 minutes** — Short enough to maximise token
   utilisation, long enough to prevent mid-request expiration.

4. **Secret-scoped IAM** — `secretAccessor` bound at the secret level (not
   project level) so the agent can only read FactSet credentials.

5. **`tool_filter` allow-list** — Limits the agent to the 10 declared tools
   even if FactSet exposes more on the live server, reducing blast radius.

6. **`asyncio.run()` instead of `get_event_loop()`** — The `__call__` shim
   on `FactSetTokenProvider` uses `asyncio.run()` (Python 3.10+) and raises
   a clear `RuntimeError` if mistakenly called from inside a running loop.
