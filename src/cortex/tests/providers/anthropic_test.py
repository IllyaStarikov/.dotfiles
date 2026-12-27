"""
Tests for anthropic.py provider module.

Removed with the API rewrite: chat() tests — the provider has no chat method.
Note: download_model() now returns True (a no-op for cloud models) rather
than False.
"""

import asyncio
import unittest
from unittest.mock import MagicMock, patch

from cortex.providers import ModelCapability, ProviderRegistry, ProviderType
from cortex.providers.anthropic import AnthropicProvider

from tests.fakes import make_cm, make_response, make_session_class

FAKE_KEY = "sk-ant-test-fake-key-1234567890"


class TestAnthropicProvider(unittest.TestCase):
    """Test Anthropic Provider."""

    def setUp(self):
        """Set up test fixtures with a fake API key."""
        env_patcher = patch.dict("os.environ", {"ANTHROPIC_API_KEY": FAKE_KEY})
        env_patcher.start()
        self.addCleanup(env_patcher.stop)
        self.provider = AnthropicProvider()

    def test_initialization(self):
        """Test Anthropic provider initialization."""
        # Canonical name matches the config key and ModelInfo.provider stamps
        # ("claude") — the class-derived "anthropic" broke registry lookups.
        self.assertEqual(self.provider.name, "claude")
        self.assertEqual(self.provider.provider_type, ProviderType.ONLINE)
        self.assertTrue(self.provider.requires_api_key)
        self.assertEqual(self.provider.api_key, FAKE_KEY)

    def test_registry_resolves_canonical_name_and_alias(self):
        """get_provider must resolve both 'claude' and the legacy 'anthropic'."""
        registry = ProviderRegistry()
        registry.register(self.provider)
        self.assertIs(registry.get_provider("claude"), self.provider)
        self.assertIs(registry.get_provider("anthropic"), self.provider)

    def test_format_model_name_renders_dates(self):
        """8-digit date suffixes render as (Mon YYYY), not raw digits."""
        self.assertEqual(
            self.provider._format_model_name("claude-3-opus-20240229"),
            "Claude 3 Opus (Feb 2024)",
        )

    def _fetch(self, *responses):
        """Fetch models from an API that gives these answers; return (models, session)."""
        session = MagicMock()
        session.get = MagicMock(side_effect=[make_cm(response) for response in responses])
        with patch("aiohttp.ClientSession", make_session_class(session)):
            return asyncio.run(self.provider.fetch_models()), session

    def test_fetch_models_maps_the_api_answer(self):
        """Test that names, limits and capabilities come from the API."""
        entry = {
            "id": "claude-new-1",
            "display_name": "Claude New 1",
            "max_input_tokens": 1500000,
            "max_tokens": 64000,
            "capabilities": {"image_input": {"supported": True}},
        }

        (model,), session = self._fetch(make_response(200, {"data": [entry], "has_more": False}))

        self.assertEqual((model.id, model.name), ("claude-new-1", "Claude New 1"))
        self.assertEqual(model.context_window, 1500000)
        self.assertEqual(model.metadata["output_tokens"], 64000)
        self.assertTrue(model.metadata["from_api"])
        self.assertIn(ModelCapability.VISION, model.capabilities)
        self.assertEqual(session.get.call_args[0][0], "https://api.anthropic.com/v1/models")
        headers = session.get.call_args[1]["headers"]
        self.assertEqual(headers["x-api-key"], FAKE_KEY)
        self.assertIn("anthropic-version", headers)
        self.assertIsNotNone(session.get.call_args[1]["timeout"].total)

    def test_fetch_models_accepts_null_fields(self):
        """Test a model whose limits and capabilities are not published."""
        entry = {"id": "claude-x", "max_input_tokens": None, "max_tokens": None}
        entry["capabilities"] = None

        (model,), _ = self._fetch(make_response(200, {"data": [entry], "has_more": False}))

        self.assertGreater(model.context_window, 0)
        self.assertGreater(model.metadata["output_tokens"], 0)
        self.assertNotIn(ModelCapability.VISION, model.capabilities)

    def test_fetch_models_reads_every_page(self):
        """Test that the last id of a page asks for the next one."""
        models, session = self._fetch(
            make_response(200, {"data": [{"id": "claude-a"}], "has_more": True, "last_id": "a"}),
            make_response(200, {"data": [{"id": "claude-b"}], "has_more": False}),
        )

        self.assertEqual([m.id for m in models], ["claude-a", "claude-b"])
        self.assertEqual(session.get.call_args[1]["params"]["after_id"], "a")

    def test_fetch_models_failure_gives_the_fallback(self):
        """Test that a refused or broken request is reported without the key."""
        broken = make_response(200)
        broken.json.side_effect = ValueError(f"bad answer to {FAKE_KEY}")
        for response, reason in ((make_response(401), "401"), (broken, "ValueError")):
            with self.assertLogs("cortex.providers.anthropic", "WARNING") as logs:
                models, _ = self._fetch(response)

            self.assertIn(reason, logs.output[0])
            self.assertNotIn(FAKE_KEY, "".join(logs.output))
            self.assertGreater(len(models), 0)
            self.assertFalse(any(m.metadata["from_api"] for m in models))

    def test_fetch_models_without_a_key(self):
        """Test that no request is made and no retired model is offered."""
        with patch.dict("os.environ", {"ANTHROPIC_API_KEY": "", "CLAUDE_API_KEY": ""}):
            self.provider = AnthropicProvider()
        models, session = self._fetch()

        session.get.assert_not_called()
        self.assertGreater(len(models), 0)
        for model in models:
            self.assertNotRegex(model.id, r"claude-(3-|2|instant)")
            self.assertEqual(model.provider, "claude")
            self.assertTrue(model.online)
            self.assertFalse(model.open_source)
            self.assertFalse(model.metadata["available"])
            self.assertIn(ModelCapability.CODE, model.capabilities)
            # The published limits, not those of a model that the API says nothing about
            self.assertEqual(model.context_window, 1000000)
            self.assertEqual(model.metadata["output_tokens"], 128000)

    def test_format_model_name(self):
        """Test model id formatting into display names (versions kept as-is)."""
        self.assertEqual(
            self.provider._format_model_name("claude-3.5-sonnet"),
            "Claude 3.5 Sonnet",
        )

    def test_check_api_key(self):
        """Test API key validation."""
        self.assertTrue(self.provider._check_api_key())

        with patch.dict("os.environ", {"ANTHROPIC_API_KEY": "", "CLAUDE_API_KEY": ""}):
            self.assertFalse(AnthropicProvider()._check_api_key())

    def test_cloud_model_lifecycle(self):
        """Test that cloud models need no download or local server."""
        self.assertTrue(asyncio.run(self.provider.download_model("claude-3-opus-20240229")))
        self.assertTrue(asyncio.run(self.provider.is_model_available("claude-3-opus-20240229")))
        self.assertTrue(asyncio.run(self.provider.start_server("claude-3-opus-20240229")))
        self.assertTrue(asyncio.run(self.provider.stop_server()))

    def test_get_server_status(self):
        """Test API status reporting."""
        status = asyncio.run(self.provider.get_server_status())

        self.assertTrue(status["running"])
        self.assertEqual(status["type"], "api")
        self.assertTrue(status["api_key_configured"])
        self.assertEqual(status["endpoint"], "https://api.anthropic.com")


if __name__ == "__main__":
    unittest.main()
