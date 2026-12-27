"""
OpenAI Provider

Provides access to GPT models via OpenAI API.
"""

import logging
import os
import re
from typing import Any, Dict, List, Optional

import aiohttp

from . import BaseProvider, ModelCapability, ModelInfo, ProviderType

logger = logging.getLogger(__name__)


class OpenAIProvider(BaseProvider):
    """Provider for OpenAI GPT models."""

    OPENAI_API = "https://api.openai.com/v1"
    LIST_TIMEOUT = aiohttp.ClientTimeout(total=10)

    # The API lists every kind of model and does not say which ones can chat
    CHAT_MODEL = re.compile(r"(ft:)?(gpt-|chatgpt-|o\d)")
    OTHER_MODEL = re.compile(r"image|transcribe|tts|realtime|audio|embedding|moderation|instruct")
    REASONING_MODEL = re.compile(r"(ft:)?o\d")

    @property
    def provider_type(self) -> ProviderType:
        """OpenAI is an online API provider."""
        return ProviderType.ONLINE

    @property
    def requires_api_key(self) -> bool:
        """OpenAI requires an API key."""
        return True

    def __init__(self, config: Optional[Dict[str, Any]] = None):
        """Initialize OpenAI provider."""
        super().__init__(config)
        self.api_key = os.environ.get("OPENAI_API_KEY") or ""

    async def fetch_models(self) -> List[ModelInfo]:
        """Fetch the chat models that the API lists; none without a key or on failure."""
        if not self.api_key:
            logger.info(self.missing_key_hint())
            return []

        try:
            async with aiohttp.ClientSession() as session:
                async with session.get(
                    f"{self.OPENAI_API}/models",
                    headers={"Authorization": f"Bearer {self.api_key}"},
                    timeout=self.LIST_TIMEOUT,
                ) as response:
                    if response.status != 200:
                        logger.warning(f"OpenAI returned HTTP {response.status} for the model list")
                        return []
                    data = await response.json()
            models = [
                self._create_model_info(m["id"], m)
                for m in data.get("data", [])
                if self._is_chat_model(m["id"])
            ]
        except Exception as e:
            # Not the text of the error, which can quote the request
            logger.warning(f"Failed to fetch the OpenAI model list: {type(e).__name__}")
            return []

        logger.info(f"Fetched {len(models)} models from the OpenAI API")
        return models

    def missing_key_hint(self) -> Optional[str]:
        """Say which API key to set, if there is none."""
        return None if self.api_key else "Set OPENAI_API_KEY to list the OpenAI models."

    def _is_chat_model(self, model_id: str) -> bool:
        """Whether a model takes and returns text, going by its id."""
        model = model_id.lower()
        return bool(self.CHAT_MODEL.match(model)) and not self.OTHER_MODEL.search(model)

    def _create_model_info(self, model_id: str, api_data: Dict[str, Any]) -> ModelInfo:
        """Create ModelInfo using API data and minimal inference."""
        # OpenAI API provides: id, object, created, owned_by, parent, root, permission
        created = api_data.get("created")
        owned_by = api_data.get("owned_by", "openai")
        # parent field exists in API but not currently used

        # Format name from ID
        name = self._format_model_name(model_id)

        # Check permissions for capabilities
        permissions = api_data.get("permission", [])
        capabilities = self._extract_capabilities_from_permissions(permissions, model_id)

        # The model list has no limits; 0 means unknown
        context = api_data.get("context_window") or 0
        output = api_data.get("max_output_tokens") or 0

        # Generate description from model type
        description = self._generate_description(model_id, owned_by)

        return ModelInfo(
            id=model_id,
            name=name,
            provider="openai",
            size_gb=0,
            ram_gb=0,
            context_window=context,
            capabilities=capabilities,
            online=True,
            open_source=False,
            recommended_ram=0,
            description=description or f"OpenAI model: {name}",
            metadata={
                "output_tokens": output,
                "available": self._check_api_key(),
                "from_api": bool(api_data),
                "created": created,
                "owned_by": owned_by,
            },
        )

    def _format_model_name(self, model_id: str) -> str:
        """Format model ID into display name."""
        # Basic formatting - convert ID to readable name
        name = model_id

        # Remove common prefixes
        if name.startswith("gpt-"):
            name = "GPT-" + name[4:]
        elif name.startswith("o1-") or name == "o1":
            name = "O1" + (" " + name[3:] if len(name) > 2 else "")
        elif name.startswith("text-"):
            name = "Text " + name[5:]

        # Capitalize parts
        parts = name.split("-")
        formatted = []
        for part in parts:
            if part.lower() in ["gpt", "o1", "o3"]:
                formatted.append(part.upper())
            elif part.replace(".", "").isdigit():
                formatted.append(part)
            elif part.lower() in ["mini", "turbo", "vision", "audio", "realtime", "instruct"]:
                formatted.append(part.title())
            else:
                formatted.append(part.title())

        return " ".join(formatted)

    def _extract_capabilities_from_permissions(
        self, permissions: list, model_id: str
    ) -> List[ModelCapability]:
        """Extract capabilities from permissions and model ID."""
        capabilities = []

        # Check permissions for hints
        for perm in permissions:
            if isinstance(perm, dict):
                if perm.get("allow_fine_tuning"):
                    # Fine-tunable models are usually text generation
                    if ModelCapability.CHAT not in capabilities:
                        capabilities.append(ModelCapability.CHAT)

        # Basic inference from model ID
        model_lower = model_id.lower()
        if "embedding" in model_lower:
            return [ModelCapability.EMBEDDING]
        elif self.REASONING_MODEL.match(model_lower) or any(
            x in model_lower for x in ["gpt", "turbo", "davinci"]
        ):
            if ModelCapability.CHAT not in capabilities:
                capabilities.append(ModelCapability.CHAT)
            # Most GPT models support code
            if "instruct" not in model_lower:
                capabilities.append(ModelCapability.CODE)
            # Vision support
            if "vision" in model_lower or "4o" in model_lower:
                capabilities.append(ModelCapability.VISION)
            # Multimodal
            if "audio" in model_lower or "realtime" in model_lower or "4o" in model_lower:
                if "mini" not in model_lower:
                    capabilities.append(ModelCapability.MULTIMODAL)

        return capabilities if capabilities else [ModelCapability.CHAT]

    def _generate_description(self, model_id: str, owned_by: str) -> str:
        """Generate description based on model type."""
        model_lower = model_id.lower()

        if "embedding" in model_lower:
            return "Text embedding model"
        elif self.REASONING_MODEL.match(model_lower):
            return "Advanced reasoning model"
        elif "gpt-4o" in model_lower:
            return "Multimodal GPT-4 optimized model"
        elif "gpt-4" in model_lower:
            return "Advanced language model"
        elif "gpt-3.5" in model_lower:
            return "Fast and efficient model"
        else:
            return f"OpenAI model by {owned_by}"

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
            "endpoint": self.OPENAI_API,
        }
