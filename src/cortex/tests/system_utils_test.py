"""
Tests for system_utils.py module.
"""

import unittest
from dataclasses import replace
from unittest.mock import MagicMock, mock_open, patch

from cortex.providers import ModelCapability, ModelInfo
from cortex.system_utils import (
    ModelRecommender,
    PerformanceTier,
    SystemDetector,
    SystemInfo,
    SystemType,
)


class TestSystemDetector(unittest.TestCase):
    """Test SystemDetector class."""

    @patch("platform.system")
    @patch("platform.machine")
    def test_detect_macos_apple_silicon(self, mock_machine, mock_system):
        """Test detection of macOS Apple Silicon."""
        mock_system.return_value = "Darwin"
        mock_machine.return_value = "arm64"

        os_type = SystemDetector._detect_os_type()
        self.assertEqual(os_type, SystemType.MACOS_APPLE_SILICON)

    @patch("platform.system")
    @patch("platform.machine")
    def test_detect_macos_intel(self, mock_machine, mock_system):
        """Test detection of macOS Intel."""
        mock_system.return_value = "Darwin"
        mock_machine.return_value = "x86_64"

        os_type = SystemDetector._detect_os_type()
        self.assertEqual(os_type, SystemType.MACOS_INTEL)

    @patch("platform.system")
    def test_detect_linux(self, mock_system):
        """Test detection of Linux."""
        mock_system.return_value = "Linux"

        os_type = SystemDetector._detect_os_type()
        self.assertEqual(os_type, SystemType.LINUX)

    @patch("psutil.virtual_memory")
    def test_get_memory_info(self, mock_memory):
        """Test memory information retrieval."""
        mock_mem = MagicMock()
        mock_mem.total = 68719476736  # 64 GB
        mock_mem.available = 34359738368  # 32 GB
        mock_memory.return_value = mock_mem

        mem_info = SystemDetector._get_memory_info()

        self.assertEqual(mem_info["ram_gb"], 64.0)
        self.assertEqual(mem_info["available_gb"], 32.0)

    @patch("psutil.virtual_memory", side_effect=OSError("no memory info"))
    def test_memory_fallback(self, _mock_memory):
        """Test the modest machine that is assumed when the memory cannot be read."""
        with self.assertLogs("cortex.system_utils", "WARNING"):
            mem_info = SystemDetector._get_memory_info()

        self.assertEqual(mem_info["ram_gb"], 8.0)
        self.assertEqual(mem_info["available_gb"], 4.0)

    def _detect_mac(self, sysctl):
        """Describe an Apple Silicon Mac with 64 GB, whose sysctl gives a chip or an error."""
        gib = 1024**3
        # platform.platform() is replaced because it runs commands itself on Python 3.9
        with (
            patch.multiple(
                "platform",
                system=lambda: "Darwin",
                machine=lambda: "arm64",
                platform=lambda: "macOS-arm64",
                processor=lambda: "arm",
            ),
            patch.multiple(
                "psutil",
                virtual_memory=lambda: MagicMock(total=64 * gib, available=32 * gib, used=32 * gib),
                cpu_count=lambda logical=True: 10,
            ),
            patch("subprocess.run", side_effect=[sysctl]) as run,
        ):
            info = SystemDetector.detect_system()

        # The only command: system_profiler takes longer than the rest together
        run.assert_called_once()
        self.assertEqual(run.call_args[0][0], ["sysctl", "-n", "machdep.cpu.brand_string"])
        return info

    def test_detect_system(self):
        """Test the whole description of a Mac."""
        info = self._detect_mac(MagicMock(stdout="Apple M1 Max\n"))

        self.assertEqual(
            replace(info, platform_details={}),
            SystemInfo(
                os_type=SystemType.MACOS_APPLE_SILICON,
                cpu_model="Apple M1 Max",
                cpu_cores=10,
                ram_gb=64.0,
                ram_available_gb=32.0,
                gpu_info="Apple M1 Max",
                gpu_memory_gb=48.0,
                performance_tier=PerformanceTier.ULTRA,
                has_neural_engine=True,
                has_cuda=False,
                has_metal=True,
                platform_details={},
            ),
        )
        self.assertEqual(info.platform_details["platform"], "macOS-arm64")

    def test_apple_gpu_has_the_name_of_the_chip(self):
        """Test chips of any generation, and a chip that cannot be read."""
        for sysctl, name in (
            (MagicMock(stdout="Apple M4 Max\n"), "Apple M4 Max"),
            (MagicMock(stdout="Apple M2 Ultra\n"), "Apple M2 Ultra"),
            (MagicMock(stdout="\n"), "Apple Silicon GPU"),
            (FileNotFoundError("sysctl"), "Apple Silicon GPU"),
        ):
            with self.subTest(sysctl=sysctl):
                info = self._detect_mac(sysctl)
                self.assertEqual(info.gpu_info, name)
                self.assertEqual(info.gpu_memory_gb, 48.0)
                # Read before the name of the chip, and kept without it
                self.assertEqual(info.cpu_cores, 10)

    @patch("psutil.cpu_freq", side_effect=FileNotFoundError("no frequency"))
    @patch("psutil.cpu_count", return_value=10)
    def test_get_cpu_info(self, _mock_cpu_count, _mock_cpu_freq):
        """Test the model and the cores, on hosts that do not tell their frequency too."""
        with (
            patch("platform.system", return_value="Darwin"),
            patch("subprocess.run", return_value=MagicMock(stdout="Apple M1 Max\n")),
        ):
            cpu_info = SystemDetector._get_cpu_info()
        self.assertEqual(cpu_info, {"model": "Apple M1 Max", "cores": 10})

        cpuinfo = "processor\t: 0\nmodel name\t: AMD EPYC 7763\nprocessor\t: 1\n"
        with (
            patch("platform.system", return_value="Linux"),
            patch("builtins.open", mock_open(read_data=cpuinfo)) as mock_file,
        ):
            cpu_info = SystemDetector._get_cpu_info()
        self.assertEqual(cpu_info, {"model": "AMD EPYC 7763", "cores": 10})
        mock_file.assert_called_once_with("/proc/cpuinfo", "r")

    def test_nvidia_gpu(self):
        """Test the output of nvidia-smi, of which the first GPU counts, and a host without it."""
        output = "NVIDIA RTX 4090, 24576 MiB\nNVIDIA RTX 3060, 12288 MiB\n"
        with patch("subprocess.run", return_value=MagicMock(stdout=output)):
            gpu = SystemDetector._get_gpu_info(SystemType.LINUX)
        self.assertEqual(
            (gpu["name"], gpu["memory_gb"], gpu["has_cuda"]), ("NVIDIA RTX 4090", 24.0, True)
        )

        with patch("subprocess.run", side_effect=FileNotFoundError("nvidia-smi")):
            gpu = SystemDetector._get_gpu_info(SystemType.LINUX)
        self.assertEqual((gpu["name"], gpu["has_cuda"]), ("CPU only", False))

    def test_calculate_performance_tier(self):
        """Test every tier at its lower limit and just below it."""
        tiers = PerformanceTier
        for os_type, gpu_memory_gb, limits in (
            # The GPU of Apple Silicon shares the system memory, so only that counts
            (
                SystemType.MACOS_APPLE_SILICON,
                None,
                ((64, tiers.ULTRA), (32, tiers.HIGH), (16, tiers.MEDIUM), (8, tiers.LOW)),
            ),
            (
                SystemType.LINUX,
                16.0,
                ((64, tiers.ULTRA), (32, tiers.HIGH), (16, tiers.MEDIUM), (8, tiers.LOW)),
            ),
            (SystemType.LINUX, 15.9, ((32, tiers.HIGH), (16, tiers.MEDIUM), (8, tiers.LOW))),
            (SystemType.LINUX, 8.0, ((32, tiers.HIGH), (16, tiers.MEDIUM), (8, tiers.LOW))),
            (SystemType.LINUX, 7.9, ((16, tiers.MEDIUM), (8, tiers.LOW))),
            (SystemType.LINUX, None, ((16, tiers.MEDIUM), (8, tiers.LOW))),
        ):
            # What the limit above gives: more memory never changes the highest tier
            ram_and_tier = [(1024.0, limits[0][1])]
            for (ram_gb, tier), (_, below) in zip(limits, (*limits[1:], (0, tiers.MINIMAL))):
                ram_and_tier += [(float(ram_gb), tier), (ram_gb - 0.1, below)]
            for ram_gb, expected in ram_and_tier:
                with self.subTest(os_type=os_type, gpu_memory_gb=gpu_memory_gb, ram_gb=ram_gb):
                    tier = SystemDetector._calculate_performance_tier(
                        ram_gb, gpu_memory_gb, os_type
                    )
                    self.assertEqual(tier, expected)


class TestModelRecommender(unittest.TestCase):
    """Test ModelRecommender class."""

    def setUp(self):
        """Set up test fixtures."""
        # Create mock system info for M1 Max with 64GB RAM
        self.system_info = SystemInfo(
            os_type=SystemType.MACOS_APPLE_SILICON,
            cpu_model="Apple M1 Max",
            cpu_cores=10,
            ram_gb=64.0,
            ram_available_gb=30.0,
            gpu_info="Apple M1 Max",
            gpu_memory_gb=48.0,
            performance_tier=PerformanceTier.ULTRA,
            has_neural_engine=True,
            has_cuda=False,
            has_metal=True,
            platform_details={},
        )

        # Create test models
        self.models = [
            ModelInfo(
                id="mlx-community/large-model",
                name="Large Model",
                provider="mlx",
                size_gb=30.0,
                ram_gb=35.0,  # Too large for available RAM
                context_window=32000,
                capabilities=[ModelCapability.CHAT, ModelCapability.CODE],
                online=False,
                open_source=True,
                recommended_ram=40,
                score=80.0,
                downloads=15000,
                likes=200,
            ),
            ModelInfo(
                id="mlx-community/medium-model",
                name="Medium Model",
                provider="mlx",
                size_gb=7.0,
                ram_gb=8.0,
                context_window=16000,
                capabilities=[ModelCapability.CHAT],
                online=False,
                open_source=True,
                recommended_ram=10,
                score=60.0,
                downloads=5000,
                likes=50,
            ),
            ModelInfo(
                id="gpt-4",
                name="GPT-4",
                provider="openai",
                size_gb=0,
                ram_gb=0,
                context_window=8192,
                capabilities=[ModelCapability.CHAT, ModelCapability.CODE],
                online=True,
                open_source=False,
                recommended_ram=0,
                score=85.0,
            ),
            ModelInfo(
                id="ollama/tiny-model",
                name="Tiny Model",
                provider="ollama",
                size_gb=1.5,
                ram_gb=2.0,
                context_window=4096,
                capabilities=[ModelCapability.CHAT],
                online=False,
                open_source=True,
                recommended_ram=3,
                score=40.0,
                downloads=1000,
                likes=10,
            ),
        ]

    def test_recommend_models_basic(self):
        """Test that the models which fit are returned, best first."""
        # Worst first, so that the order of the result is not that of the list
        recommendations = ModelRecommender.recommend_models(
            self.system_info, self.models[::-1], max_recommendations=5
        )

        self.assertEqual(
            [m.id for m in recommendations],
            ["mlx-community/medium-model", "gpt-4", "ollama/tiny-model"],
        )

    def test_ram_margin(self):
        """Test that a model needs a fifth more memory than its own size."""
        for ram_gb, expected in ((25.0, ["model"]), (26.0, [])):
            with self.subTest(ram_gb=ram_gb):
                model = replace(self.models[1], id="model", ram_gb=ram_gb, metadata={})
                recommendations = ModelRecommender.recommend_models(self.system_info, [model])
                self.assertEqual([m.id for m in recommendations], expected)

    def test_unknown_size_is_never_recommended(self):
        """Test that a model without a published size is left out, however good its score."""
        unknown = replace(
            self.models[1],
            id="mlx-community/unknown",
            size_gb=0,
            ram_gb=0,
            score=100.0,
            metadata={"size_unknown": True},
        )

        recommendations = ModelRecommender.recommend_models(self.system_info, [unknown])

        self.assertEqual(recommendations, [])

    def test_embedding_models_are_recommended_only_on_request(self):
        """Test that a model which cannot chat is left out unless that kind is asked for."""
        embedding = replace(
            self.models[1], id="embed", capabilities=[ModelCapability.EMBEDDING], score=100.0
        )
        models = [embedding, *self.models]

        ids = [m.id for m in ModelRecommender.recommend_models(self.system_info, models)]
        self.assertNotIn("embed", ids)
        self.assertIn("mlx-community/medium-model", ids)

        (model,) = ModelRecommender.recommend_models(
            self.system_info, models, capability_filter="embedding"
        )
        self.assertEqual(model.id, "embed")

    def test_prefer_local(self):
        """Test that the preference decides between a local and an online model."""
        local = replace(self.models[1], metadata={})
        online = replace(self.models[2], metadata={})

        # 100 and 95 points, and then 15 for the local or 10 for the online one
        for prefer_local, expected in (
            (True, [(local.id, 115.0), (online.id, 95.0)]),
            (False, [(online.id, 105.0), (local.id, 100.0)]),
        ):
            with self.subTest(prefer_local=prefer_local):
                recommendations = ModelRecommender.recommend_models(
                    self.system_info, [online, local], prefer_local=prefer_local
                )
                scores = [(m.id, m.metadata["fitness_score"]) for m in recommendations]
                self.assertEqual(scores, expected)

    def test_recommend_models_capability_filter(self):
        """Test recommendation with capability filter."""
        recommendations = ModelRecommender.recommend_models(
            self.system_info, self.models, max_recommendations=5, capability_filter="code"
        )

        # The large model has the capability too, but does not fit
        self.assertEqual([m.id for m in recommendations], ["gpt-4"])

    def test_fitness_score_calculation(self):
        """Test the sum of the base score and the bonuses."""
        score = ModelRecommender._calculate_fitness_score(
            self.models[1], self.system_info, prefer_local=True
        )

        # 60 base, 10 for little memory, 30 for MLX, 15 for a local model
        self.assertEqual(score, 115.0)

    def test_fitness_score_mlx_bonus(self):
        """Test that the same model scores 20 points more on MLX than on Ollama."""
        mlx_model = self.models[1]
        ollama_model = replace(mlx_model, provider="ollama")

        mlx_score, ollama_score = (
            ModelRecommender._calculate_fitness_score(model, self.system_info)
            for model in (mlx_model, ollama_model)
        )

        self.assertEqual(mlx_score - ollama_score, 20)

    def test_ensure_diversity(self):
        """Test that recommendations have diversity."""
        # Create models from same provider
        same_provider_models = [
            ModelInfo(
                id=f"mlx-community/model-{i}",
                name=f"Model {i}",
                provider="mlx",
                size_gb=float(i * 2),
                ram_gb=float(i * 2 + 1),
                context_window=8192,
                capabilities=[ModelCapability.CHAT],
                online=False,
                open_source=True,
                recommended_ram=i + 2,
                score=float(90 - i * 10),
            )
            for i in range(5)
        ]

        recommendations = ModelRecommender._ensure_diversity(same_provider_models, max_count=3)

        # The best one, and the best of each other size
        self.assertEqual([m.size_gb for m in recommendations], [0.0, 2.0, 6.0])

    def test_diversity_prefers_a_new_provider_to_a_new_size(self):
        """Test that providers come first, then sizes, then the rest by fitness."""
        models = self._models(
            ("a", "mlx", 10, 4), ("b", "mlx", 10, 3), ("c", "mlx", 3, 2), ("d", "ollama", 1, 1)
        )

        for max_count, expected in ((2, ["a", "d"]), (3, ["a", "c", "d"]), (4, list("abcd"))):
            with self.subTest(max_count=max_count):
                recommendations = ModelRecommender._ensure_diversity(models, max_count)
                self.assertEqual([m.id for m in recommendations], expected)

    def _models(self, *specs):
        """Build models from (id, provider, size, score)."""
        return [
            replace(
                self.models[1],
                id=model_id,
                provider=provider,
                size_gb=size_gb,
                ram_gb=size_gb * 1.2,
                online=provider not in ("mlx", "ollama"),
                score=float(score),
                metadata={},
            )
            for model_id, provider, size_gb, score in specs
        ]

    def test_all_slots_are_filled(self):
        """Test that models which add no diversity fill what is left, best first."""
        models = self._models(*((f"m{i}", "mlx", 7, 50 - i) for i in range(20)))

        recommendations = ModelRecommender.recommend_models(self.system_info, models, 10)

        self.assertEqual([m.id for m in recommendations], [f"m{i}" for i in range(10)])

    def test_diverse_recommendations_are_in_order_of_fitness(self):
        """Test that the best of each provider is included, at the place of its score."""
        models = self._models(
            *((f"m{i}", "mlx", 7, 60 - i) for i in range(10)),
            ("o0", "ollama", 7, 20),
            ("o1", "ollama", 7, 19),
            ("c0", "claude", 0, 10),
        )

        recommendations = ModelRecommender.recommend_models(self.system_info, models, 6)

        self.assertEqual([m.id for m in recommendations], ["m0", "m1", "m2", "m3", "o0", "c0"])
        scores = [m.metadata["fitness_score"] for m in recommendations]
        self.assertEqual(scores, sorted(scores, reverse=True))

    def test_recommendations_do_not_depend_on_the_order_of_the_list(self):
        """Test that a good online model is kept wherever it is in the list."""
        models = self._models(
            *((f"m{i}", "mlx", 7, 10 + i) for i in range(6)), ("best", "claude", 0, 99)
        )

        for ordered in (models, models[::-1]):
            recommendations = ModelRecommender.recommend_models(self.system_info, ordered, 5)
            self.assertEqual([m.id for m in recommendations], ["best", "m5", "m4", "m3", "m2"])

    def test_online_models_take_at_most_half_of_the_slots(self):
        """Test that the best online models are the ones kept, and at least one."""
        models = self._models(*((f"c{i}", "claude", 0, 10 + i) for i in range(8)))

        for limit, prefer_local, expected in (
            (10, True, ["c7", "c6", "c5", "c4", "c3"]),
            (1, True, ["c7"]),
            (6, False, ["c7", "c6", "c5", "c4", "c3", "c2"]),
        ):
            with self.subTest(limit=limit, prefer_local=prefer_local):
                recommendations = ModelRecommender.recommend_models(
                    self.system_info, models, limit, prefer_local=prefer_local
                )
                self.assertEqual([m.id for m in recommendations], expected)

    def test_categorize_size(self):
        """Test model size categorization."""
        self.assertEqual(ModelRecommender._categorize_size(0.5), "tiny")
        self.assertEqual(ModelRecommender._categorize_size(3.0), "small")
        self.assertEqual(ModelRecommender._categorize_size(10.0), "medium")
        self.assertEqual(ModelRecommender._categorize_size(25.0), "large")
        self.assertEqual(ModelRecommender._categorize_size(50.0), "xlarge")

    def test_empty_models_list(self):
        """Test recommendation with empty models list."""
        recommendations = ModelRecommender.recommend_models(
            self.system_info, [], max_recommendations=5
        )

        self.assertEqual(recommendations, [])

    def test_all_models_too_large(self):
        """Test when all models are too large for system."""
        large_models = [
            ModelInfo(
                id="huge-model",
                name="Huge Model",
                provider="mlx",
                size_gb=100.0,
                ram_gb=120.0,  # Way too large
                context_window=32000,
                capabilities=[ModelCapability.CHAT],
                online=False,
                open_source=True,
                recommended_ram=130,
                score=95.0,
            )
        ]

        recommendations = ModelRecommender.recommend_models(
            self.system_info, large_models, max_recommendations=5
        )

        # Should be empty as no models fit
        self.assertEqual(recommendations, [])


if __name__ == "__main__":
    unittest.main()
