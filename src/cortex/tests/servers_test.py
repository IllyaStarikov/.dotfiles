"""
Tests for servers.py module. The processes are stand-ins started by the tests.
"""

import http.server
import os
import shutil
import socketserver
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

import psutil
from cortex.providers.mlx import mlx_lm_command

from cortex import servers


class TestProcesses(unittest.TestCase):
    """Test finding and stopping the process named by a PID file."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.pid_file = self.tmp / "server.pid"

    def spawn(self, *args):
        """Start a process that idles with the given extra arguments."""
        process = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)", *args])
        self.addCleanup(process.wait)
        self.addCleanup(process.kill)
        self.pid_file.write_text(str(process.pid))
        return process

    def test_server_command_lines_are_recognized(self):
        """Every way of starting a server counts, other commands of the tool do not."""
        for provider, args, expected in (
            ("mlx", ["-m", "mlx_lm.server", "--port", "1"], True),
            ("mlx", ["-m", "mlx_lm", "server"], True),
            ("mlx", mlx_lm_command("server"), True),
            ("mlx", mlx_lm_command("chat"), False),
            ("ollama", ["ollama", "serve"], True),
            ("ollama", ["ollama", "run"], False),
            ("mlx", ["ollama", "serve"], False),
        ):
            with self.subTest(provider=provider, args=args):
                process = self.spawn(*args)
                found = servers.find_process(self.pid_file, provider)
                self.assertEqual(found.pid if found else None, process.pid if expected else None)

    def test_useless_pid_files(self):
        """A missing, empty, malformed or dead PID finds nothing."""
        self.assertIsNone(servers.find_process(self.pid_file, "mlx"))
        for text in ("", "abc", "-1", "999999999", "99999999999999999999999"):
            with self.subTest(text=text):
                self.pid_file.write_text(text)
                self.assertIsNone(servers.find_process(self.pid_file, "mlx"))

    def test_process_of_another_user_is_not_ours(self):
        """No access to the command line means it is not a server cortex started."""
        self.spawn("mlx_lm.server")
        with patch.object(psutil.Process, "cmdline", side_effect=psutil.AccessDenied(1)):
            self.assertIsNone(servers.find_process(self.pid_file, "mlx"))

    def test_stop_terminates_the_server(self):
        """The process has ended when stop returns, and the PID file is gone."""
        process = self.spawn("mlx_lm.server")

        self.assertTrue(servers.stop_from_pid_file(self.pid_file, "mlx"))

        self.assertIsNotNone(process.poll())
        self.assertFalse(self.pid_file.exists())

    def test_stop_leaves_an_unrelated_process_alone(self):
        """A reused PID is not signalled; the stale file goes."""
        process = self.spawn("editor")

        self.assertFalse(servers.stop_from_pid_file(self.pid_file, "mlx"))

        self.assertIsNone(process.poll())
        self.assertFalse(self.pid_file.exists())

    def test_failed_stop_keeps_the_pid_file(self):
        """A server that does not stop can still be found later."""
        self.spawn("mlx_lm.server")
        with patch.object(psutil.Process, "wait", side_effect=psutil.TimeoutExpired(1)):
            with self.assertRaises(psutil.TimeoutExpired):
                servers.stop_from_pid_file(self.pid_file, "mlx")

        self.assertTrue(self.pid_file.exists())


class LocalServer(http.server.HTTPServer):
    """HTTPServer without the lookup of its own name, which takes seconds on some machines."""

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


class TestProbe(unittest.TestCase):
    """Test the live probe against a local HTTP server."""

    def setUp(self):
        # The type and the body of the answer to each path; any other path is not found
        self.answers = {"/api/tags": ("application/json; charset=utf-8", '{"models": []}')}
        answers = self.answers

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):  # noqa: N802
                content_type, body = answers.get(self.path, ("text/plain", "Not Found"))
                self.send_response(200 if self.path in answers else 404)
                self.send_header("Content-Type", content_type)
                self.end_headers()
                self.wfile.write(body.encode())

            def log_message(self, *args):
                pass

        self.server = LocalServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_port
        thread = threading.Thread(target=self.server.serve_forever, args=(0.01,))
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def test_each_provider_has_its_own_endpoint(self):
        """Something else on the port is not the server asked for."""
        self.assertTrue(servers.is_responding("ollama", self.port))
        self.assertFalse(servers.is_responding("mlx", self.port))

    def test_other_web_servers_do_not_count(self):
        """Some answer every path with status 200, mostly with a page of their own."""
        endpoints = (("mlx", "/v1/models", "data"), ("ollama", "/api/tags", "models"))
        for provider, path, key in endpoints:
            for content_type, body, expected in (
                ("application/json", f'{{"{key}": [{{"id": "m"}}]}}', True),
                ("application/json", f'{{"{key}": []}}', True),
                ("application/json", '{"status": "ok"}', False),
                ("application/json", "[]", False),
                ("application/json", "1", False),
                ("application/json", "{", False),
                ("text/html", "<!DOCTYPE html>", False),
                ("text/html", "", False),
            ):
                with self.subTest(provider=provider, content_type=content_type, body=body):
                    self.answers[path] = (content_type, body)
                    self.assertEqual(servers.is_responding(provider, self.port), expected)

    def test_mlx_server_without_a_huggingface_cache(self):
        """mlx_lm lists the models of that cache, and sends no body when there is none."""
        self.answers["/v1/models"] = ("application/json", "")
        self.assertTrue(servers.is_responding("mlx", self.port))

    def test_proxy_is_not_asked(self):
        """A proxy from the environment cannot reach the ports of this machine."""
        proxy = "http://127.0.0.1:9"
        env = {"http_proxy": proxy, "all_proxy": proxy, "no_proxy": "", "NO_PROXY": ""}
        with patch.dict(os.environ, env):
            self.assertTrue(servers.is_responding("ollama", self.port))

    def test_closed_port(self):
        """Nobody listening is not an error."""
        self.assertTrue(servers.port_open(self.port))
        self.server.shutdown()
        self.server.server_close()
        self.assertFalse(servers.port_open(self.port))
        self.assertFalse(servers.is_responding("ollama", self.port))


if __name__ == "__main__":
    unittest.main()
