"""
Tests for the provider registry and the score that ranks models.
"""

import asyncio
import unittest

from cortex.providers import ModelCapability, ProviderRegistry

from tests.fakes import FakeProvider, make_model


class BrokenProvider(FakeProvider):
    """A provider whose model list cannot be fetched."""

    async def fetch_models(self):
        raise RuntimeError("no network")


class TestProviderRegistry(unittest.TestCase):
    """Test fetching from several providers at once."""

    def _fetch(self, *providers):
        """Fetch from these providers through a registry of their own."""
        registry = ProviderRegistry()
        for provider in providers:
            registry.register(provider)
        return asyncio.run(registry.fetch_all_models())

    def test_failing_provider_does_not_hide_the_others(self):
        """Test that the failure is logged and gives an empty list."""
        good = FakeProvider("mlx", [make_model("m", "mlx")])

        with self.assertLogs("cortex.providers", "ERROR") as logs:
            models = self._fetch(BrokenProvider("ollama", []), good)

        self.assertEqual(models, {"ollama": [], "mlx": good._models})
        self.assertIn("no network", logs.output[0])

    def test_cloud_models_are_not_ranked_by_their_size(self):
        """Test that a cloud model, whose size is 0, is not taken for a tiny one."""
        capabilities = [ModelCapability.CHAT, ModelCapability.CODE]
        cloud = make_model("cloud", "claude", capabilities, ram_gb=0, online=True)
        small = make_model("small", "ollama", capabilities, ram_gb=4.8)
        huge = make_model("huge", "ollama", capabilities, ram_gb=120)
        for model in (cloud, small, huge):
            model.context_window = 200000

        self._fetch(FakeProvider("claude", [cloud]), FakeProvider("ollama", [small, huge]))

        self.assertGreater(cloud.score, small.score)
        self.assertGreater(huge.score, cloud.score)


if __name__ == "__main__":
    unittest.main()
