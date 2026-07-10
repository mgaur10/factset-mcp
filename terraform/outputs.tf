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

output "agent_engine_sa" {
  value       = "service-${data.google_project.current.number}@gcp-sa-aiplatform-re.iam.gserviceaccount.com"
  description = "Agent Engine managed service identity email. This is the identity your deployed agent runs as — no custom SA key required."
}

output "agent_engine_sa_project_number" {
  value       = data.google_project.current.number
  description = "GCP project number (used to construct the Agent Engine managed SA email)."
}

output "staging_bucket" {
  value       = google_storage_bucket.agent_engine_staging.name
  description = "GCS bucket name used by Agent Engine for deployment artifacts. Pass as AGENT_STAGING_BUCKET env var when running deploy.py."
}

output "factset_client_id_secret_name" {
  value       = google_secret_manager_secret.factset_client_id.secret_id
  description = "Secret Manager secret ID for the FactSet OAuth Client ID."
}

output "factset_client_secret_secret_name" {
  value       = google_secret_manager_secret.factset_client_secret.secret_id
  description = "Secret Manager secret ID for the FactSet OAuth Client Secret."
}

output "mcp_server_name" {
  value       = var.mcp_server_name
  description = "Agent Registry MCP server name for use in ADK Agent Registry lookups."
}

output "next_steps" {
  value = <<-EOT
    ============================================================
    FactSet MCP + Agent Engine Infrastructure Deployed
    ============================================================

    Agent Engine managed identity:
      service-${data.google_project.current.number}@gcp-sa-aiplatform-re.iam.gserviceaccount.com
      (This SA already has Secret Manager + Agent Registry permissions)

    Staging bucket:
      gs://${google_storage_bucket.agent_engine_staging.name}

    Next steps:
    1. Store FactSet credentials (one-time):
       ./scripts/store_secrets.sh ${var.project_id}

    2. Deploy the agent to Agent Engine:
       export GCP_PROJECT_ID=${var.project_id}
       export GCP_LOCATION=${var.region}
       export AGENT_STAGING_BUCKET=${google_storage_bucket.agent_engine_staging.name}
       cd agent/ && pip install -r requirements.txt
       python deploy.py --deploy

    3. Query the deployed agent:
       python deploy.py --query "What is Apple's current price?" --agent-id RESOURCE_ID

    4. Verify registry registration:
       ./scripts/verify_registration.sh ${var.project_id} ${var.region}
    ============================================================
  EOT
  description = "Post-deployment instructions."
}
