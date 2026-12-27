"""
Tests for openai.py provider module.

Removed with the API rewrite: chat() tests — the provider has no chat method.
"""

import asyncio
import unittest
from unittest.mock import MagicMock, patch

from cortex.providers import ModelCapability, ProviderType
from cortex.providers.openai import OpenAIProvider

from tests.fakes import make_cm, make_response, make_session_class

FAKE_KEY = "sk-test-fake-key-1234567890"


class TestOpenAIProvider(unittest.TestCase):
    """Test OpenAI Provider."""

    def setUp(self):
        """Set up test fixtures with a fake API key."""
        env_patcher = patch.dict("os.environ", {"OPENAI_API_KEY": FAKE_KEY})
        env_patcher.start()
        self.addCleanup(env_patcher.stop)
        self.provider = OpenAIProvider()

    def test_initialization(self):
        """Test OpenAI provider initialization."""
        self.assertEqual(self.provider.name, "openai")
        self.assertEqual(self.provider.provider_type, ProviderType.ONLINE)
        self.assertTrue(self.provider.requires_api_key)
        self.assertEqual(self.provider.api_key, FAKE_KEY)

    def _fetch(self, status, *model_ids):
        """Fetch models from an API that answers with the given status and ids."""
        payload = {"data": [{"id": model_id, "owned_by": "openai"} for model_id in model_ids]}
        session = MagicMock()
        session.get = MagicMock(return_value=make_cm(make_response(status, payload)))
        with patch("aiohttp.ClientSession", make_session_class(session)):
            models = asyncio.run(self.provider.fetch_models())
        args, kwargs = session.get.call_args
        self.assertEqual(args, ("https://api.openai.com/v1/models",))
        self.assertEqual(kwargs["headers"], {"Authorization": f"Bearer {FAKE_KEY}"})
        return models

    def test_fetch_models_without_key(self):
        """Test that nothing is listed or requested without a key, and that a hint says why."""
        self.assertIsNone(self.provider.missing_key_hint())

        self.provider.api_key = ""
        with patch("aiohttp.ClientSession") as session_class:
            self.assertEqual(asyncio.run(self.provider.fetch_models()), [])

        session_class.assert_not_called()
        self.assertIn("OPENAI_API_KEY", self.provider.missing_key_hint())

    def test_fetch_models_lists_only_chat_models_of_the_api(self):
        """Test the filter on the ids, and that nothing is added to what the API lists."""
        chat_models = ["gpt-9", "gpt-9-mini-2030-01-01", "chatgpt-9-latest", "o9-mini", "o9"]
        chat_models.append("ft:gpt-9:org::abc")

        models = self._fetch(
            200,
            *chat_models,
            "whisper-1",
            "dall-e-3",
            "sora-2",
            "omni-moderation-latest",
            "text-embedding-3-small",
            "gpt-image-1",
            "gpt-9-transcribe",
            "gpt-9-mini-tts",
            "gpt-realtime",
            "gpt-9-audio-preview",
            "gpt-3.5-turbo-instruct",
        )

        self.assertEqual([m.id for m in models], chat_models)
        for model in models:
            self.assertEqual((model.provider, model.online), ("openai", True))
            self.assertIn(ModelCapability.CODE, model.capabilities, model.id)

    def test_fetch_models_failure_is_logged(self):
        """Test that a refused or failed request lists nothing and is reported."""
        with self.assertLogs("cortex.providers.openai", "WARNING") as logs:
            self.assertEqual(self._fetch(401), [])
        self.assertIn("401", logs.output[0])

        session = MagicMock()
        session.get = MagicMock(side_effect=asyncio.TimeoutError())
        with patch("aiohttp.ClientSession", make_session_class(session)):
            with self.assertLogs("cortex.providers.openai", "WARNING") as logs:
                self.assertEqual(asyncio.run(self.provider.fetch_models()), [])
        self.assertIn("TimeoutError", logs.output[0])

    def test_limits_are_not_guessed(self):
        """Test that given limits are kept, and that others are 0, which means unknown."""
        given = {"context_window": 200000, "max_output_tokens": 100000}
        for api_data, context, output in ((given, 200000, 100000), ({}, 0, 0)):
            for model_id in ("o9", "gpt-4-turbo"):
                model = self.provider._create_model_info(model_id, api_data)
                self.assertEqual(model.context_window, context)
                self.assertEqual(model.metadata["output_tokens"], output)

    def test_reasoning_models_are_recognized(self):
        """Test that the o-series is told by its form, not by the letter and digit anywhere."""
        describe = self.provider._generate_description
        self.assertEqual(describe("o9-mini", "openai"), "Advanced reasoning model")
        self.assertNotEqual(describe("gpt-9-pro1", "openai"), "Advanced reasoning model")

    def test_capabilities_inference(self):
        """Test capability inference from model ids."""
        caps = self.provider._extract_capabilities_from_permissions([], "gpt-4o")
        self.assertIn(ModelCapability.CHAT, caps)
        self.assertIn(ModelCapability.CODE, caps)
        self.assertIn(ModelCapability.VISION, caps)

        embed_caps = self.provider._extract_capabilities_from_permissions(
            [], "text-embedding-3-small"
        )
        self.assertEqual(embed_caps, [ModelCapability.EMBEDDING])

    def test_check_api_key(self):
        """Test API key validation."""
        self.assertTrue(self.provider._check_api_key())

        with patch.dict("os.environ", {"OPENAI_API_KEY": ""}):
            self.assertFalse(OpenAIProvider()._check_api_key())

        with patch.dict("os.environ", {"OPENAI_API_KEY": "short"}):
            self.assertFalse(OpenAIProvider()._check_api_key())

    def test_cloud_model_lifecycle(self):
        """Test that cloud models need no download or local server."""
        self.assertTrue(asyncio.run(self.provider.download_model("gpt-4o")))
        self.assertTrue(asyncio.run(self.provider.is_model_available("gpt-4o")))
        self.assertTrue(asyncio.run(self.provider.start_server("gpt-4o")))
        self.assertTrue(asyncio.run(self.provider.stop_server()))

    def test_get_server_status(self):
        """Test API status reporting."""
        status = asyncio.run(self.provider.get_server_status())

        self.assertTrue(status["running"])
        self.assertEqual(status["type"], "api")
        self.assertTrue(status["api_key_configured"])


if __name__ == "__main__":
    unittest.main()
