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

# FactSet AI-Ready Data MCP — Google ADK Agent

> ⚠️ **Disclaimer:** This code is for **PoC environment only**.
> This demo code is **not built for production workload**.
> It demonstrates a pattern for integrating the FactSet AI-Ready Data MCP
> server with Google Cloud Agent Registry and ADK-based agents. Before
> using in any production system, conduct a full security review, apply
> appropriate hardening, and validate against your organisation's
> compliance requirements.

---

## Overview

This extension registers the **FactSet AI-Ready Data MCP server**
(`https://mcp.factset.com/content/v1`) in **Google Cloud Agent Registry**
and provides a secure **ADK (Agent Development Kit)**-based agent that
connects to it at runtime.

The agent can answer financial research questions using FactSet's
institutional-grade datasets: equity prices, company fundamentals,
consensus estimates, ownership data, M&A intelligence, and more.

```
┌────────────────────────────────────────────────────────┐
│                     GCP Project                         │
│                                                         │
│  ┌─────────────────┐     ┌────────────────────────────┐ │
│  │  Secret Manager  │     │     Agent Registry          │ │
│  │  (OAuth creds)   │     │  factset-ai-ready-data-mcp │ │
│  └────────┬─────────┘     └────────────┬───────────────┘ │
│           │                             │                  │
│  ┌────────▼─────────────────────────────▼──────────────┐  │
│  │            ADK Agent (agent/agent.py)                │  │
│  │  credentials → OAuth token → MCPToolset → Gemini    │  │
│  └──────────────────────────┬───────────────────────────┘  │
└─────────────────────────────┼────────────────────────────┘
                              ▼ HTTPS / Bearer Token
                   ┌──────────────────────┐
                   │  FactSet MCP Server   │
                   │  mcp.factset.com/     │
                   │  content/v1           │
                   └──────────────────────┘
```

---

## Prerequisites

| Requirement | Details |
|:---|:---|
| Python | 3.11 or higher |
| GCP Project | With Secret Manager, Agent Registry, and Vertex AI APIs enabled |
| FactSet Account | Developer Portal account with OAuth application registered |
| `gcloud` CLI | Authenticated with sufficient IAM permissions |
| Terraform | >= 1.3.0 (optional, for IaC deployment) |

---

## Repository Structure

```
extensions/factset-mcp/
├── LICENSE                    # Apache 2.0
├── CONTRIBUTING.md            # Contribution guidelines
├── README.md                  # This file
├── README_auth_setup.md       # FactSet OAuth setup walkthrough
├── toolspec.json              # MCP tool declarations for Agent Registry
│
├── agent/
│   ├── agent.py               # Main ADK agent (LlmAgent + MCPToolset)
│   ├── deploy.py              # Deploy / query / manage Agent Engine instances
│   ├── token_provider.py      # OAuth 2.0 token fetch + caching
│   ├── requirements.txt       # Python dependencies
│   ├── test_agent.py          # Unit and integration tests
│   └── README.md              # Agent quick-start guide
│
├── scripts/
│   ├── store_secrets.sh       # Store FactSet credentials in Secret Manager
│   ├── register_mcp.sh        # Register MCP server in Agent Registry
│   ├── update_mcp.sh          # Update toolspec in Agent Registry
│   ├── iam_setup.sh           # Grant IAM roles to Agent Engine managed SA
│   ├── verify_registration.sh # Verify Agent Registry entry
│   └── test_mcp_connection.sh # End-to-end connectivity test
│
└── terraform/
    ├── main.tf                # APIs, staging bucket, IAM, Agent Registry
    ├── variables.tf           # Input variables (incl. staging_bucket_name)
    └── outputs.tf             # Agent Engine SA, bucket, next-steps guide
```

---

## Quick Start

### Step 1 — Enable GCP APIs

```bash
export PROJECT_ID="YOUR_PROJECT_ID"
export REGION="us-central1"
export STAGING_BUCKET="${PROJECT_ID}-agent-engine-staging"

gcloud services enable \
  secretmanager.googleapis.com \
  agentregistry.googleapis.com \
  aiplatform.googleapis.com \
  storage.googleapis.com \
  --project="$PROJECT_ID"
```

### Step 2 — Store FactSet Credentials

Register an OAuth application at https://developer.factset.com, then:

```bash
cd extensions/factset-mcp/
./scripts/store_secrets.sh "$PROJECT_ID"
# Prompts for Client ID and Client Secret interactively (not echoed)
```

### Step 3 — Register MCP Server in Agent Registry

```bash
./scripts/register_mcp.sh "$PROJECT_ID" "$REGION"
```

> **Note:** Multi-region locations (`us`, `eu`) are not supported for
> external MCP server registration. Use a specific region.

### Step 4 — Grant IAM to Agent Engine Managed Identity

Agent Engine runs with a **system-managed service identity** — no SA key needed.
This script resolves the project number and binds all required roles to it:

```bash
# Create the staging bucket first
gcloud storage buckets create "gs://$STAGING_BUCKET" \
  --location="$REGION" \
  --project="$PROJECT_ID"

# Grant IAM to the Agent Engine managed identity
./scripts/iam_setup.sh "$PROJECT_ID" "$STAGING_BUCKET"
```

Or use Terraform (creates the bucket and all IAM in one step — recommended):

```bash
cd terraform/
terraform init
terraform apply \
  -var="project_id=$PROJECT_ID" \
  -var="staging_bucket_name=$STAGING_BUCKET"
```

### Step 5 — Verify and Test

```bash
./scripts/verify_registration.sh "$PROJECT_ID" "$REGION"
./scripts/test_mcp_connection.sh "$PROJECT_ID"
```

### Step 6 — Deploy to Agent Engine

```bash
export GCP_PROJECT_ID="$PROJECT_ID"
export GCP_LOCATION="$REGION"
export AGENT_STAGING_BUCKET="$STAGING_BUCKET"

cd agent/
pip install -r requirements.txt

# Deploy (takes ~2-3 minutes)
python deploy.py --deploy

# Query the deployed agent (use resource ID from deploy output)
python deploy.py \
  --query "What is Apple's revenue for fiscal year 2024?" \
  --agent-id "projects/YOUR_PROJECT_NUMBER/locations/$REGION/reasoningEngines/AGENT_ID"

# List all deployed agents
python deploy.py --list
```

---

## Environment Variables

| Variable | Required | Default | Description |
|:---|:---|:---|:---|
| `GCP_PROJECT_ID` | ✅ Yes | — | GCP project where FactSet secrets and Agent Engine are deployed |
| `GCP_LOCATION` | No | `us-central1` | GCP region for Agent Registry and Agent Engine |
| `AGENT_STAGING_BUCKET` | ✅ Yes (deploy) | — | GCS bucket for Agent Engine deployment artifacts |
| `GEMINI_MODEL` | No | `gemini-2.5-pro` | Gemini model to use for the agent |
| `FACTSET_MCP_URL` | No | `https://mcp.factset.com/content/v1` | FactSet MCP endpoint |

---

## Available Tools

The agent has access to 10 FactSet MCP tools declared in `toolspec.json`:

| Tool | Data Available |
|:---|:---|
| `get_equity_prices` | Global end-of-day equity prices |
| `get_company_fundamentals` | Revenue, EBITDA, EPS, margins, balance sheet |
| `get_consensus_estimates` | Sell-side analyst estimates and forecasts |
| `search_entities` | Company/fund/index search |
| `get_ownership_data` | Institutional ownership |
| `get_ma_intelligence` | M&A transaction data |
| `get_people_data` | Executives and board members |
| `get_geographic_revenue` | Revenue by region/country |
| `get_supply_chain` | Supplier and customer relationships |
| `get_events` | Earnings calls, dividends, splits, conferences |

---

## Security Design

| Control | Implementation |
|:---|:---|
| No hardcoded secrets | FactSet OAuth credentials stored in Secret Manager |
| Agent Engine managed identity | No SA key files — agent runs as `service-{NUMBER}@gcp-sa-aiplatform-re.iam.gserviceaccount.com` |
| Least-privilege IAM | `secretAccessor` scoped to specific FactSet secrets only |
| Short-lived tokens | OAuth tokens cached in memory; auto-refreshed before expiry |
| Tool allow-list | `tool_filter` restricts agent to declared tools |
| HTTPS only | FactSet MCP uses Streamable HTTP (TLS) |
| Model Armor | Folder-level prompt/response guardrails (separate layer) |

---

## Running Tests

```bash
cd agent/

# Unit tests only (no credentials required)
pip install -r requirements.txt pytest pytest-asyncio
pytest test_agent.py -m unit -v

# Integration tests (requires GCP_PROJECT_ID + FactSet credentials)
export GCP_PROJECT_ID="$PROJECT_ID"
pytest test_agent.py -m integration -v
```

---

## Contributing

See [CONTRIBUTING.md](./CONTRIBUTING.md) for contribution guidelines,
the CLA requirement, and the code review process.

---

## License

Copyright 2024 Google LLC. Licensed under the [Apache License, Version 2.0](./LICENSE).

---

## Disclaimer

This is a **Proof-of-Concept** project demonstrating how to integrate
third-party MCP servers with Google Cloud's Agent Registry and ADK agents.
It is not an officially supported Google product.
