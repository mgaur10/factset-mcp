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

# FactSet MCP – OAuth Authentication Setup Guide

This guide walks through obtaining FactSet OAuth 2.0 credentials and storing them
securely in **Google Cloud Secret Manager** so that the ADK agent can retrieve them
at runtime without any hardcoded secrets.

---

## Prerequisites

- A FactSet Developer Portal account: https://developer.factset.com
- A GCP project with Secret Manager API enabled
- `gcloud` CLI authenticated with sufficient permissions (`secretmanager.admin`)

---

## Step 1 – Register an Application on FactSet Developer Portal

1. Navigate to: https://developer.factset.com/applications
2. Click **"Create Application"**.
3. Fill in the application name (e.g., `gcp-agentic-mcp-client`) and description.
4. Under **Authentication**, select **OAuth 2.0**.
5. For the grant type, select **Client Credentials** (machine-to-machine, server-to-server).
6. Add the required scopes:
   - `mcp` (for MCP server access)
   - Any dataset-specific scopes your entitlements cover (e.g., `prices`, `fundamentals`, `estimates`).
7. Click **Save** and note your **Client ID** and **Client Secret**.

> **Important**: For production server-to-server flows, FactSet supports both
> client_secret authentication and JWT assertion (private key) authentication.
> JWT assertion is more secure and does not require exposing a client secret.
> See: https://developer.factset.com/authentication

---

## Step 2 – Enable Secret Manager API

```bash
gcloud services enable secretmanager.googleapis.com --project=YOUR_PROJECT_ID
```

---

## Step 3 – Store Credentials in Secret Manager

Use the provided script or run these commands manually:

```bash
# Store the OAuth Client ID
echo -n "YOUR_FACTSET_CLIENT_ID" | \
  gcloud secrets create factset-oauth-client-id \
    --replication-policy="automatic" \
    --project=YOUR_PROJECT_ID \
    --data-file=-

# Store the OAuth Client Secret
echo -n "YOUR_FACTSET_CLIENT_SECRET" | \
  gcloud secrets create factset-oauth-client-secret \
    --replication-policy="automatic" \
    --project=YOUR_PROJECT_ID \
    --data-file=-
```

Or use the helper script:
```bash
./scripts/store_secrets.sh YOUR_PROJECT_ID
```

---

## Step 4 – Verify Secret Storage

```bash
# Verify the secret exists (without revealing its value)
gcloud secrets describe factset-oauth-client-id --project=YOUR_PROJECT_ID
gcloud secrets describe factset-oauth-client-secret --project=YOUR_PROJECT_ID

# Test retrieval (only do this in a secure context)
gcloud secrets versions access latest \
  --secret=factset-oauth-client-id \
  --project=YOUR_PROJECT_ID
```

---

## Step 5 – Grant the Agent Service Account Access

The ADK agent's service account needs the `Secret Manager Secret Accessor` role:

```bash
gcloud secrets add-iam-policy-binding factset-oauth-client-id \
  --member="serviceAccount:AGENT_SA@YOUR_PROJECT_ID.iam.gserviceaccount.com" \
  --role="roles/secretmanager.secretAccessor" \
  --project=YOUR_PROJECT_ID

gcloud secrets add-iam-policy-binding factset-oauth-client-secret \
  --member="serviceAccount:AGENT_SA@YOUR_PROJECT_ID.iam.gserviceaccount.com" \
  --role="roles/secretmanager.secretAccessor" \
  --project=YOUR_PROJECT_ID
```

---

## FactSet OAuth Token Endpoint

```
POST https://auth.factset.com/as/token.oauth2
Content-Type: application/x-www-form-urlencoded

grant_type=client_credentials
&client_id=YOUR_CLIENT_ID
&client_secret=YOUR_CLIENT_SECRET
&scope=mcp
```

The token response includes:
- `access_token`: Bearer token to pass in `Authorization` header
- `expires_in`: Token lifetime in seconds (typically 3600)
- `token_type`: Always `Bearer`

---

## Security Best Practices

| Practice | Detail |
|:---|:---|
| **Never commit credentials** | Use Secret Manager, never `.env` files in git |
| **Rotate secrets regularly** | Use Secret Manager versioning for zero-downtime rotation |
| **Scope minimally** | Only grant MCP scopes your agent actually needs |
| **Use CMEK** | Encrypt secrets with Customer-Managed Encryption Keys in production |
| **Audit access** | Enable Cloud Audit Logs for Secret Manager access |

---

## References

- FactSet Authentication Guide: https://developer.factset.com/authentication
- FactSet MCP Server: https://developer.factset.com/mcp/factset-ai-ready-data-mcp
- GCP Secret Manager: https://cloud.google.com/secret-manager/docs
- MCP OAuth 2.0 Spec: https://modelcontextprotocol.io/docs/concepts/authentication
