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

variable "project_id" {
  type        = string
  description = "GCP project ID where the FactSet MCP agent infrastructure will be deployed."
}

variable "region" {
  type        = string
  default     = "us-central1"
  description = "GCP region for Agent Registry and Agent Engine deployment. Must be a specific region (not 'us' or 'eu' multi-region)."

  validation {
    condition     = !contains(["us", "eu"], var.region)
    error_message = "Agent Registry external MCP registration is not supported in 'us' or 'eu' multi-region locations. Use a specific region like 'us-central1'."
  }
}

variable "environment" {
  type        = string
  default     = "dev"
  description = "Environment label (dev, staging, prod). Used for resource labeling."

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be one of: dev, staging, prod."
  }
}

variable "staging_bucket_name" {
  type        = string
  description = "Name of the GCS bucket used by Agent Engine for deployment artifacts. Must be globally unique. Recommended: '{project_id}-agent-engine-staging'."
}

variable "mcp_server_name" {
  type        = string
  default     = "factset-ai-ready-data-mcp"
  description = "Name for the FactSet MCP server entry in Agent Registry."
}

variable "factset_mcp_url" {
  type        = string
  default     = "https://mcp.factset.com/content/v1"
  description = "FactSet AI-Ready Data MCP server endpoint URL."
}
