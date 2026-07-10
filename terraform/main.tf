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

terraform {
  required_version = ">= 1.3.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.43.0"
    }
    null = {
      source  = "hashicorp/null"
      version = ">= 3.0.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# =============================================================================
# Resolve the GCP project number — required to construct the Agent Engine
# managed service identity email:
#   service-{PROJECT_NUMBER}@gcp-sa-aiplatform-re.iam.gserviceaccount.com
# =============================================================================

data "google_project" "current" {
  project_id = var.project_id
}

locals {
  # Agent Engine (Reasoning Engine) managed service identity.
  # This SA is automatically created when aiplatform.googleapis.com is enabled.
  # Agents deployed to Agent Engine run AS this identity — no custom SA needed.
  agent_engine_sa = "service-${data.google_project.current.number}@gcp-sa-aiplatform-re.iam.gserviceaccount.com"
}

# =============================================================================
# Enable required APIs
# =============================================================================

resource "google_project_service" "aiplatform" {
  project                    = var.project_id
  service                    = "aiplatform.googleapis.com"
  disable_on_destroy         = false
  disable_dependent_services = false
}

resource "google_project_service" "secretmanager" {
  project                    = var.project_id
  service                    = "secretmanager.googleapis.com"
  disable_on_destroy         = false
  disable_dependent_services = false
}

resource "google_project_service" "agentregistry" {
  project                    = var.project_id
  service                    = "agentregistry.googleapis.com"
  disable_on_destroy         = false
  disable_dependent_services = false
}

# =============================================================================
# GCS Staging Bucket — Agent Engine uses this to store deployment artifacts
# =============================================================================

resource "google_storage_bucket" "agent_engine_staging" {
  name                        = var.staging_bucket_name
  location                    = var.region
  project                     = var.project_id
  uniform_bucket_level_access = true
  force_destroy               = true

  labels = {
    managed-by  = "terraform"
    environment = var.environment
    purpose     = "agent-engine-staging"
  }

  # Clean up old deployment artifacts automatically
  lifecycle_rule {
    condition { age = 30 }
    action    { type = "Delete" }
  }

  depends_on = [google_project_service.aiplatform]
}

# Grant Agent Engine managed SA full access to the staging bucket
resource "google_storage_bucket_iam_member" "agent_engine_staging_access" {
  bucket = google_storage_bucket.agent_engine_staging.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${local.agent_engine_sa}"

  depends_on = [google_project_service.aiplatform]
}

# =============================================================================
# Secret Manager — FactSet OAuth Credentials
# =============================================================================
# Secrets are created empty; credentials are populated separately via
# scripts/store_secrets.sh — credentials are never managed by Terraform.

resource "google_secret_manager_secret" "factset_client_id" {
  project   = var.project_id
  secret_id = "factset-oauth-client-id"

  replication {
    auto {}
  }

  labels = {
    managed-by  = "terraform"
    environment = var.environment
    purpose     = "factset-mcp-auth"
  }

  depends_on = [google_project_service.secretmanager]
}

resource "google_secret_manager_secret" "factset_client_secret" {
  project   = var.project_id
  secret_id = "factset-oauth-client-secret"

  replication {
    auto {}
  }

  labels = {
    managed-by  = "terraform"
    environment = var.environment
    purpose     = "factset-mcp-auth"
  }

  depends_on = [google_project_service.secretmanager]
}

# =============================================================================
# IAM — Agent Engine Managed Identity
# =============================================================================
# All bindings target the Agent Engine managed SA, NOT a custom user SA.
# This is the identity the deployed agent runs as in the managed runtime.

# Secret-level bindings: only the FactSet secrets, not all project secrets
resource "google_secret_manager_secret_iam_member" "agent_engine_reads_client_id" {
  project   = var.project_id
  secret_id = google_secret_manager_secret.factset_client_id.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${local.agent_engine_sa}"
}

resource "google_secret_manager_secret_iam_member" "agent_engine_reads_client_secret" {
  project   = var.project_id
  secret_id = google_secret_manager_secret.factset_client_secret.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${local.agent_engine_sa}"
}

# Agent Registry: viewer — discover registered MCP tools, cannot modify
resource "google_project_iam_member" "agent_engine_registry_viewer" {
  project = var.project_id
  role    = "roles/agentregistry.viewer"
  member  = "serviceAccount:${local.agent_engine_sa}"

  depends_on = [google_project_service.agentregistry]
}

# =============================================================================
# Agent Registry — FactSet MCP Server Registration
# =============================================================================
# null_resource + local-exec because google_agent_registry_service is not yet
# a native Terraform resource in all provider versions.
# Re-runs automatically when toolspec.json changes (hash-based trigger).

resource "null_resource" "register_factset_mcp" {
  triggers = {
    toolspec_hash = filemd5("${path.module}/../toolspec.json")
    project_id    = var.project_id
    region        = var.region
    server_name   = var.mcp_server_name
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail
      SERVER_EXISTS=$(gcloud agent-registry services describe ${var.mcp_server_name} \
        --project=${var.project_id} \
        --location=${var.region} \
        --format="value(name)" 2>/dev/null || echo "")

      if [[ -z "$SERVER_EXISTS" ]]; then
        echo "Creating FactSet MCP server registration..."
        gcloud agent-registry services create ${var.mcp_server_name} \
          --project=${var.project_id} \
          --location=${var.region} \
          --mcp-server-url="${var.factset_mcp_url}" \
          --mcp-server-spec-content="${path.module}/../toolspec.json"
      else
        echo "Updating FactSet MCP server toolspec..."
        gcloud agent-registry services update ${var.mcp_server_name} \
          --project=${var.project_id} \
          --location=${var.region} \
          --mcp-server-spec-content="${path.module}/../toolspec.json"
      fi
    EOT
    interpreter = ["bash", "-c"]
  }

  depends_on = [
    google_project_service.agentregistry,
    google_project_service.aiplatform,
  ]
}
