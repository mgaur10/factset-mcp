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

"""
deploy.py
=========
Packages and deploys the FactSet financial research agent to
Vertex AI Agent Engine (formerly Reasoning Engine).

When deployed to Agent Engine:
  - The agent runs under the Agent Engine managed service identity:
      service-{PROJECT_NUMBER}@gcp-sa-aiplatform-re.iam.gserviceaccount.com
  - No custom service account or SA key is needed.
  - Permissions (Secret Manager, Agent Registry) must be granted to the
    Agent Engine managed SA BEFORE deploying (see scripts/iam_setup.sh).

Usage:
  # One-time: set up IAM for Agent Engine identity
  ./scripts/iam_setup.sh $GCP_PROJECT_ID

  # Deploy to Agent Engine
  python deploy.py

  # Query the deployed agent
  python deploy.py --query "What is Apple's current price?"

  # List deployed agents
  python deploy.py --list

  # Delete a deployed agent
  python deploy.py --delete AGENT_ENGINE_RESOURCE_ID

Environment variables (all required unless noted):
  GCP_PROJECT_ID        Your GCP project ID
  GCP_LOCATION          Region, default us-central1
  AGENT_STAGING_BUCKET  GCS bucket for Agent Engine deployment artifacts
  GEMINI_MODEL          Gemini model, default gemini-2.5-pro (optional)
"""

import argparse
import asyncio
import logging
import os
import sys

import vertexai
from vertexai import agent_engines

# ADK imports
from google.adk.agents import LlmAgent
from google.adk.tools.mcp_tool.mcp_toolset import (
    MCPToolset,
    StreamableHTTPConnectionParams,
)

from token_provider import FactSetTokenProvider

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    stream=sys.stdout,
)
logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Configuration — sourced from environment variables only
# ---------------------------------------------------------------------------
GCP_PROJECT_ID = os.environ.get("GCP_PROJECT_ID")
GCP_LOCATION = os.environ.get("GCP_LOCATION", "us-central1")
AGENT_STAGING_BUCKET = os.environ.get("AGENT_STAGING_BUCKET")
GEMINI_MODEL = os.environ.get("GEMINI_MODEL", "gemini-2.5-pro")
FACTSET_MCP_URL = os.environ.get("FACTSET_MCP_URL", "https://mcp.factset.com/content/v1")

AGENT_DISPLAY_NAME = "FactSet Financial Research Agent"
AGENT_DESCRIPTION = (
    "ADK-based financial research agent with access to FactSet's institutional "
    "AI-Ready Data MCP server. Provides equity prices, fundamentals, consensus "
    "estimates, ownership, M&A intelligence, and more."
)

ALLOWED_TOOLS = [
    "get_equity_prices",
    "get_company_fundamentals",
    "get_consensus_estimates",
    "search_entities",
    "get_ownership_data",
    "get_ma_intelligence",
    "get_people_data",
    "get_geographic_revenue",
    "get_supply_chain",
    "get_events",
]

# Requirements that Agent Engine installs in the managed runtime environment.
# The Agent Engine managed SA provides GCP identity — no SA key needed.
AGENT_ENGINE_REQUIREMENTS = [
    "google-adk>=1.29.0",
    "google-cloud-secret-manager>=2.20.0",
    "httpx>=0.27.0",
    "google-auth>=2.29.0",
    "google-genai>=1.0.0",
]


def validate_config() -> None:
    """Validate required environment variables."""
    missing = []
    if not GCP_PROJECT_ID:
        missing.append("GCP_PROJECT_ID")
    if not AGENT_STAGING_BUCKET:
        missing.append("AGENT_STAGING_BUCKET")
    if missing:
        raise ValueError(
            f"Missing required environment variables: {', '.join(missing)}\n"
            "Set them before running this script."
        )
    logger.info("Config: project=%s, location=%s, bucket=%s",
                GCP_PROJECT_ID, GCP_LOCATION, AGENT_STAGING_BUCKET)


def init_vertex() -> None:
    """Initialise the Vertex AI SDK with project, region, and staging bucket."""
    vertexai.init(
        project=GCP_PROJECT_ID,
        location=GCP_LOCATION,
        # Agent Engine uses this bucket to store packaged agent artifacts.
        # The Agent Engine managed SA must have roles/storage.objectAdmin on it.
        staging_bucket=f"gs://{AGENT_STAGING_BUCKET}",
    )
    logger.info("Vertex AI SDK initialised.")


async def build_agent_for_deployment() -> LlmAgent:
    """
    Build the LlmAgent for deployment to Agent Engine.

    Note: The MCP connection (OAuth token + MCPToolset) is established here
    to validate credentials at deploy time. Agent Engine will re-establish
    the connection in the managed runtime using the Agent Engine managed SA
    to access Secret Manager.
    """
    logger.info("Validating FactSet credentials via Agent Engine managed identity...")
    token_provider = FactSetTokenProvider(project_id=GCP_PROJECT_ID)
    initial_token = await token_provider.get_token()
    logger.info("FactSet credentials validated.")

    factset_toolset = MCPToolset(
        connection_params=StreamableHTTPConnectionParams(
            url=FACTSET_MCP_URL,
            headers={"Authorization": f"Bearer {initial_token}"},
        ),
        tool_filter=ALLOWED_TOOLS,
    )

    agent = LlmAgent(
        model=GEMINI_MODEL,
        name="factset_financial_research_agent",
        description=AGENT_DESCRIPTION,
        instruction="""You are a professional financial research assistant with access to
FactSet's institutional-grade financial data. You have tools to retrieve:
- Real-time and historical equity prices
- Company fundamental financials (revenue, EBITDA, EPS, margins, etc.)
- Sell-side consensus estimates and forecasts
- Institutional ownership data
- M&A transaction intelligence
- Corporate events and calendars
- Company executive and board profiles
- Geographic revenue breakdowns
- Supply chain relationship data

Guidelines:
1. Always search for the entity first if unsure of the FactSet identifier.
2. Cite the data source and date/period for every data point you provide.
3. Clearly note when data is estimated vs. reported (actuals).
4. If a user asks about a private company without FactSet coverage, say so.
5. Do not make investment recommendations — present facts and analysis only.
6. Format financial figures clearly with units (e.g., "$4.2B", "42.3%", "3.5x").
""",
        tools=[factset_toolset],
    )
    return agent


def deploy() -> str:
    """
    Package and deploy the agent to Vertex AI Agent Engine.

    The deployed agent runs under the Agent Engine managed service identity:
        service-{PROJECT_NUMBER}@gcp-sa-aiplatform-re.iam.gserviceaccount.com

    That SA must already have:
        roles/secretmanager.secretAccessor  (on factset-oauth-client-id secret)
        roles/secretmanager.secretAccessor  (on factset-oauth-client-secret secret)
        roles/agentregistry.viewer          (project-level)
        roles/storage.objectAdmin           (on AGENT_STAGING_BUCKET)

    Run scripts/iam_setup.sh first if not already done.
    """
    logger.info("Building agent for Agent Engine deployment...")
    agent = asyncio.run(build_agent_for_deployment())

    logger.info("Deploying to Vertex AI Agent Engine...")
    logger.info("  Display name : %s", AGENT_DISPLAY_NAME)
    logger.info("  Model        : %s", GEMINI_MODEL)
    logger.info("  Staging      : gs://%s", AGENT_STAGING_BUCKET)
    logger.info("  Location     : %s", GCP_LOCATION)

    remote_agent = agent_engines.create(
        agent,
        requirements=AGENT_ENGINE_REQUIREMENTS,
        display_name=AGENT_DISPLAY_NAME,
        description=AGENT_DESCRIPTION,
        # Environment variables injected into the Agent Engine runtime.
        # The Agent Engine managed SA provides GCP identity automatically —
        # GCP_PROJECT_ID is the only app-level config needed here.
        env_vars={
            "GCP_PROJECT_ID": GCP_PROJECT_ID,
            "GCP_LOCATION": GCP_LOCATION,
            "GEMINI_MODEL": GEMINI_MODEL,
            "FACTSET_MCP_URL": FACTSET_MCP_URL,
        },
    )

    resource_name = remote_agent.resource_name
    logger.info("✅ Agent deployed successfully!")
    logger.info("   Resource name : %s", resource_name)
    logger.info("   To query: python deploy.py --query 'What is AAPL price?' "
                "--agent-id %s", resource_name.split("/")[-1])
    return resource_name


def query_deployed(agent_resource_name: str, user_query: str) -> str:
    """Send a query to an already-deployed Agent Engine agent."""
    logger.info("Connecting to deployed agent: %s", agent_resource_name)
    remote_agent = agent_engines.get(agent_resource_name)
    session = remote_agent.create_session(user_id="user")
    response_text = ""
    for event in remote_agent.stream_query(
        user_id="user",
        session_id=session["id"],
        message=user_query,
    ):
        if "content" in event and "parts" in event["content"]:
            for part in event["content"]["parts"]:
                if "text" in part:
                    response_text += part["text"]
    return response_text


def list_agents() -> None:
    """List all Agent Engine agents deployed in this project/location."""
    logger.info("Listing Agent Engine agents in %s / %s...", GCP_PROJECT_ID, GCP_LOCATION)
    agents = list(agent_engines.list())
    if not agents:
        print("No Agent Engine agents found.")
        return
    for a in agents:
        print(f"  {a.resource_name}  —  {a.display_name}")


def delete_agent(agent_resource_name: str) -> None:
    """Delete a deployed Agent Engine agent."""
    logger.info("Deleting agent: %s", agent_resource_name)
    remote_agent = agent_engines.get(agent_resource_name)
    remote_agent.delete(force=True)
    logger.info("✅ Agent deleted.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="Deploy and manage the FactSet Agent on Vertex AI Agent Engine"
    )
    parser.add_argument("--deploy", action="store_true",
                        help="Package and deploy the agent to Agent Engine.")
    parser.add_argument("--query", type=str,
                        help="Query string to send to a deployed agent.")
    parser.add_argument("--agent-id", type=str,
                        help="Full Agent Engine resource name (required for --query and --delete).")
    parser.add_argument("--list", action="store_true",
                        help="List all deployed Agent Engine agents.")
    parser.add_argument("--delete", action="store_true",
                        help="Delete the agent specified by --agent-id.")
    args = parser.parse_args()

    validate_config()
    init_vertex()

    if args.deploy:
        deploy()
    elif args.query:
        if not args.agent_id:
            parser.error("--query requires --agent-id")
        result = query_deployed(args.agent_id, args.query)
        print(result)
    elif args.list:
        list_agents()
    elif args.delete:
        if not args.agent_id:
            parser.error("--delete requires --agent-id")
        delete_agent(args.agent_id)
    else:
        # Default: deploy
        logger.info("No action specified — defaulting to --deploy")
        deploy()
