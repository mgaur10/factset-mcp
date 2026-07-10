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
agent.py
========
ADK-based financial research agent using the FactSet AI-Ready Data MCP server.

Architecture:
  - Credentials: FactSet OAuth client credentials → Secret Manager → token_provider.py
  - Tool discovery: Agent Registry (ApiRegistry) OR direct MCPToolset connection
  - Transport: MCP Streamable HTTP (https://mcp.factset.com/content/v1)
  - Runtime: Compatible with local execution, Cloud Run, and Vertex AI Agent Engine

Security:
  - No hardcoded credentials or tokens anywhere in this file.
  - All secrets are retrieved from Secret Manager at runtime.
  - Tool access is restricted to a declared allow-list via tool_filter.
  - Model Armor is enforced at the GCP folder level (separate infra layer).

Usage:
  # Local execution with ADC / Workload Identity
  python agent.py

  # Interactive mode
  python agent.py --interactive

  # Single query
  python agent.py --query "What is the P/E ratio for Microsoft?"
"""

import argparse
import asyncio
import logging
import os
import sys

from google.adk.agents import LlmAgent
from google.adk.runners import Runner
from google.adk.sessions import InMemorySessionService
from google.adk.tools.mcp_tool.mcp_toolset import (
    MCPToolset,
    StreamableHTTPConnectionParams,
)
from google.genai.types import Content, Part

from token_provider import FactSetTokenProvider

# ---------------------------------------------------------------------------
# Logging configuration
# ---------------------------------------------------------------------------
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    stream=sys.stdout,
)
logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Configuration (sourced from environment variables — never hardcoded)
# ---------------------------------------------------------------------------
GCP_PROJECT_ID = os.environ.get("GCP_PROJECT_ID")
GCP_LOCATION = os.environ.get("GCP_LOCATION", "us-central1")
GEMINI_MODEL = os.environ.get("GEMINI_MODEL", "gemini-2.5-pro")
FACTSET_MCP_URL = os.environ.get("FACTSET_MCP_URL", "https://mcp.factset.com/content/v1")

# ---------------------------------------------------------------------------
# Tool allow-list — only expose the tools this agent actually needs.
# This reduces the attack surface and prevents accidental misuse.
# Update this list as your agent's requirements evolve.
# ---------------------------------------------------------------------------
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


def validate_config() -> None:
    """Validate required environment variables are set."""
    if not GCP_PROJECT_ID:
        raise ValueError(
            "GCP_PROJECT_ID environment variable is required. "
            "Set it to your GCP project ID where FactSet secrets are stored."
        )
    logger.info("Configuration validated. Project: %s, Location: %s", GCP_PROJECT_ID, GCP_LOCATION)


async def build_agent() -> tuple[LlmAgent, MCPToolset]:
    """
    Construct the FactSet financial research agent.

    Returns:
        (agent, toolset) — caller is responsible for closing the toolset
        when done (important for proper MCP session cleanup).
    """
    logger.info("Initializing FactSet token provider...")
    token_provider = FactSetTokenProvider(project_id=GCP_PROJECT_ID)

    # Fetch the initial token to validate credentials before building the agent.
    # This surfaces auth errors early (fail-fast principle).
    logger.info("Performing initial token fetch to validate credentials...")
    initial_token = await token_provider.get_token()
    logger.info("FactSet credentials validated successfully.")

    logger.info("Building MCPToolset with Streamable HTTP transport...")
    factset_toolset = MCPToolset(
        connection_params=StreamableHTTPConnectionParams(
            url=FACTSET_MCP_URL,
            headers={"Authorization": f"Bearer {initial_token}"},
            # For long-running agents (session > token lifetime), uncomment to
            # enable automatic token refresh on each MCP connection:
            # token_provider=token_provider.get_token,
        ),
        # Restrict agent to only the declared tools — least-privilege for tools.
        tool_filter=ALLOWED_TOOLS,
    )
    logger.info("MCPToolset configured. Tools will be discovered on first agent invocation.")

    agent = LlmAgent(
        model=GEMINI_MODEL,
        name="factset_financial_research_agent",
        description=(
            "A financial research assistant with real-time access to FactSet's "
            "institutional-grade financial data platform."
        ),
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
1. Always search for the entity first if you're unsure of the FactSet identifier.
2. Cite the data source and date/period for every data point you provide.
3. Clearly note when data is estimated vs. reported (actuals).
4. If a user asks about a private company without FactSet coverage, say so explicitly.
5. Do not make investment recommendations — present facts and analysis only.
6. Format financial figures clearly with units (e.g., "$4.2B", "42.3%", "3.5x").
""",
        tools=[factset_toolset],
    )

    return agent, factset_toolset


async def run_single_query(agent: LlmAgent, query: str) -> str:
    """Run a single query against the agent and return the response."""
    session_service = InMemorySessionService()
    runner = Runner(agent=agent, app_name="factset_agent", session_service=session_service)

    session = await session_service.create_session(
        app_name="factset_agent",
        user_id="user",
    )

    # Content/Part are imported at the top of the module
    user_message = Content(role="user", parts=[Part(text=query)])

    response_text = ""
    async for event in runner.run_async(
        user_id="user",
        session_id=session.id,
        new_message=user_message,
    ):
        if event.is_final_response() and event.content:
            for part in event.content.parts:
                if part.text:
                    response_text += part.text

    return response_text


async def run_interactive(agent: LlmAgent) -> None:
    """Run an interactive REPL session with the agent."""
    print("\n🏦 FactSet Financial Research Agent")
    print("=" * 50)
    print("Type your financial research query, or 'quit' to exit.\n")

    while True:
        try:
            query = input("Query> ").strip()
        except (EOFError, KeyboardInterrupt):
            print("\nExiting...")
            break

        if not query:
            continue
        if query.lower() in ("quit", "exit", "q"):
            print("Goodbye!")
            break

        print("\n⏳ Fetching data from FactSet...")
        try:
            response = await run_single_query(agent, query)
            print(f"\n{response}\n")
            print("-" * 50)
        except Exception as e:
            logger.error("Error processing query: %s", e)
            print(f"\n❌ Error: {e}\n")


async def main(args: argparse.Namespace) -> None:
    """Main entry point."""
    validate_config()

    agent, toolset = await build_agent()

    try:
        if args.interactive:
            await run_interactive(agent)
        elif args.query:
            response = await run_single_query(agent, args.query)
            print(response)
        else:
            # Default: run a self-test query to verify connectivity
            logger.info("Running connectivity self-test...")
            test_query = "Search for Apple Inc. on FactSet and retrieve its current price."
            response = await run_single_query(agent, test_query)
            print("Self-test response:")
            print(response)
    finally:
        # Always close the MCP toolset to clean up the MCP session
        logger.info("Closing FactSet MCP session...")
        await toolset.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="FactSet Financial Research Agent (powered by Google ADK + MCP)"
    )
    parser.add_argument(
        "--interactive",
        action="store_true",
        help="Run in interactive REPL mode.",
    )
    parser.add_argument(
        "--query",
        type=str,
        help="Run a single query and exit.",
    )
    args = parser.parse_args()

    asyncio.run(main(args))
