"""
Health check and monitoring system for Cortex.
"""

import asyncio
import logging
import os
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

import aiohttp
import psutil

from .config import API_KEY_VARS
from .providers.mlx import LEGACY_MODELS_DIR, hub_cache_dir, local_model_dirs, mlx_models_dir
from .servers import PROBES

logger = logging.getLogger(__name__)

PROBE_TIMEOUT = aiohttp.ClientTimeout(total=2)

# Overall levels, mildest first
LEVELS = ("healthy", "degraded", "warning", "critical")

# What a check status means for the whole system. A server that is offline is no issue: it
# runs only while it is wanted.
STATUS_LEVELS = {
    "healthy": "healthy",
    "offline": "healthy",
    "error": "degraded",
    "degraded": "degraded",
    "timeout": "degraded",
    "warning": "warning",
    "critical": "critical",
}


class HealthMonitor:
    """System health monitoring and checking."""

    def __init__(self):
        """Initialize health monitor."""
        self.checks = {
            "system": self.check_system_resources,
            "mlx_server": self.check_mlx_server,
            "ollama_server": self.check_ollama_server,
            "api_keys": self.check_api_keys,
            "network": self.check_network,
            "disk_space": self.check_disk_space,
            "model_cache": self.check_model_cache,
        }
        self.last_check = {}
        self.status = {}
        self.configure({})

    def configure(self, config: Dict[str, Any]) -> None:
        """Point the checks at the configured model directory and server ports."""
        providers = config.get("providers", {})
        self.mlx_config = providers.get("mlx")
        self.ports = {
            "mlx": providers.get("mlx", {}).get("port", 8080),
            "ollama": providers.get("ollama", {}).get("port", 11434),
        }

    async def run_health_checks(self, checks: Optional[List[str]] = None) -> Dict[str, Any]:
        """Run specified health checks or all if none specified."""
        results = {}
        checks_to_run = checks or list(self.checks.keys())

        for check_name in checks_to_run:
            if check_name in self.checks:
                try:
                    result = await self.checks[check_name]()
                except Exception as e:
                    logger.error(f"Health check '{check_name}' failed: {e}")
                    result = {
                        "status": "error",
                        "message": str(e) or repr(e),
                        "timestamp": time.time(),
                    }
                results[check_name] = result
                self.status[check_name] = result
                self.last_check[check_name] = time.time()

        return results

    async def check_system_resources(self) -> Dict[str, Any]:
        """Check system resource availability."""
        try:
            cpu_percent = psutil.cpu_percent(interval=1)
            memory = psutil.virtual_memory()
            disk = psutil.disk_usage(Path.home())

            severities = ["healthy"]
            issues = []

            if cpu_percent > 90:
                severities.append("warning")
                issues.append(f"High CPU usage: {cpu_percent}%")

            if memory.percent > 90:
                severities.append("critical" if memory.percent > 95 else "warning")
                issues.append(f"High memory usage: {memory.percent}%")

            if disk.percent > 90:
                severities.append("critical" if disk.percent > 95 else "warning")
                issues.append(f"Low disk space: {100 - disk.percent:.1f}% free")

            return {
                "status": max(severities, key=LEVELS.index),
                "cpu_percent": cpu_percent,
                "memory_percent": memory.percent,
                "memory_available_gb": memory.available / (1024**3),
                "disk_free_gb": disk.free / (1024**3),
                "disk_percent": disk.percent,
                "issues": issues,
                "timestamp": time.time(),
            }
        except Exception as e:
            return {"status": "error", "message": str(e)}

    async def _probe(self, provider: str) -> Dict[str, Any]:
        """Ask the server of a provider for its models."""
        port = self.ports[provider]
        path, key = PROBES[provider]
        url = f"http://localhost:{port}{path}"
        result = {"status": "error", "running": False, "port": port}
        try:
            async with aiohttp.ClientSession() as session:
                async with session.get(url, timeout=PROBE_TIMEOUT) as response:
                    if response.status == 200:
                        answer = await response.json()
                        # None is an answer without a body: mlx_lm sends that when there is no
                        # HuggingFace cache whose models it could list
                        models = [] if answer is None else answer[key] or []
                        result.update(status="healthy", running=True, models=len(models))
                    else:
                        result["message"] = f"HTTP {response.status}"
        # The order matters: some of aiohttp's timeouts are an OSError as well, and some of
        # its errors are not
        except asyncio.TimeoutError:
            result.update(status="timeout", message="Server not responding")
        except OSError:
            result["status"] = "offline"
        except (aiohttp.ClientError, ValueError, LookupError, TypeError) as e:
            result["message"] = f"Unexpected answer ({type(e).__name__})"
        result["timestamp"] = time.time()
        return result

    async def check_mlx_server(self) -> Dict[str, Any]:
        """Check if MLX server is running and responsive."""
        return await self._probe("mlx")

    async def check_ollama_server(self) -> Dict[str, Any]:
        """Check if Ollama server is running."""
        return await self._probe("ollama")

    async def check_api_keys(self) -> Dict[str, Any]:
        """Check if API keys are configured."""
        api_keys = {
            provider: any(os.environ.get(variable) for variable in variables)
            for provider, variables in API_KEY_VARS.items()
        }

        configured = sum(api_keys.values())
        total = len(api_keys)

        return {
            "status": "healthy" if configured > 0 else "warning",
            "configured": configured,
            "total": total,
            "details": api_keys,
            "timestamp": time.time(),
        }

    async def check_network(self) -> Dict[str, Any]:
        """Check network connectivity."""
        try:
            async with aiohttp.ClientSession() as session:
                # Check multiple endpoints for robustness
                endpoints = [
                    "https://api.openai.com",
                    "https://api.anthropic.com",
                    "https://generativelanguage.googleapis.com",
                ]

                results = []
                for endpoint in endpoints:
                    try:
                        async with session.head(endpoint, timeout=3) as response:
                            results.append(response.status < 500)
                    except (ConnectionError, OSError, asyncio.TimeoutError):
                        results.append(False)

                success_rate = sum(results) / len(results)

                return {
                    "status": "healthy" if success_rate > 0.5 else "degraded",
                    "connectivity": success_rate * 100,
                    "timestamp": time.time(),
                }
        except Exception as e:
            return {
                "status": "error",
                "connectivity": 0,
                "message": str(e),
                "timestamp": time.time(),
            }

    async def check_disk_space(self) -> Dict[str, Any]:
        """Check available disk space for model storage."""
        try:
            paths = [
                mlx_models_dir(self.mlx_config),
                Path(LEGACY_MODELS_DIR).expanduser(),
                Path.home() / ".ollama" / "models",
                hub_cache_dir(),
            ]

            # By inode, because two paths can lead to one file: the snapshots of the
            # HuggingFace cache are links, and the configured directory can be any of the others
            sizes = {}
            for path in paths:
                if path.exists():
                    files = (f.stat() for f in path.rglob("*") if f.is_file())
                    sizes.update({(f.st_dev, f.st_ino): f.st_size for f in files})
            total_size = sum(sizes.values())

            disk = psutil.disk_usage(Path.home())
            free_gb = disk.free / (1024**3)
            used_gb = total_size / (1024**3)

            return {
                "status": "healthy" if free_gb > 10 else "warning",
                "model_cache_gb": used_gb,
                "free_space_gb": free_gb,
                "total_space_gb": disk.total / (1024**3),
                "timestamp": time.time(),
            }
        except Exception as e:
            return {"status": "error", "message": str(e)}

    async def check_model_cache(self) -> Dict[str, Any]:
        """Check model cache status."""
        try:
            mlx_models = len(local_model_dirs(self.mlx_config))

            server = await self.check_ollama_server()
            if server.get("running"):
                ollama_models = server["models"]
            else:
                ollama_models = self._count_ollama_manifests()

            return {
                "status": "healthy",
                "mlx_models": mlx_models,
                "ollama_models": ollama_models,
                "total_models": mlx_models + ollama_models,
                "timestamp": time.time(),
            }
        except Exception as e:
            return {"status": "error", "message": str(e)}

    def _count_ollama_manifests(self) -> int:
        """Count the models on disk: one file per registry/namespace/model/tag.

        Some installations also have a manifests-v2; a tag that is in both counts once.
        """
        root = Path.home() / ".ollama" / "models"
        tags = set()
        for manifests in (root / "manifests", root / "manifests-v2"):
            tags |= {p.relative_to(manifests) for p in manifests.glob("*/*/*/*") if p.is_file()}
        return len(tags)

    def get_summary(self) -> Dict[str, Any]:
        """Get a summary of all health checks."""
        overall_status = "healthy"
        issues = []

        for check_name, result in self.status.items():
            status = result.get("status", "unknown")
            level = STATUS_LEVELS.get(status, "degraded")
            if level != "healthy":
                overall_status = max(overall_status, level, key=LEVELS.index)
                reason = result.get("message") or "; ".join(result.get("issues", [])) or status
                issues.append(f"{check_name}: {reason}")

        return {
            "overall_status": overall_status,
            "checks_run": len(self.status),
            "issues": issues,
            "last_update": max(self.last_check.values()) if self.last_check else None,
        }


# Global health monitor instance
health_monitor = HealthMonitor()
