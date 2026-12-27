"""
Google Gemini Provider

Provides access to Gemini models via Google AI API.
"""

import logging
import os
from typing import Any, Dict, List, Optional

import aiohttp

from . import BaseProvider, ModelCapability, ModelInfo, ProviderType

logger = logging.getLogger(__name__)


class GoogleProvider(BaseProvider):
    """Provider for Google Gemini models."""

    # Canonical name: matches the config key and ModelInfo.provider ("gemini"),
    # not the class-name-derived "google" (see BaseProvider.name).
    name = "gemini"

    GOOGLE_AI_API = "https://generativelanguage.googleapis.com/v1beta"

    LIST_TIMEOUT = aiohttp.ClientTimeout(total=10)
    # Stops a server that never reports the last page
    MAX_PAGES = 20

    # Shown when the API cannot be asked, in the form the API uses. Source:
    # https://aistudio.google.com/docs/models
    FALLBACK_MODELS = [
        {
            "name": f"models/{model_id}",
            "displayName": name,
            "description": "Takes text, images, video, audio and documents",
            "inputTokenLimit": 1048576,
            "outputTokenLimit": 65536,
            "supportedGenerationMethods": ["generateContent"],
        }
        for model_id, name in (
            ("gemini-4-carbon", "Gemini 4 Carbon"),
            ("gemini-3.8-flash", "Gemini 3.8 Flash"),
        )
    ]

    @property
    def provider_type(self) -> ProviderType:
        """Google is an online API provider."""
        return ProviderType.ONLINE

    @property
    def requires_api_key(self) -> bool:
        """Google requires an API key."""
        return True

    def __init__(self, config: Optional[Dict[str, Any]] = None):
        """Initialize Google provider."""
        super().__init__(config)
        self.api_key = (
            os.environ.get("GEMINI_API_KEY")
            or os.environ.get("GOOGLE_API_KEY")
            or os.environ.get("GOOGLE_AI_API_KEY")
            or ""
        )

    async def fetch_models(self) -> List[ModelInfo]:
        """Fetch available Gemini models, or a short static list if the API cannot be asked."""
        models = await self._fetch_from_api() if self.api_key else None
        if models is None:
            return [self._create_model_info(m, from_api=False) for m in self.FALLBACK_MODELS]
        logger.info(f"Fetched {len(models)} models from Google AI API")
        return models

    async def _fetch_from_api(self) -> Optional[List[ModelInfo]]:
        """Return the Gemini models that generate content; None if the request fails."""
        # In a header, because URLs end up in error messages
        headers = {"x-goog-api-key": self.api_key}
        params = {"pageSize": 1000}
        models = []
        try:
            async with aiohttp.ClientSession() as session:
                for _ in range(self.MAX_PAGES):
                    async with session.get(
                        f"{self.GOOGLE_AI_API}/models",
                        headers=headers,
                        params=dict(params),
                        timeout=self.LIST_TIMEOUT,
                    ) as response:
                        if response.status != 200:
                            logger.warning(
                                f"Google AI API returned HTTP {response.status} for the model list"
                            )
                            return None
                        data = await response.json()
                    models += [
                        self._create_model_info(m)
                        for m in data.get("models", [])
                        if "gemini" in m.get("name", "").lower()
                        and "generateContent" in m.get("supportedGenerationMethods", [])
                    ]
                    if not data.get("nextPageToken"):
                        break
                    params["pageToken"] = data["nextPageToken"]
        except Exception as e:
            # Not the text of the error, which can quote the request
            logger.warning(f"Failed to fetch from Google AI API: {type(e).__name__}")
            return None
        return models

    def _create_model_info(self, model_data: Dict[str, Any], from_api: bool = True) -> ModelInfo:
        """Create ModelInfo from an entry of the API's model list."""
        model_id = model_data["name"].split("/")[-1]
        metadata = self._infer_model_metadata(model_id, model_data)
        return ModelInfo(
            id=model_id,
            name=metadata["name"],
            provider="gemini",
            size_gb=0,
            ram_gb=0,
            context_window=metadata["context"],
            capabilities=metadata["capabilities"],
            online=True,
            open_source=False,
            recommended_ram=0,
            description=metadata["description"],
            metadata={
                "output_tokens": metadata["output"],
                "available": self._check_api_key(),
                "from_api": from_api,
            },
        )

    def _infer_model_metadata(self, model_id: str, model_data: Dict[str, Any]) -> Dict[str, Any]:
        """Extract metadata from API response - Google provides excellent metadata!"""
        # Google API provides: name, baseModelId, version, displayName, description,
        # inputTokenLimit, outputTokenLimit, supportedGenerationMethods, temperature,
        # maxTemperature, topP, topK, thinking

        # Use ALL available API fields
        metadata = {
            "name": model_data.get("displayName") or self._format_model_name(model_id),
            "context": model_data.get("inputTokenLimit", 32768),
            "output": model_data.get("outputTokenLimit", 8192),
            "capabilities": self._extract_capabilities_from_api(model_data),
            "description": model_data.get("description", ""),
            # Store additional API metadata
            "version": model_data.get("version"),
            "base_model": model_data.get("baseModelId"),
            "temperature": model_data.get("temperature"),
            "max_temperature": model_data.get("maxTemperature"),
            "top_p": model_data.get("topP"),
            "top_k": model_data.get("topK"),
            "thinking": model_data.get("thinking", False),
        }

        # If description is empty, generate one from available data
        if not metadata["description"]:
            if metadata.get("thinking"):
                metadata["description"] = "Reasoning model with transparent thinking"
            elif metadata["context"] >= 1000000:
                metadata["description"] = (
                    f"Model with {metadata['context'] // 1000000}M token context"
                )
            elif "embedding" in model_id.lower():
                metadata["description"] = "Text embedding model"
            elif metadata["version"]:
                metadata["description"] = f"Gemini model v{metadata['version']}"
            else:
                metadata["description"] = "Gemini model"

        return metadata

    def _format_model_name(self, model_id: str) -> str:
        """Format model ID into display name when API doesn't provide one."""
        # Remove models/ prefix if present
        if model_id.startswith("models/"):
            model_id = model_id[7:]

        # Convert gemini-x.y-type to Gemini X.Y Type
        parts = model_id.split("-")
        if parts[0].lower() == "gemini":
            name_parts = ["Gemini"]
            i = 1
            while i < len(parts):
                if parts[i].replace(".", "").isdigit():
                    # Version number
                    name_parts.append(parts[i])
                elif parts[i] in ["pro", "flash", "nano", "ultra"]:
                    name_parts.append(parts[i].title())
                elif parts[i] == "exp":
                    name_parts.append("Experimental")
                elif parts[i] == "8b":
                    name_parts.append("8B")
                elif parts[i] == "vision":
                    name_parts.append("Vision")
                elif parts[i] == "thinking":
                    name_parts.append("Thinking")
                elif parts[i].isdigit() and len(parts[i]) >= 3:
                    # Skip version numbers like 001, 002
                    pass
                else:
                    name_parts.append(parts[i].title())
                i += 1
            return " ".join(name_parts)

        # For embedding models
        if "embedding" in model_id.lower():
            return model_id.replace("-", " ").title()

        return model_id

    def _extract_capabilities_from_api(self, model_data: Dict[str, Any]) -> List[ModelCapability]:
        """Extract capabilities from API response data."""
        capabilities = []

        # Check supported generation methods from API
        methods = model_data.get("supportedGenerationMethods", [])
        if "generateContent" in methods or "generateAnswer" in methods:
            capabilities.append(ModelCapability.CHAT)
        if "embedContent" in methods or "embedText" in methods:
            return [ModelCapability.EMBEDDING]  # Embedding models only do embedding

        # Check model name/baseModelId for capabilities
        model_name = model_data.get("name", "").lower()
        base_model = model_data.get("baseModelId", "").lower()

        # Vision capability
        if "vision" in model_name or "vision" in base_model:
            capabilities.append(ModelCapability.VISION)

        # Check description for multimodal hints
        description = model_data.get("description", "").lower()
        if any(x in description for x in ["multimodal", "image", "video", "audio"]):
            if ModelCapability.VISION not in capabilities:
                capabilities.append(ModelCapability.VISION)
            capabilities.append(ModelCapability.MULTIMODAL)

        # Code capability - most non-embedding Gemini models support code
        if capabilities and ModelCapability.EMBEDDING not in capabilities:
            if "generateContent" in methods:
                capabilities.append(ModelCapability.CODE)

        # Thinking capability
        if model_data.get("thinking"):
            # Thinking models focus on reasoning/code
            if ModelCapability.CODE not in capabilities:
                capabilities.append(ModelCapability.CODE)

        return capabilities if capabilities else [ModelCapability.CHAT]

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
            "endpoint": self.GOOGLE_AI_API,
        }
