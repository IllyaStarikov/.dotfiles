"""
Tests for google.py provider module.

Removed with the API rewrite: chat() tests — the provider has no chat method.
"""

import asyncio
import unittest
from unittest.mock import MagicMock, patch

from cortex.providers import ModelCapability, ProviderRegistry, ProviderType
from cortex.providers.google import GoogleProvider

from tests.fakes import make_cm, make_response, make_session_class

FAKE_KEY = "test-fake-gemini-key-1234567890"

_NO_GOOGLE_KEYS = {"GEMINI_API_KEY": "", "GOOGLE_API_KEY": "", "GOOGLE_AI_API_KEY": ""}


class TestGoogleProvider(unittest.TestCase):
    """Test Google Provider."""

    def setUp(self):
        """Set up test fixtures with a fake API key."""
        env_patcher = patch.dict("os.environ", {**_NO_GOOGLE_KEYS, "GEMINI_API_KEY": FAKE_KEY})
        env_patcher.start()
        self.addCleanup(env_patcher.stop)
        self.provider = GoogleProvider()

    def test_initialization(self):
        """Test Google provider initialization."""
        # Canonical name matches the config key and ModelInfo.provider stamps
        # ("gemini") — the class-derived "google" broke registry lookups.
        self.assertEqual(self.provider.name, "gemini")
        self.assertEqual(self.provider.provider_type, ProviderType.ONLINE)
        self.assertTrue(self.provider.requires_api_key)
        self.assertEqual(self.provider.api_key, FAKE_KEY)

    def test_registry_resolves_canonical_name_and_alias(self):
        """get_provider must resolve both 'gemini' and the legacy 'google'."""
        registry = ProviderRegistry()
        registry.register(self.provider)
        self.assertIs(registry.get_provider("gemini"), self.provider)
        self.assertIs(registry.get_provider("google"), self.provider)

    def _fetch(self, *responses):
        """Fetch models from an API that gives these answers; return (models, session)."""
        session = MagicMock()
        session.get = MagicMock(
            side_effect=[r if isinstance(r, Exception) else make_cm(r) for r in responses]
        )
        with patch("aiohttp.ClientSession", make_session_class(session)):
            return asyncio.run(self.provider.fetch_models()), session

    @staticmethod
    def _entry(model_id, method="generateContent", **fields):
        """Build an entry of the API's model list."""
        return {"name": f"models/{model_id}", "supportedGenerationMethods": [method], **fields}

    def test_fetch_models_without_key(self):
        """Test that no request is made and no model that was shut down is offered."""
        with patch.dict("os.environ", _NO_GOOGLE_KEYS):
            self.provider = GoogleProvider()
        models, session = self._fetch()

        session.get.assert_not_called()
        self.assertGreater(len(models), 0)
        for model in models:
            self.assertNotRegex(model.id, r"gemini-(1\.|2\.0|pro)")
            self.assertEqual(model.provider, "gemini")
            self.assertTrue(model.online)
            self.assertFalse(model.open_source)
            self.assertFalse(model.metadata["from_api"])
            self.assertFalse(model.metadata["available"])
            self.assertIn(ModelCapability.CODE, model.capabilities)
            self.assertIn(ModelCapability.VISION, model.capabilities)

    def test_fetch_models_returns_only_what_the_api_lists(self):
        """Test that an API answer is taken as it is."""
        entry = self._entry("gemini-new", inputTokenLimit=2097152, outputTokenLimit=8192)

        (model,), _ = self._fetch(make_response(200, {"models": [entry]}))

        self.assertEqual(model.id, "gemini-new")
        self.assertEqual(model.context_window, 2097152)
        self.assertEqual(model.metadata["output_tokens"], 8192)
        self.assertTrue(model.metadata["from_api"])

    def test_description_without_a_version(self):
        """Test the description of an entry that has none, with and without a version."""
        for fields, expected in (({}, "Gemini model"), ({"version": "2.0"}, "Gemini model v2.0")):
            entry = self._entry("gemini-new", **fields)
            (model,), _ = self._fetch(make_response(200, {"models": [entry]}))
            self.assertEqual(model.description, expected)

    def test_fetch_models_reads_every_page(self):
        """Test paging, and that models which cannot generate text are left out."""
        models, session = self._fetch(
            make_response(200, {"models": [self._entry("gemini-a")], "nextPageToken": "t"}),
            make_response(
                200,
                {
                    "models": [
                        self._entry("gemini-b"),
                        self._entry("gemini-embedding-x", "embedContent"),
                        self._entry("gemma-x"),
                    ]
                },
            ),
        )

        self.assertEqual([m.id for m in models], ["gemini-a", "gemini-b"])
        first, second = (call[1]["params"] for call in session.get.call_args_list)
        self.assertEqual(first, {"pageSize": 1000})
        self.assertEqual(second, {"pageSize": 1000, "pageToken": "t"})

    def test_api_key_stays_out_of_the_url(self):
        """Test that the key travels in a header."""
        _, session = self._fetch(make_response(200, {"models": []}))

        args, kwargs = session.get.call_args
        self.assertEqual(args, ("https://generativelanguage.googleapis.com/v1beta/models",))
        self.assertEqual(kwargs["headers"], {"x-goog-api-key": FAKE_KEY})
        self.assertNotIn(FAKE_KEY, f"{args} {kwargs['params']}")

    def test_fetch_models_failure_gives_the_fallback(self):
        """Test that a failed request is reported without the key."""
        for response, reason in (
            (make_response(403), "403"),
            (ValueError(f"url=http://x/models?key={FAKE_KEY}"), "ValueError"),
        ):
            with self.assertLogs("cortex.providers.google", "WARNING") as logs:
                models, _ = self._fetch(response)

            self.assertIn(reason, logs.output[0])
            self.assertNotIn(FAKE_KEY, "".join(logs.output))
            self.assertGreater(len(models), 0)
            self.assertFalse(any(m.metadata["from_api"] for m in models))

    def test_format_model_name(self):
        """Test model id formatting into display names."""
        self.assertEqual(self.provider._format_model_name("gemini-1.5-pro"), "Gemini 1.5 Pro")
        self.assertEqual(
            self.provider._format_model_name("gemini-2.0-flash-exp"),
            "Gemini 2.0 Flash Experimental",
        )

    def test_extract_capabilities_embedding(self):
        """Test that embedding models report only the embedding capability."""
        caps = self.provider._extract_capabilities_from_api(
            {"supportedGenerationMethods": ["embedContent"]}
        )

        self.assertEqual(caps, [ModelCapability.EMBEDDING])

    def test_extract_capabilities_generation(self):
        """Test that generative models report chat and code capabilities."""
        caps = self.provider._extract_capabilities_from_api(
            {"supportedGenerationMethods": ["generateContent"]}
        )

        self.assertIn(ModelCapability.CHAT, caps)
        self.assertIn(ModelCapability.CODE, caps)

    def test_check_api_key(self):
        """Test API key validation."""
        self.assertTrue(self.provider._check_api_key())

        with patch.dict("os.environ", _NO_GOOGLE_KEYS):
            self.assertFalse(GoogleProvider()._check_api_key())

    def test_cloud_model_lifecycle(self):
        """Test that cloud models need no download or local server."""
        self.assertTrue(asyncio.run(self.provider.download_model("gemini-1.5-pro")))
        self.assertTrue(asyncio.run(self.provider.is_model_available("gemini-1.5-pro")))
        self.assertTrue(asyncio.run(self.provider.start_server("gemini-1.5-pro")))
        self.assertTrue(asyncio.run(self.provider.stop_server()))

    def test_get_server_status(self):
        """Test API status reporting."""
        status = asyncio.run(self.provider.get_server_status())

        self.assertTrue(status["running"])
        self.assertEqual(status["type"], "api")
        self.assertTrue(status["api_key_configured"])


if __name__ == "__main__":
    unittest.main()
