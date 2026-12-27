"""
Anthropic Claude Provider

Provides access to Claude models via Anthropic API.
"""

import logging
import os
from typing import Any, Dict, List, Optional

import aiohttp

from . import BaseProvider, ModelCapability, ModelInfo, ProviderType

logger = logging.getLogger(__name__)


class AnthropicProvider(BaseProvider):
    """Provider for Anthropic Claude models."""

    # Canonical name: matches the config key, ModelInfo.provider stamps, and
    # user-facing docs ("claude") — NOT the class-name-derived "anthropic",
    # which made every registry lookup for this provider return None.
    name = "claude"

    ANTHROPIC_API = "https://api.anthropic.com/v1"
    API_VERSION = "2026-10-21"
    LIST_TIMEOUT = aiohttp.ClientTimeout(total=10)
    # Stops a server that never reports the last page
    MAX_PAGES = 20

    # Shown when the API cannot be asked. Source, with context window and output limit:
    # https://platform.claude.com/docs/en/models/overview
    FALLBACK_MODEL_IDS = ("claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5")
    FALLBACK_LIMITS = {"max_input_tokens": 1000000, "max_tokens": 128000}

    @property
    def provider_type(self) -> ProviderType:
        """Anthropic is an online API provider."""
        return ProviderType.ONLINE

    @property
    def requires_api_key(self) -> bool:
        """Anthropic requires an API key."""
        return True

    def __init__(self, config: Optional[Dict[str, Any]] = None):
        """Initialize Anthropic provider."""
        super().__init__(config)
        # Try multiple environment variable names
        self.api_key = os.environ.get("ANTHROPIC_API_KEY") or os.environ.get("CLAUDE_API_KEY") or ""

    async def fetch_models(self) -> List[ModelInfo]:
        """Fetch available Claude models, or a short static list if the API cannot be asked."""
        models = await self._fetch_from_api() if self.api_key else None
        if models is None:
            return self._get_fallback_models()
        logger.info(f"Fetched {len(models)} models from the Anthropic API")
        return models

    async def _fetch_from_api(self) -> Optional[List[ModelInfo]]:
        """Return the models the API lists, which leaves out retired ones; None on failure."""
        headers = {"x-api-key": self.api_key, "anthropic-version": self.API_VERSION}
        params = {"limit": 1000}
        models = []
        try:
            async with aiohttp.ClientSession() as session:
                for _ in range(self.MAX_PAGES):
                    async with session.get(
                        f"{self.ANTHROPIC_API}/models",
                        headers=headers,
                        params=dict(params),
                        timeout=self.LIST_TIMEOUT,
                    ) as response:
                        if response.status != 200:
                            logger.warning(
                                f"Anthropic returned HTTP {response.status} for the model list"
                            )
                            return None
                        data = await response.json()
                    models += [self._create_model_info(m["id"], m) for m in data.get("data", [])]
                    if not data.get("has_more") or not data.get("last_id"):
                        break
                    params["after_id"] = data["last_id"]
        except Exception as e:
            # Not the text of the error, which can quote the request
            logger.warning(f"Failed to fetch the Anthropic model list: {type(e).__name__}")
            return None
        return models

    def _get_fallback_models(self) -> List[ModelInfo]:
        """Return the models to show when the API cannot be asked."""
        details = {**self.FALLBACK_LIMITS, "capabilities": {"image_input": {"supported": True}}}
        return [
            self._create_model_info(model_id, details, from_api=False)
            for model_id in self.FALLBACK_MODEL_IDS
        ]

    def _create_model_info(
        self, model_id: str, api_data: Dict[str, Any], from_api: bool = True
    ) -> ModelInfo:
        """Create ModelInfo from an entry of the API's model list."""
        name = api_data.get("display_name") or self._format_model_name(model_id)

        # Both can be null
        context = api_data.get("max_input_tokens") or 200000
        output = api_data.get("max_tokens") or 8192

        capabilities = [ModelCapability.CHAT, ModelCapability.CODE]
        image_input = (api_data.get("capabilities") or {}).get("image_input") or {}
        if image_input.get("supported"):
            capabilities += [ModelCapability.VISION, ModelCapability.MULTIMODAL]

        description = f"{name} - Anthropic language model"

        return ModelInfo(
            id=model_id,
            name=name,
            provider="claude",
            size_gb=0,  # Cloud model
            ram_gb=0,  # Cloud model
            context_window=context,
            capabilities=capabilities,
            online=True,
            open_source=False,
            recommended_ram=0,
            description=description or f"Claude model: {name}",
            metadata={
                "output_tokens": output,
                "available": self._check_api_key(),
                "from_api": from_api,
            },
        )

    def _format_model_name(self, model_id: str) -> str:
        """Format model ID into a display name when API doesn't provide one."""
        # Remove claude- prefix for cleaner name
        name = model_id
        if name.startswith("claude-"):
            name = name[7:]

        # Convert to title case and replace hyphens
        parts = name.split("-")
        formatted_parts = []

        for part in parts:
            # Date check MUST precede the version check: an 8-digit date is
            # also all-digits, so the old order made this branch unreachable
            # and IDs rendered as "Claude 3 Opus 20240229".
            if len(part) == 8 and part.isdigit():
                # Date in YYYYMMDD format
                try:
                    year = part[:4]
                    month = int(part[4:6])
                    months = [
                        "",
                        "Jan",
                        "Feb",
                        "Mar",
                        "Apr",
                        "May",
                        "Jun",
                        "Jul",
                        "Aug",
                        "Sep",
                        "Oct",
                        "Nov",
                        "Dec",
                    ]
                    formatted_parts.append(f"({months[month]} {year})")
                except (ValueError, IndexError, KeyError):
                    # Date parsing failed, skip this part
                    pass
            elif part.replace(".", "").isdigit():
                # Version numbers (3, 3.5, ...) stay as-is
                formatted_parts.append(part)
            else:
                formatted_parts.append(part.title())

        return "Claude " + " ".join(formatted_parts)

    def _check_api_key(self) -> bool:
        """Check if API key is configured."""
        return bool(self.api_key and len(self.api_key) > 10)

    async def download_model(self, model_id: str, progress_callback=None) -> bool:
        """Cloud models don't need downloading."""
        return True

    async def is_model_available(self, model_id: str) -> bool:
        """Check if model is available (API key configured)."""
        return self._check_api_key()

    async def start_server(self, model_id: str, **kwargs) -> bool:
        """No server needed for API access."""
        return True

    async def stop_server(self) -> bool:
        """No server to stop."""
        return True

    async def get_server_status(self) -> Dict[str, Any]:
        """Get API status."""
        return {
            "running": True,
            "type": "api",
            "api_key_configured": self._check_api_key(),
            "endpoint": "https://api.anthropic.com",
        }
