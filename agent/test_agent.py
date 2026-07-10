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
test_agent.py
=============
Unit and integration tests for the FactSet ADK agent.

Run:
  # Unit tests only (no FactSet credentials required)
  pytest agent/test_agent.py -m unit

  # Integration tests (requires GCP_PROJECT_ID + valid FactSet credentials)
  pytest agent/test_agent.py -m integration
"""

import os
import time
from unittest.mock import AsyncMock, MagicMock, patch

import pytest

# ---------------------------------------------------------------------------
# Unit Tests – Token Provider
# ---------------------------------------------------------------------------

class TestFactSetTokenProvider:
    """Tests for the token provider without hitting real APIs."""

    def test_imports_cleanly(self):
        """Verify the token provider module imports without errors."""
        from token_provider import FactSetTokenProvider
        assert FactSetTokenProvider is not None

    @pytest.mark.unit
    @pytest.mark.asyncio
    @patch("token_provider.secretmanager.SecretManagerServiceClient")
    @patch("token_provider.httpx.AsyncClient")
    async def test_get_token_success(self, mock_httpx_class, mock_sm_class):
        """Token provider fetches token successfully and caches it."""
        from token_provider import FactSetTokenProvider

        # Mock Secret Manager
        mock_sm_instance = MagicMock()
        mock_sm_class.return_value = mock_sm_instance
        mock_sm_instance.access_secret_version.return_value = MagicMock(
            payload=MagicMock(data=b"fake-secret")
        )

        # Mock httpx
        mock_response = MagicMock()
        mock_response.json.return_value = {
            "access_token": "test-access-token",
            "expires_in": 3600,
            "token_type": "Bearer",
        }
        mock_response.raise_for_status = MagicMock()

        mock_http_instance = AsyncMock()
        mock_http_instance.__aenter__ = AsyncMock(return_value=mock_http_instance)
        mock_http_instance.__aexit__ = AsyncMock(return_value=None)
        mock_http_instance.post = AsyncMock(return_value=mock_response)
        mock_httpx_class.return_value = mock_http_instance

        provider = FactSetTokenProvider(project_id="YOUR_PROJECT_ID")
        token = await provider.get_token()

        assert token == "test-access-token"

    @pytest.mark.unit
    @pytest.mark.asyncio
    @patch("token_provider.secretmanager.SecretManagerServiceClient")
    @patch("token_provider.httpx.AsyncClient")
    async def test_token_caching(self, mock_httpx_class, mock_sm_class):
        """Token is cached and not re-fetched within validity window."""
        from token_provider import FactSetTokenProvider

        mock_sm_instance = MagicMock()
        mock_sm_class.return_value = mock_sm_instance
        mock_sm_instance.access_secret_version.return_value = MagicMock(
            payload=MagicMock(data=b"fake-secret")
        )

        mock_response = MagicMock()
        mock_response.json.return_value = {
            "access_token": "cached-token",
            "expires_in": 3600,
        }
        mock_response.raise_for_status = MagicMock()

        mock_http_instance = AsyncMock()
        mock_http_instance.__aenter__ = AsyncMock(return_value=mock_http_instance)
        mock_http_instance.__aexit__ = AsyncMock(return_value=None)
        mock_http_instance.post = AsyncMock(return_value=mock_response)
        mock_httpx_class.return_value = mock_http_instance

        provider = FactSetTokenProvider(project_id="test-project")

        token1 = await provider.get_token()
        token2 = await provider.get_token()  # Should use cache

        assert token1 == token2 == "cached-token"
        # httpx.post should only be called once (second call uses cache)
        assert mock_http_instance.post.call_count == 1

    @pytest.mark.unit
    def test_refresh_buffer_constant(self):
        """Verify the refresh buffer is set to a reasonable value."""
        from token_provider import FactSetTokenProvider
        provider = FactSetTokenProvider(project_id="YOUR_PROJECT_ID")
        assert 60 <= provider.REFRESH_BUFFER_SECONDS <= 600


# ---------------------------------------------------------------------------
# Unit Tests – Agent Configuration
# ---------------------------------------------------------------------------

class TestAgentConfiguration:
    """Tests for agent module configuration and imports."""

    @pytest.mark.unit
    def test_allowed_tools_list_not_empty(self):
        """ALLOWED_TOOLS in agent.py must contain at least one tool name."""
        agent_path = os.path.join(os.path.dirname(__file__), "agent.py")
        with open(agent_path) as f:
            source = f.read()
        # Extract the ALLOWED_TOOLS list via simple parsing
        import ast
        tree = ast.parse(source)
        allowed_tools = None
        for node in ast.walk(tree):
            if isinstance(node, ast.Assign):
                for target in node.targets:
                    if isinstance(target, ast.Name) and target.id == "ALLOWED_TOOLS":
                        allowed_tools = [elt.s for elt in node.value.elts
                                         if isinstance(elt, ast.Constant)]
        assert allowed_tools is not None, "ALLOWED_TOOLS not found in agent.py"
        assert len(allowed_tools) > 0, "ALLOWED_TOOLS must not be empty"
        # All tool names should also appear in toolspec.json
        import json
        toolspec_path = os.path.join(os.path.dirname(__file__), "..", "toolspec.json")
        with open(toolspec_path) as f:
            toolspec = json.load(f)
        toolspec_names = {t["name"] for t in toolspec["tools"]}
        for tool in allowed_tools:
            assert tool in toolspec_names, (
                f"Tool '{tool}' in ALLOWED_TOOLS is not declared in toolspec.json"
            )

    @pytest.mark.unit
    def test_mcp_url_is_https(self):
        """FactSet MCP URL must use HTTPS."""
        import os
        url = os.environ.get("FACTSET_MCP_URL", "https://mcp.factset.com/content/v1")
        assert url.startswith("https://"), f"MCP URL must use HTTPS, got: {url}"


# ---------------------------------------------------------------------------
# Integration Tests – Require real credentials
# ---------------------------------------------------------------------------

@pytest.mark.integration
class TestFactSetIntegration:
    """
    Integration tests that require:
    - GCP_PROJECT_ID environment variable
    - Valid FactSet credentials stored in Secret Manager
    - Network access to mcp.factset.com

    Run with: pytest -m integration
    """

    @pytest.mark.asyncio
    async def test_token_fetch_real_credentials(self):
        """Verify we can obtain a real FactSet OAuth token."""
        import os
        project_id = os.environ.get("GCP_PROJECT_ID")
        if not project_id:
            pytest.skip("GCP_PROJECT_ID not set — skipping integration test")

        from token_provider import FactSetTokenProvider
        provider = FactSetTokenProvider(project_id=project_id)
        token = await provider.get_token()

        assert token is not None
        assert len(token) > 10
        assert isinstance(token, str)

    @pytest.mark.asyncio
    async def test_mcp_connectivity(self):
        """Verify the FactSet MCP server is reachable and responds."""
        import os
        import httpx

        project_id = os.environ.get("GCP_PROJECT_ID")
        if not project_id:
            pytest.skip("GCP_PROJECT_ID not set — skipping integration test")

        from token_provider import FactSetTokenProvider
        provider = FactSetTokenProvider(project_id=project_id)
        token = await provider.get_token()

        # Send MCP initialize request
        mcp_url = os.environ.get("FACTSET_MCP_URL", "https://mcp.factset.com/content/v1")
        async with httpx.AsyncClient(timeout=30) as client:
            response = await client.post(
                mcp_url,
                json={
                    "jsonrpc": "2.0",
                    "id": 1,
                    "method": "initialize",
                    "params": {
                        "protocolVersion": "2024-11-05",
                        "capabilities": {},
                        "clientInfo": {"name": "test-client", "version": "1.0.0"},
                    },
                },
                headers={
                    "Authorization": f"Bearer {token}",
                    "Content-Type": "application/json",
                },
            )

        assert response.status_code == 200, f"MCP init failed: {response.text}"
        data = response.json()
        assert "result" in data or "serverInfo" in str(data)
