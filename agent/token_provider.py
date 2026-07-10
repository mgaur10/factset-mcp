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
token_provider.py
=================
Secure OAuth 2.0 token provider for the FactSet MCP server.

Responsibilities:
  - Retrieves FactSet client credentials from Google Cloud Secret Manager at
    startup (never hardcoded, never logged).
  - Obtains a short-lived Bearer token from FactSet's token endpoint using the
    client_credentials grant.
  - Caches the token in memory and auto-refreshes it before expiry.
  - Exposes a thread-safe callable compatible with ADK MCPToolset's
    `token_provider` parameter.

Security properties:
  - Credentials are read from Secret Manager and NOT stored on disk or in logs.
  - Tokens are cached in memory only for their valid lifetime minus a safety buffer.
  - The token_provider callable is designed to be called once per agent session;
    for long-running agents, the refresh logic ensures tokens never expire mid-session.
"""

import asyncio
import logging
import time
from typing import Optional

import httpx
from google.cloud import secretmanager

logger = logging.getLogger(__name__)


class FactSetTokenProvider:
    """
    Async-safe OAuth 2.0 token provider for FactSet MCP connections.

    Usage:
        provider = FactSetTokenProvider(project_id="YOUR_PROJECT_ID")
        token = await provider.get_token()
        headers = {"Authorization": f"Bearer {token}"}
    """

    # FactSet OAuth token endpoint
    TOKEN_URL = "https://auth.factset.com/as/token.oauth2"

    # Safety buffer: refresh the token this many seconds before it actually expires.
    # Prevents using a token that expires mid-request.
    REFRESH_BUFFER_SECONDS = 300  # 5 minutes

    def __init__(self, project_id: str):
        """
        Args:
            project_id: GCP project ID where FactSet secrets are stored in
                        Secret Manager.
        """
        self._project_id = project_id
        self._secret_client = secretmanager.SecretManagerServiceClient()

        # Token cache
        self._cached_token: Optional[str] = None
        self._token_expiry: float = 0.0

        # Lock to prevent concurrent token fetches
        self._lock = asyncio.Lock()

    # ------------------------------------------------------------------
    # Private helpers
    # ------------------------------------------------------------------

    def _get_secret(self, secret_id: str) -> str:
        """
        Retrieve a secret value from Secret Manager.

        Raises:
            google.api_core.exceptions.NotFound: if the secret does not exist.
            google.api_core.exceptions.PermissionDenied: if the SA lacks access.
        """
        name = f"projects/{self._project_id}/secrets/{secret_id}/versions/latest"
        response = self._secret_client.access_secret_version(request={"name": name})
        return response.payload.data.decode("UTF-8")

    async def _fetch_token(self) -> tuple[str, float]:
        """
        Exchange FactSet client credentials for an OAuth 2.0 access token.

        Returns:
            (access_token, expiry_timestamp) tuple.

        Raises:
            httpx.HTTPStatusError: on non-2xx responses from FactSet auth.
            KeyError: if the response JSON is missing expected fields.
        """
        logger.info("Fetching FactSet OAuth token from Secret Manager + token endpoint...")

        # Read credentials from Secret Manager (never log these values)
        client_id = self._get_secret("factset-oauth-client-id")
        client_secret = self._get_secret("factset-oauth-client-secret")

        async with httpx.AsyncClient(timeout=30) as http_client:
            response = await http_client.post(
                self.TOKEN_URL,
                data={
                    "grant_type": "client_credentials",
                    "client_id": client_id,
                    "client_secret": client_secret,
                    "scope": "mcp",
                },
                headers={"Content-Type": "application/x-www-form-urlencoded"},
            )

        # Clear references to credentials immediately after use
        del client_id, client_secret

        response.raise_for_status()
        data = response.json()

        access_token: str = data["access_token"]
        expires_in: int = data.get("expires_in", 3600)
        expiry = time.monotonic() + expires_in - self.REFRESH_BUFFER_SECONDS

        logger.info(
            "FactSet OAuth token obtained. Expires in %d seconds (buffer: %d s).",
            expires_in,
            self.REFRESH_BUFFER_SECONDS,
        )
        return access_token, expiry

    # ------------------------------------------------------------------
    # Public interface
    # ------------------------------------------------------------------

    async def get_token(self) -> str:
        """
        Returns a valid FactSet Bearer token, fetching or refreshing as needed.

        This method is safe to call concurrently — a lock prevents multiple
        simultaneous token fetches.
        """
        async with self._lock:
            if self._cached_token and time.monotonic() < self._token_expiry:
                logger.debug("Returning cached FactSet token.")
                return self._cached_token

            self._cached_token, self._token_expiry = await self._fetch_token()
            return self._cached_token

    def __call__(self) -> str:
        """
        Synchronous callable interface for use as a token_provider.

        Prefer calling ``await get_token()`` directly from async code.
        This sync shim is intended for non-async callsites (e.g. passing to
        a sync MCPToolset ``token_provider`` parameter).

        Raises RuntimeError if called from inside a running event loop (use
        ``await get_token()`` there instead).
        """
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            loop = None

        if loop and loop.is_running():
            raise RuntimeError(
                "FactSetTokenProvider.__call__() cannot be used from inside a "
                "running async event loop. Use 'await provider.get_token()' instead."
            )
        return asyncio.run(self.get_token())
