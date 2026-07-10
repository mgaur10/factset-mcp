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

# FactSet MCP: Agent Registry Registration & Secure Agent Runtime Access

> ⚠️ **Disclaimer:** This document describes a **PoC implementation**.
> This demo code is not built for production workload.

## Background

**Goal**: Register the FactSet AI-Ready Data MCP server
(`https://mcp.factset.com/content/v1`) into Google Cloud's **Agent Registry**,
and then enable a GCP Agent Runtime (ADK-based) agent to consume it securely.

**Context**: This is the `extensions/factset-mcp/` module. It adds an ADK agent
that can use FactSet's institutional financial data (equities, fundamentals,
estimates, etc.) as a tool, governed through the Agent Registry.

---

## Architecture Overview

```mermaid
graph TD
    A[FactSet Developer Portal] -->|OAuth 2.0 credentials| B[GCP Secret Manager]
    B -->|Secret Accessor IAM| C[Agent Service Account]
    D[Agent Registry] -->|Registered MCP endpoint + toolspec| E[ADK Agent Runtime]
    C --> E
    E -->|OAuth Bearer Token| F[FactSet MCP Server\nhttps://mcp.factset.com/content/v1]
    F -->|Financial Data| E
    E -->|Response| G[End User / Application]
```

---

## Key Decisions

### GCP Project
The Agent Registry registration and ADK agent should live in a single GCP
project. Use `$PROJECT_ID` as the environment variable throughout. The
Terraform module and all scripts are parameterised — no project ID is
hardcoded in this repository.

### FactSet Credentials
FactSet OAuth client credentials (Client ID + Client Secret) are obtained from
the [FactSet Developer Portal](https://developer.factset.com) and stored in
**Secret Manager** — never in source code or environment files.
See [`README_auth_setup.md`](../README_auth_setup.md) for the full setup guide.

### Agent Runtime Target
The agent (`agent/agent.py`) runs via `asyncio` and is compatible with:
- **Local** execution (ADC / `gcloud auth application-default login`)
- **Cloud Run** (service account via Workload Identity)
- **Vertex AI Agent Engine** (managed serverless runtime)

### Region Constraint
> ⚠️ Agent Registry manual registration of external MCP servers is **not
> supported** in `us` or `eu` multi-region locations. Use a specific region
> (e.g., `us-central1`).

---

## Phase 1 – FactSet OAuth Setup

Register an OAuth application on the FactSet Developer Portal, then store
credentials in Secret Manager:

```bash
export PROJECT_ID="YOUR_PROJECT_ID"

# Create secret placeholders
gcloud secrets create factset-oauth-client-id \
  --replication-policy="automatic" \
  --project="$PROJECT_ID"

gcloud secrets create factset-oauth-client-secret \
  --replication-policy="automatic" \
  --project="$PROJECT_ID"

# Populate via interactive script (credentials never touch shell history)
./scripts/store_secrets.sh "$PROJECT_ID"
```

---

## Phase 2 – Toolspec & Agent Registry Registration

The [`toolspec.json`](../toolspec.json) declares 10 FactSet tools for Agent
Registry. Agent Registry does **not** auto-introspect external MCP servers —
the toolspec must be provided explicitly.

```bash
./scripts/register_mcp.sh "$PROJECT_ID" "us-central1"
```

> **Note:** The toolspec is capped at 10 KB by Agent Registry. The file in
> this repo is kept under that limit.

---

## Phase 3 – IAM Permissions

Grant the agent's service account the minimum required roles:

```bash
export AGENT_SA="YOUR_SA@${PROJECT_ID}.iam.gserviceaccount.com"
./scripts/iam_setup.sh "$PROJECT_ID" "$AGENT_SA"
```

Roles granted (least-privilege):

| Role | Scope | Purpose |
|:---|:---|:---|
| `roles/secretmanager.secretAccessor` | Secret-level | Read FactSet OAuth credentials |
| `roles/agentregistry.viewer` | Project-level | Discover registered MCP tools |
| `roles/aiplatform.user` | Project-level | Call Gemini models via Vertex AI |

---

## Phase 4 – ADK Agent

`agent/agent.py` implements an `LlmAgent` that:
1. Reads FactSet OAuth credentials from Secret Manager at startup
2. Fetches a short-lived Bearer token from FactSet's auth endpoint
3. Connects to the FactSet MCP endpoint via `MCPToolset` +
   `StreamableHTTPConnectionParams`
4. Restricts tool access to the declared allow-list via `tool_filter`

See [`agent/README.md`](../agent/README.md) for usage and examples.

---

## Phase 5 – Terraform (IaC)

The `terraform/` directory provisions all infrastructure:
- Secret Manager secrets (empty shells — credentials populated separately)
- Dedicated agent service account
- Secret-scoped IAM bindings
- Agent Registry registration via `null_resource` + `local-exec`

```bash
cd terraform/
terraform init
terraform apply -var="project_id=$PROJECT_ID"
```

---

## Verification Plan

### Step 1 – Verify Agent Registry registration
```bash
gcloud agent-registry services list \
  --project="$PROJECT_ID" \
  --location="us-central1"
```
Expected: `factset-ai-ready-data-mcp` appears with status `ACTIVE`.

### Step 2 – Test MCP connectivity end-to-end
```bash
./scripts/test_mcp_connection.sh "$PROJECT_ID"
```
Expected: OAuth token obtained → MCP initialize handshake succeeds →
tools/list returns ≥ 1 tool.

### Step 3 – Run the ADK agent
```bash
export GCP_PROJECT_ID="$PROJECT_ID"
cd agent/
pip install -r requirements.txt
python agent.py --interactive
```
Expected: Agent initialises, connects to FactSet MCP, responds to queries.

### Step 4 – End-to-end tool call
```
Query> What is the current price of Apple?
```
Expected: Agent calls `get_equity_prices` → returns FactSet data with source citation.

---

## Security Posture Summary

| Control | Implementation |
|:---|:---|
| **No hardcoded credentials** | FactSet OAuth credentials stored in Secret Manager |
| **Least privilege** | Agent SA has only `secretAccessor` (secret-scoped) + `agentregistry.viewer` |
| **Tool filtering** | `tool_filter` restricts agent to declared tools only |
| **Token rotation** | OAuth tokens cached in-memory only; auto-refreshed 5 min before expiry |
| **Audit trail** | Agent Registry + Cloud Audit Logs track all tool access |
| **Transport security** | HTTPS/TLS only — FactSet MCP uses Streamable HTTP |
| **Model Armor** | Folder-level prompt/response guardrails (separate infrastructure layer) |
