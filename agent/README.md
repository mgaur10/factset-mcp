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

# FactSet MCP Agent

An ADK (Agent Development Kit) powered financial research agent that connects to the
**FactSet AI-Ready Data MCP server** via the **Google Cloud Agent Registry**.

---

## Architecture

```
┌──────────────────────────────────────────────────────┐
│                    GCP Project                        │
│                                                      │
│  ┌─────────────────┐    ┌──────────────────────────┐ │
│  │  Secret Manager  │    │    Agent Registry         │ │
│  │                  │    │                          │ │
│  │ factset-oauth-   │    │ factset-ai-ready-data-   │ │
│  │   client-id      │    │   mcp                    │ │
│  │ factset-oauth-   │    │ (toolspec + endpoint)    │ │
│  │   client-secret  │    └──────────────────────────┘ │
│  └────────┬─────────┘              │                  │
│           │                        │                  │
│  ┌────────▼────────────────────────▼──────────────┐  │
│  │              ADK Agent (agent.py)               │  │
│  │                                                  │  │
│  │  1. Read credentials → Secret Manager           │  │
│  │  2. Fetch OAuth token → FactSet auth endpoint   │  │
│  │  3. Connect MCP toolset → FactSet MCP server    │  │
│  │  4. Respond to user queries using tools         │  │
│  └──────────────────────────┬───────────────────────┘  │
│                             │ HTTPS + Bearer Token      │
└─────────────────────────────┼────────────────────────┘
                              │
                   ┌──────────▼──────────┐
                   │  FactSet MCP Server  │
                   │ mcp.factset.com/     │
                   │ content/v1           │
                   └─────────────────────┘
```

---

## Prerequisites

- Python 3.11+
- GCP project with the following APIs enabled:
  - `secretmanager.googleapis.com`
  - `agentregistry.googleapis.com`
  - `aiplatform.googleapis.com`
- FactSet Developer Portal account with OAuth application
- FactSet credentials stored in Secret Manager (see `../README_auth_setup.md`)
- Agent Registry registration completed (see `../scripts/register_mcp.sh`)

---

## Quick Start

### 1. Install dependencies

```bash
pip install -r requirements.txt
```

### 2. Set environment variables

```bash
export GCP_PROJECT_ID="your-gcp-project-id"
export GCP_LOCATION="us-central1"          # Optional, defaults to us-central1
export GEMINI_MODEL="gemini-2.5-pro"       # Optional
export FACTSET_MCP_URL="https://mcp.factset.com/content/v1"  # Optional
```

### 3. Authenticate with GCP (Application Default Credentials)

```bash
# Option A: Developer / local machine
gcloud auth application-default login

# Option B: Service account (Cloud Run / Agent Engine)
# Set GOOGLE_APPLICATION_CREDENTIALS or use Workload Identity
```

### 4. Run the agent

```bash
# Interactive REPL mode
python agent.py --interactive

# Single query mode
python agent.py --query "What is Apple's revenue for fiscal year 2024?"

# Self-test (connectivity check)
python agent.py
```

---

## Example Queries

Once running in interactive mode, try these:

```
Query> Search for NVIDIA Corporation on FactSet
Query> Get NVIDIA's current equity price
Query> What are the consensus EPS estimates for NVIDIA for fiscal year 2025?
Query> Retrieve Microsoft's fundamental data: revenue, EBITDA, and net income for LTM
Query> Who are the top 10 institutional shareholders of Apple?
Query> List upcoming corporate events for Tesla and Amazon in the next 30 days
Query> What is Apple's geographic revenue breakdown?
```

---

## Running Tests

```bash
# Unit tests (no credentials required)
pytest test_agent.py -m unit -v

# Integration tests (requires GCP_PROJECT_ID + valid FactSet credentials)
pytest test_agent.py -m integration -v
```

---

## Files

| File | Purpose |
|:---|:---|
| `agent.py` | Main ADK agent — orchestrates all components |
| `token_provider.py` | OAuth token fetching, caching, and refresh logic |
| `requirements.txt` | Python dependencies |
| `test_agent.py` | Unit and integration test suite |

---

## Security Notes

- **No hardcoded credentials** — all secrets come from Secret Manager
- **Token caching** — tokens are cached in-memory only for their valid lifetime
- **Tool filtering** — `ALLOWED_TOOLS` list restricts agent to declared tools
- **Least privilege** — agent SA has only `secretAccessor` + `agentregistry.viewer`
- **Model Armor** — prompt/response guardrails enforced at the GCP folder level

---

## Deploying to Vertex AI Agent Engine

```bash
# Install Agent Engine SDK
pip install google-cloud-aiplatform[agent_engines]

# Deploy (replace placeholders)
python - <<'EOF'
import vertexai
from vertexai.preview import agent_engines

vertexai.init(project="YOUR_PROJECT_ID", location="us-central1")

# Package your agent (agent.py + token_provider.py + requirements.txt)
# and deploy to Agent Engine
EOF
```

See [Vertex AI Agent Engine docs](https://cloud.google.com/vertex-ai/docs/agent-engine/overview)
for full deployment instructions.
