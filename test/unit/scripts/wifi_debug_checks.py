"""Checks for src/scripts/wifi-debug, run by wifi_debug_test.zsh.

Everything here is synthetic or on 127.0.0.1: no Wi-Fi, root or internet needed.
"""

import contextlib
import http.server
import importlib.machinery
import importlib.util
import io
import json
import pathlib
import shlex
import signal
import socket
import socketserver
import struct
import sys
import tempfile
import threading
import unittest
from unittest import mock

SCRIPT = pathlib.Path(__file__).resolve().parents[3] / "src/scripts/wifi-debug"
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("wifi_debug", str(SCRIPT))
spec = importlib.util.spec_from_loader("wifi_debug", loader)
assert spec is not None
wd = importlib.util.module_from_spec(spec)
loader.exec_module(wd)


def setUpModule():
    """Refuse to look up the name of an address, which takes seconds on some machines."""
    refusal = AssertionError("a check looked up the name of an address")
    lookup = mock.patch.object(socket, "gethostbyaddr", side_effect=refusal)
    lookup.start()
    unittest.addModuleCleanup(lookup.stop)


CLEAN = {"sent": 100, "loss": 0.0, "p50": 4.0, "p95": 9.0, "errors": []}
DEAD = {"sent": 100, "loss": 100.0, "p50": None, "p95": None, "errors": []}
PUBLIC_TRACE = [{"ip": "192.168.50.1", "ms": 2.0}, {"ip": "96.120.1.1", "ms": 9.0}]
STUCK_TRACE = [{"ip": "192.168.50.1", "ms": 2.0}, {"ip": "*", "ms": None}]


def state(**changes):
    base = {
        "active": True,
        "mac": "aa:aa:aa:aa:aa:aa",
        "ip": "192.168.50.191",
        "prefix": 24,
        "ipv6": [],
        "router": "192.168.50.1",
        "dhcp_server": "192.168.50.1",
        "router_mac": "bb:bb:bb:bb:bb:bb",
        "internet_via": "en0",
    }
    return {**base, **changes}


def measured(
    internet=True, vpn="", line=True, router=CLEAN, priority=CLEAN, modem=CLEAN, **changes
):
    """A measurement of a home network; every argument breaks one thing."""
    web = {"ok": internet, "raw": "", "error": "" if internet else "timed out"}
    dns = {"asked": 7, "answered": 7 if line else 0, "fresh_ok": line, "p50": 12.0}
    far = CLEAN if internet else DEAD
    pings = {
        "router": router,
        "router-priority": priority,
        "modem": modem,
        "1.1.1.1": far,
        "8.8.8.8": far,
    }
    base = {
        "began": "20:00:00",
        "state": state(internet_via="utun11" if vpn else "en0"),
        "vpn": vpn,
        "pings": {k: {"idle": v, "busy": v} for k, v in pings.items()},
        "radio": {},
        "changed_during_test": [],
        "router_macs": ["bb:bb:bb:bb:bb:bb"],
        "dns": {"192.168.50.1": {**dns, "errors": [] if line else ["no answer"]}},
        "system_dns": {"ok": internet, "ms": 20},
        "web": web,
        "web_secure": web,
        "trace_around_vpn": PUBLIC_TRACE if line else STUCK_TRACE,
        "nameservers": ["192.168.50.1"],
    }
    return {**base, **changes}


def problems(m):
    return [layer for level, layer, _ in wd.analyze(m) if level == wd.PROBLEM]


def fake_run(answers):
    """Stand-in for wd.run(). Answers the first command line that contains a key.

    An answer is output, or (exit code, output). An unexpected command fails the test.
    """

    def run(cmd, timeout=15, **options):
        line = cmd if isinstance(cmd, str) else " ".join(cmd)
        run.lines.append(line)
        run.options.append(options)
        for key, answer in answers.items():
            if key in line:
                return answer if isinstance(answer, tuple) else (0, answer)
        raise AssertionError(f"unexpected command: {line}")

    run.lines, run.options = [], []
    return run


def fast_clock(tick):
    """Stand-in for the time module: every look at the clock moves it on by one tick."""
    looks = iter(range(1_000_000))
    return mock.Mock(monotonic=lambda: next(looks) * tick)


def temporary_session(test):
    """A Session whose output folder goes away with the test."""
    test.addCleanup(wd.os.umask, wd.os.umask(0o022))
    folder = tempfile.TemporaryDirectory()
    test.addCleanup(folder.cleanup)
    with mock.patch.dict(wd.os.environ, {"XDG_STATE_HOME": folder.name}):
        return wd.Session("en0", False)


class LocalHTTPServer(http.server.ThreadingHTTPServer):
    """A server on a free port of 127.0.0.1 that does not look up the name of its address.

    HTTPServer does so when it binds. No check needs the name, and the lookup takes seconds on a
    machine whose resolver does not know 127.0.0.1.
    """

    def __init__(self, handler):
        super().__init__(("127.0.0.1", 0), handler)

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


def start_serving(test):
    """Run serve() on a free loopback port. Returns (port, what it printed)."""
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    said = []
    patch = mock.patch.object(wd, "say", lambda text="", color="": said.append(text))
    patch.start()
    test.addCleanup(patch.stop)
    threading.Thread(target=wd.serve, args=(port, "127.0.0.1"), daemon=True).start()
    give_up = wd.time.monotonic() + 5
    while not said and wd.time.monotonic() < give_up:
        wd.time.sleep(0.01)
    test.assertIn(f"Ready on port {port}", said[0] if said else "")
    return port, said


class Conclusions(unittest.TestCase):
    def test_healthy_network(self):
        self.assertEqual(problems(measured()), [])
        self.assertIn("Everything works", wd.conclude(measured()))
        self.assertIn("Everything works", wd.conclude(measured(vpn="Nord")))

    def test_untested_internet_is_not_called_working(self):
        m = measured()
        for name in ("web", "web_secure", "system_dns", "dns", "trace_around_vpn"):
            del m[name]
        for ip in wd.INTERNET:
            del m["pings"][ip]
        self.assertEqual(problems(m), [])
        self.assertIn("internet was not tested", wd.conclude(m))

    def test_stuck_vpn_on_a_working_line(self):
        self.assertIn("Nord cannot get through", wd.conclude(measured(internet=False, vpn="Nord")))

    def test_vpn_not_blamed_when_the_line_is_down(self):
        text = wd.conclude(measured(internet=False, vpn="Nord", line=False))
        self.assertIn("not the VPN", text)

    def test_router_lookups_alone_do_not_prove_the_line_works(self):
        # Dec 2026: the house was offline, but the router still answered made-up names.
        m = measured(internet=False, vpn="Nord", trace_around_vpn=STUCK_TRACE)
        self.assertIn("not clear whether Nord or the line", wd.conclude(m))
        m["dns"]["192.168.50.1"].update(fresh_ok=False, made_up_answer=["10.0.0.1"])
        self.assertIn("not the VPN", wd.conclude(m))
        self.assertIn("10.0.0.1", str(wd.analyze(m)))

    def test_vpn_not_blamed_when_the_router_is_unreachable(self):
        text = wd.conclude(measured(internet=False, vpn="Nord", router=DEAD))
        self.assertIn("Mac to router", text)

    def test_provider_side_fault(self):
        m = measured(internet=False, line=False)
        self.assertEqual(problems(m)[:2], ["Router to internet", "Modem"])
        self.assertIn("provider", dict((b, c) for _, b, c in wd.analyze(m))["Modem"])

    def test_stuck_queue_is_the_nearest_failure(self):
        m = measured(internet=False, router=DEAD)
        self.assertEqual(problems(m)[0], "Mac to router")
        self.assertIn("one queue is stuck", wd.conclude(m))

    def test_one_dead_server_is_not_the_line(self):
        m = measured()
        m["pings"]["8.8.8.8"] = {"idle": DEAD, "busy": DEAD}
        self.assertNotIn("Router to internet", problems(m))

    def test_no_address_and_no_link(self):
        for vpn in ("", "Nord"):
            broken = measured(vpn=vpn, state=state(ip="169.254.9.9", router=""), pings={})
            self.assertEqual(problems(broken), ["Getting an address (DHCP)"])
            self.assertIn("usable address", wd.conclude(broken))
            off = measured(vpn=vpn, state=state(active=False, ip="", router=""), pings={})
            self.assertEqual(problems(off), ["Joining the Wi-Fi"])
            self.assertIn("never connected", wd.conclude(off))

    def test_double_router_and_foreign_dhcp(self):
        m = measured(router_says={"NewExternalIPAddress": "192.168.86.40"})
        m["state"]["dhcp_server"] = "192.168.50.7"
        layers = [layer for level, layer, _ in wd.analyze(m) if level == wd.WARNING]
        self.assertIn("Double router", layers)
        self.assertIn("Getting an address (DHCP)", layers)


class Outages(unittest.TestCase):
    """--minutes exists for trouble that comes and goes, which an average hides."""

    START = 1_800_000_000.0

    def pings(self, seconds, *gaps):
        """Idle statistics for a run with silent stretches: (start second, length)."""
        rows = []
        for i in range(int(seconds / wd.PING_EVERY)):
            at = i * wd.PING_EVERY
            lost = any(start <= at < start + length for start, length in gaps)
            rows.append((self.START + at, "x", None if lost else 5.0))
        return wd.ping_stats(rows, "x", self.START, self.START + seconds)

    def watched(self, router=(), one=(), eight=(), **changes):
        m = measured(**changes)
        for name, gaps in (("router", router), ("1.1.1.1", one), ("8.8.8.8", eight)):
            m["pings"][name]["idle"] = self.pings(600, *gaps)
        return m

    def test_router_gap_is_a_problem_with_and_without_a_vpn(self):
        gap = [(300, 15)]
        for vpn in ("", "Nord"):
            m = self.watched(gap, gap, gap, vpn=vpn)
            self.assertFalse(wd.hop_is_bad(m["pings"]["router"]["idle"]), "too short to average")
            self.assertEqual(problems(m), ["Mac to router"])
            text = wd.conclude(m)
            self.assertNotIn("Everything works", text)
            self.assertNotIn("Nord", text)
            self.assertIn(f"longest gap 15 s at {wd.clock(self.START + 300)}", text)

    def test_internet_gap_needs_both_targets_and_a_working_router(self):
        for vpn in ("", "Nord"):
            m = self.watched((), [(300, 15)], [(302, 15)], vpn=vpn)
            self.assertEqual(problems(m), ["Router to internet"])
            text = wd.conclude(m)
            self.assertIn(f"nothing for 13 s at {wd.clock(self.START + 302)}", text)
            self.assertNotIn("cannot get through", text)
        self.assertEqual(problems(self.watched((), [(100, 15)], [(300, 15)])), [])
        self.assertEqual(problems(self.watched((), [(100, 15)], ())), [])
        # Two unrelated gaps that happen to touch
        self.assertEqual(problems(self.watched((), [(100, 15)], [(114, 15)])), [])

    def test_each_gap_is_blamed_on_the_hop_that_caused_it(self):
        # The router went away once, and later the line did.
        line = [(100, 10), (400, 4)]
        self.assertEqual(
            problems(self.watched([(100, 10)], line, line)), ["Mac to router", "Router to internet"]
        )
        # A longer gap on one target must not hide the one they shared.
        m = self.watched((), [(50, 10), (400, 4)], [(400, 4)])
        self.assertEqual(problems(m), ["Router to internet"])

    def test_a_lost_ping_is_normal(self):
        for length in (0.2, 1.8):
            gap = [(300, length)]
            m = self.watched(gap, gap, gap)
            self.assertEqual(problems(m), [], length)
            self.assertNotIn("gap", str(wd.analyze(m)))
        self.assertEqual(problems(self.watched([(300, 2)])), ["Mac to router"])


RADIO = {"rssi": -50, "rssi_worst": -52, "noise": -90, "snr": 40, "rate": 1200}
RADIO.update(channels=["100 (5 GHz, 80 MHz)"], channel=100)
LINK = {"failed_pct": 0.0, "retried_pct": 1.0, "channel_busy_pct": 20.0}
CONNECTED = {"NewConnectionStatus": "Connected", "NewUptime": "7200"}


def dns(**changes):
    answer = {"asked": 10, "answered": 10, "fresh_ok": True, "p50": 12.0, "errors": ["no answer"]}
    return {"192.168.50.1": {**answer, **changes}}


class Rules(unittest.TestCase):
    """Every rule in analyze(): what sets it off, and the nearest thing that does not."""

    def check(self, level, layer, bad, fine):
        with self.subTest(layer=layer, bad=bad):
            self.assertIn((level, layer), self.rows(bad))
            self.assertNotIn((level, layer), self.rows(fine))

    def rows(self, changes):
        return [(level, layer) for level, layer, _ in wd.analyze(measured(**changes))]

    def test_problems(self):
        loads, fails = {"ok": True, "raw": ""}, {"ok": False, "raw": "", "error": "bad certificate"}
        v6 = {"has_address": True, "ping_ok": True, "web": loads}
        for layer, bad, fine in (
            (
                "Staying connected",
                {"changed_during_test": ["20:00:01 router: 192.168.50.1 -> none"]},
                {"changed_during_test": []},
            ),
            (
                "Radio delivery",
                {"link_report": {**LINK, "failed_pct": 10.1}},
                {"link_report": {**LINK, "failed_pct": 10.0}},
            ),
            ("VPN", {"vpn_stuck_messages": 1}, {"vpn_stuck_messages": 0}),
            ("Name lookups (DNS)", {"dns": dns(answered=7)}, {"dns": dns(answered=8)}),
            ("Name lookups (DNS)", {"dns": dns(p50=501)}, {"dns": dns(p50=500)}),
            ("Name lookups (DNS)", {"system_dns": {"ok": False}}, {"system_dns": {"ok": True}}),
            ("Web pages", {"web": loads, "web_secure": fails}, {"web": loads, "web_secure": loads}),
            ("IPv6", {"ipv6": {**v6, "ping_ok": False}}, {"ipv6": v6}),
            ("IPv6", {"ipv6": {**v6, "web": fails}}, {"ipv6": {"has_address": False}}),
        ):
            self.check(wd.PROBLEM, layer, bad, fine)

    def test_warnings(self):
        delays = {"typical_ms": 2, "max_ms": 500}
        for layer, bad, fine in (
            (
                "Staying connected",
                {"router_macs": ["bb:bb:bb:bb:bb:bb", "cc:cc:cc:cc:cc:cc"]},
                {"router_macs": ["bb:bb:bb:bb:bb:bb"]},
            ),
            ("Radio signal", {"radio": {**RADIO, "rssi": -75}}, {"radio": {**RADIO, "rssi": -74}}),
            ("Radio signal", {"radio": {**RADIO, "snr": 14}}, {"radio": {**RADIO, "snr": 15}}),
            ("Radio delivery", {"stalls_logged": 1}, {"stalls_logged": 0}),
            ("Radio delivery", {"send_delays": {**delays, "max_ms": 501}}, {"send_delays": delays}),
            ("Radio delivery", {"link_report": {}}, {"link_report": LINK}),
            ("macOS's own log", {"log_incomplete": True}, {"log_incomplete": False}),
            (
                "Speed to router",
                {"router_speed": {"mbps": 29}},
                {"router_speed": {"mbps": 30}},
            ),
            (
                "Speed to your other computer",
                {"peer_speed": {"error": "no answer"}},
                {"peer_speed": {"up_mbps": 300, "down_mbps": 400}},
            ),
            (
                "Double router",
                {"gateways": {"192.168.50.9": "http://192.168.50.9/d.xml"}},
                {"gateways": {"192.168.50.1": "http://192.168.50.1/d.xml"}},
            ),
            (
                "House traffic",
                {"house_traffic": {"up_mbps": 26, "down_mbps": 1}},
                {"house_traffic": {"up_mbps": 25, "down_mbps": 99}},
            ),
            ("Packet size", {"mtu": 1491}, {"mtu": 1492}),
            ("Packet size", {"mtu": 1279, "vpn": "Nord"}, {"mtu": 1280, "vpn": "Nord"}),
        ):
            self.check(wd.WARNING, layer, bad, fine)

    def test_dead_modem_and_live_modem_read_differently(self):
        said = {}
        for name, modem in (("dead", DEAD), ("live", CLEAN)):
            found = wd.analyze(measured(internet=False, line=False, modem=modem))
            said[name] = {layer: text for _, layer, text in found}["Modem"]
        self.assertIn("modem does not answer", said["dead"])
        self.assertIn("modem answers", said["live"])

    def test_internet_speed_is_reported(self):
        def said(**changes):
            return [(a, c) for a, b, c in wd.analyze(measured(**changes)) if b == "Internet speed"]

        speed = {"up_mbps": 11.1, "down_mbps": 222.2}
        self.assertEqual(said(internet_speed=speed), [(wd.GOOD, "222.2 Mbps down, 11.1 Mbps up.")])
        self.assertIn("through Nord", said(internet_speed=speed, vpn="Nord")[0][1])
        failed = said(internet_speed={"error": "networkQuality failed (-1004)"})
        self.assertEqual(failed[0][0], wd.WARNING)
        self.assertIn("-1004", failed[0][1])
        self.assertEqual(said(), [])


class RoutersOwnView(unittest.TestCase):
    LAYER = "Router's own view"

    def said(self, m):
        return [(level, text) for level, layer, text in wd.analyze(m) if layer == self.LAYER]

    def test_no_status_is_no_finding(self):
        for says in (
            {"NewWANAccessType": "Cable", "NewPhysicalLinkStatus": "Up"},
            {"NewExternalIPAddress": "198.51.100.4"},
        ):
            self.assertEqual(self.said(measured(router_says=says)), [])

    def test_working_internet_outweighs_the_router(self):
        down = {"NewConnectionStatus": "Disconnected"}
        self.assertEqual(self.said(measured(router_says=CONNECTED))[0][0], wd.GOOD)
        self.assertEqual(self.said(measured(router_says=down))[0][0], wd.WARNING)
        broken = measured(internet=False, line=False, router_says=down)
        self.assertEqual(self.said(broken)[0][0], wd.PROBLEM)
        # With --lan-only nothing else was measured that could contradict the router.
        untested = measured(router_says=down)
        for name in ("web", "web_secure", "system_dns", "dns", "trace_around_vpn"):
            del untested[name]
        for ip in wd.INTERNET:
            del untested["pings"][ip]
        self.assertEqual(self.said(untested)[0][0], wd.PROBLEM)

    def test_odd_uptimes_are_left_out(self):
        for uptime in ("3 days", "n/a", "1234.5", "", "\u00b2", "9" * 5000):
            says = {"NewConnectionStatus": "Connected", "NewUptime": uptime}
            level, text = self.said(measured(router_says=says))[0]
            self.assertEqual(level, wd.GOOD)
            self.assertNotIn("hours", text)
        self.assertIn("up 2.0 hours", self.said(measured(router_says=CONNECTED))[0][1])


class LoginPages(unittest.TestCase):
    """Hotel and cafe Wi-Fi answers every web page with its own login page."""

    def fetch(self, code, body=b"<html>Welcome</html>", location=""):
        """What check_web() makes of a local server that gives this answer."""

        class Page(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(code)
                if location:
                    self.send_header("Location", location)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, format, *args):
                pass

        with LocalHTTPServer(Page) as server:
            threading.Thread(target=server.serve_forever, args=(0.01,), daemon=True).start()
            with mock.patch.object(wd, "WEB_CHECK", f"127.0.0.1:{server.server_port}/x.html"):
                got = wd.check_web("http")
            server.shutdown()
        return got

    def test_login_page_is_named(self):
        if not pathlib.Path("/usr/bin/curl").exists():
            self.skipTest("/usr/bin/curl is not installed")
        login = self.fetch(302, location="http://login.example.net/start?a=b")
        self.assertEqual((login["ok"], login["http_code"], login["error"]), (False, 302, ""))
        secure = {"ok": False, "raw": "", "error": "SSL certificate problem"}
        for changes in ({}, {"internet": False}, {"internet": False, "vpn": "Nord"}):
            m = measured(**{**changes, "web": login, "web_secure": secure})
            for text in (wd.conclude(m), str(wd.analyze(m))):
                self.assertIn("login page", text, changes)
                self.assertIn("sign in", text, changes)
                self.assertIn("login.example.net", text, changes)
        m = measured(web=self.fetch(200), web_secure=secure)
        self.assertIn("sign in", wd.conclude(m))

    def test_a_router_that_answers_everything_may_not_be_a_login_page(self):
        page = {"ok": False, "raw": "", "error": "", "http_code": 200.0}
        m = measured(internet=False, web=page, dns=dns(made_up_answer=["10.0.0.1"]))
        self.assertIn("no internet", wd.conclude(m))

    def test_nearer_failures_come_first(self):
        page = {"ok": False, "raw": "", "error": "", "http_code": 302.0}
        self.assertIn("Mac to router", wd.conclude(measured(web=page, router=DEAD)))

    def test_other_failures_are_readable(self):
        if not pathlib.Path("/usr/bin/curl").exists():
            self.skipTest("/usr/bin/curl is not installed")
        text = wd.conclude(measured(web=self.fetch(500)))
        self.assertTrue(text.endswith("failed: HTTP 500"), text)
        self.assertNotIn("sign in", text)
        works = self.fetch(200, b"<HTML><TITLE>Success</TITLE></HTML>")
        self.assertEqual((works["ok"], works["http_code"], works["error"]), (True, 200, ""))
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            closed = s.getsockname()[1]
        with mock.patch.object(wd, "WEB_CHECK", f"127.0.0.1:{closed}/"):
            refused = wd.check_web("http")
        self.assertEqual((refused["ok"], refused["http_code"]), (False, 0))
        self.assertIn("connect", wd.conclude(measured(web=refused)))

    def test_curl_timeout_keeps_its_message(self):
        tail = "\n000 0.004 0.000 0.000 8.001  Connection timed out after 8001 milliseconds"
        with mock.patch.object(wd, "run", fake_run({"/usr/bin/curl": (28, tail)})) as run:
            got = wd.check_web("https", "-6")
        self.assertIn("-6", run.lines[0])
        self.assertIn("https://captive.apple.com", run.lines[0])
        self.assertEqual(got["error"], "Connection timed out after 8001 milliseconds")
        self.assertIn("timed out after 8001", wd.conclude(measured(web=got)))


class Report(unittest.TestCase):
    def test_details(self):
        radio = {"standard": "Wi-Fi 6", "security": "WPA2", "channels": ["100 (5 GHz, 80 MHz)"]}
        radio.update(channel=100, rssi=-48, rssi_worst=-50, noise=-92, snr=44, rate=1201)
        m = measured(
            vpn="Nord",
            radio=radio,
            lease={"hours": 24.0, "dns": ["192.168.50.1"]},
            nearby_channels=[100, 6, 100],
            public_ip="203.0.113.7",
            router_says={"NewExternalIPAddress": "198.51.100.4"},
        )
        rows = dict(wd.connection_details(m))
        self.assertEqual(rows["Wi-Fi"], "Wi-Fi 6, WPA2, channel 100 (5 GHz, 80 MHz)")
        self.assertEqual(rows["Nearby"], "3 other networks in range, 2 on this channel")
        self.assertIn("192.168.50.191/24", rows["This Mac"])
        self.assertIn("lease 24 h", rows["DHCP"])
        self.assertEqual(rows["Public IP"], "203.0.113.7 (through the VPN)")
        self.assertIn("198.51.100.4", rows["Router's IP"])

    def test_routers_internet_address(self):
        real, none = "96.120.1.1", "0.0.0.0"

        def shown(upnp=None, **natpmp):
            says = {} if upnp is None else {"NewExternalIPAddress": upnp}
            m = measured(router_says=says, natpmp=natpmp)
            self.assertNotIn("Double router", [layer for _, layer, _ in wd.analyze(m)])
            return dict(wd.connection_details(m)).get("Router's IP")

        self.assertEqual(shown(real), f"{real} on the internet side")
        self.assertEqual(shown(ok=True, external_ip=real), f"{real} on the internet side")
        self.assertEqual(shown(none, ok=True, external_ip=real), f"{real} on the internet side")
        for answer in (shown(none), shown(""), shown(ok=True, external_ip=none)):
            self.assertEqual(answer, "none (the router has no internet address)")
        # An error from the router says nothing about its address, whatever the field holds.
        self.assertIsNone(shown(ok=False, external_ip=none))
        self.assertIsNone(shown(ok=False, external_ip="10.0.0.4"))
        self.assertIsNone(shown())

    def test_every_kind_of_security_has_a_name(self):
        reading = {"rssi": -50, "noise": -90, "rate": 1200, "channel": 100, "width": 80}
        reading.update(band="5 GHz", phy=6)

        def named(code):
            session = mock.Mock(radio=[(1.0, {**reading, "security": code})])
            return wd.radio_summary(session, 0, 2)["security"]

        names = [named(code) for code in range(16)]  # CoreWLANTypes.h defines 0 to 15
        self.assertNotIn("other security", names)
        self.assertEqual(len(set(names)), 16)
        for code in (7, 8, 9, 10, 12):
            self.assertIn("Enterprise", names[code])
        for code in (14, 15):
            self.assertIn("no password", names[code])
            self.assertIn("OWE", names[code])
        self.assertEqual(named(99), "other security")

    def test_details_without_a_connection(self):
        off = state(active=False, ip="", router="", dhcp_server="", router_mac="")
        rows = dict(wd.connection_details(measured(state=off, pings={}, nameservers=[])))
        self.assertIn("no address", rows["This Mac"])
        self.assertNotIn("Router", rows)

    def run_main(self, folder, measure):
        session = mock.Mock(iface="en0", started=0.0, dir=folder)
        session.write = lambda name, text: (pathlib.Path(folder) / name).write_text(text)
        said = []
        with (
            mock.patch.multiple(
                wd,
                Session=lambda *_: session,
                wifi_interface=lambda: "en0",
                measure=measure,
                scan_nearby=mock.Mock(),
                save_history=mock.Mock(),
                harvest_logs=mock.Mock(),
                say=lambda text="", color="": said.append(text),
            ),
            mock.patch.object(wd.sys, "platform", "darwin"),
            mock.patch.object(wd.subprocess, "run", side_effect=AssertionError("ran a command")),
            mock.patch("builtins.input", side_effect=AssertionError("asked a question")),
        ):
            code = wd.main([])
        session.close.assert_called()
        return code, "\n".join(said)

    def test_one_pass_with_no_questions(self):
        measure = mock.Mock(return_value=measured())
        with tempfile.TemporaryDirectory() as folder:
            code, said = self.run_main(folder, measure)
            summary = (pathlib.Path(folder) / "summary.md").read_text()
            saved = json.loads((pathlib.Path(folder) / "results.json").read_text())
        self.assertEqual(code, 0)
        measure.assert_called_once()
        for text in (summary, said):
            self.assertIn("192.168.50.191/24", text)
            self.assertIn("Everything works", text)
            self.assertIn("Mac to router", text)
        self.assertFalse(saved["root"])

    def test_ctrl_c_stops_cleanly(self):
        with tempfile.TemporaryDirectory() as folder:
            code, said = self.run_main(folder, mock.Mock(side_effect=KeyboardInterrupt))
        self.assertEqual(code, 130)
        self.assertIn("Stopped before the report", said)


class Parsing(unittest.TestCase):
    def test_echo_checksum_is_valid(self):
        for ident, seq in ((1, 1), (0xFFFF, 0xFFFF), (0xF7FF, 0), (0xF000, 0x0800)):
            packet = wd.echo_request(ident, seq, 56)
            total = sum(struct.unpack(f"!{len(packet) // 2}H", packet))
            while total >> 16:
                total = (total >> 16) + (total & 0xFFFF)
            self.assertEqual(total, 0xFFFF, (ident, seq))

    def test_echo_reply(self):
        reply = b"\x45" + bytes(19) + struct.pack("!BBHHH", 0, 0, 0, 7, 9)
        self.assertEqual(wd.parse_echo_reply(reply), (7, 9))
        self.assertIsNone(wd.parse_echo_reply(reply[:22]))
        self.assertIsNone(wd.parse_echo_reply(b""))

    def test_ping_stats(self):
        rows = [(i * 0.2, "r", 5.0) for i in range(10)]
        rows += [(2 + i * 0.2, "r", None) for i in range(5)]
        rows += [(3.0, "r", "No route to host"), (0.0, "other", 99.0)]
        s = wd.ping_stats(rows, "r", 0, 10)
        self.assertEqual((s["sent"], s["loss"], s["p50"]), (16, 37.5, 5.0))
        self.assertEqual(s["longest_outage_s"], 1.2)
        self.assertEqual(s["errors"], ["No route to host"])
        self.assertIsNone(wd.ping_stats(rows, "absent", 0, 10))

    def test_link_log(self):
        line = (
            "2026-12-16 23:46:16.667 Df airportd[1:2] LQM: rssi=-51dBm per_ant_rssi=(-52dBm)"
            " snr=35 cca=23.0% txRate=960.7Mbps txFrames=800 txFail=80 txRetrans=8"
            " txFallbackRate=576.5Mbps channel = 149 BW = 80"
        )
        s = wd.lqm_summary(wd.parse_lqm(line + "\nnoise\n", "en0"))
        self.assertEqual((s["rssi"], s["send_rate"], s["failed_pct"]), (-51, 960.7, 10.0))
        self.assertEqual(s["channels"], [149])
        delays = "x LQM-WiFi: BE : Count: 9 avgLatencyMs:2 maxLatencyMs:700\n"
        delays += "x LQM-WiFi: BE : Count: 0 avgLatencyMs:0 maxLatencyMs:0\n"
        self.assertEqual(wd.send_delays(delays), {"typical_ms": 2, "max_ms": 700})

    def test_house_traffic_survives_counter_wrap(self):
        wrapped = wd.house_traffic((0.0, (1 << 32) - 125_000, 0), (1.0, 125_000, 1_250_000))
        self.assertEqual(wrapped, {"up_mbps": 2.0, "down_mbps": 10.0})
        self.assertIsNone(wd.house_traffic(None, (1.0, 1, 1)))

    def test_nearby_networks(self):
        block = "            name:\n              Channel: {} (5GHz, 80MHz)\n"
        text = "Current Network Information:\n" + block.format(100)
        self.assertEqual(wd.parse_nearby(text), [])
        text += "          Other Local Wi-Fi Networks:\n" + block.format(6) + block.format(149)
        self.assertEqual(wd.parse_nearby(text), [6, 149])

    def test_lease(self):
        packet = "lease_time (uint32): 0xe10\ndomain_name_server (ip_mult): {10.0.0.1, 1.1.1.1}\n"
        with mock.patch.object(wd, "run", return_value=(0, packet)):
            self.assertEqual(wd.read_lease("en0"), {"hours": 1.0, "dns": ["10.0.0.1", "1.1.1.1"]})
        with mock.patch.object(wd, "run", return_value=(1, "")):
            self.assertEqual(wd.read_lease("en0"), {"hours": None, "dns": []})

    def test_private_hops(self):
        hops = [{"ip": ip} for ip in ("192.168.50.1", "192.168.86.1", "96.120.1.1", "10.0.0.1")]
        self.assertEqual(wd.private_hops(hops), ["192.168.50.1", "192.168.86.1"])

    def test_provider_hop_is_not_a_double_router(self):
        def warnings(*ips):
            trace = [{"ip": ip, "ms": 10.0} for ip in ips]
            m = measured(trace_around_vpn=trace)
            return [layer for level, layer, _ in wd.analyze(m) if level == wd.WARNING]

        # Comcast's own equipment uses a private address right after the home router
        self.assertNotIn(
            "Double router", warnings("192.168.50.1", "172.30.168.250", "96.217.91.205")
        )
        # A second router at home (an Xfinity gateway, another Wi-Fi router) still counts
        self.assertIn("Double router", warnings("192.168.50.1", "10.0.0.1", "96.217.91.205"))
        self.assertIn("Double router", warnings("192.168.50.1", "192.168.86.1", "96.217.91.205"))

    def test_only_internet_gateways_count_as_routers(self):
        hue = (
            b"HTTP/1.1 200 OK\r\nLOCATION: http://192.168.50.202:80/description.xml\r\n"
            b"SERVER: Hue/1.0 UPnP/1.0 IpBridge/1.78.0\r\nST: upnp:rootdevice\r\n"
            b"USN: uuid:2f402f80-da50-11e1-9b23-0017882c712f::upnp:rootdevice\r\n\r\n"
        )
        router = (
            b"HTTP/1.1 200 OK\r\nLOCATION: http://192.168.50.1:5431/rootDesc.xml\r\n"
            b"ST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r\n\r\n"
        )
        self.assertIsNone(wd.gateway_location(hue))
        self.assertEqual(wd.gateway_location(router), "http://192.168.50.1:5431/rootDesc.xml")


class LocalServers(unittest.TestCase):
    def test_dns_client(self):
        self.check_dns_client("127.0.0.1")

    def test_dns_client_over_ipv6(self):
        tested = 0
        for address in ("::1", "fe80::1%lo0"):  # macOS gives lo0 a link-local address too
            try:
                with socket.socket(socket.AF_INET6, socket.SOCK_DGRAM) as s:
                    s.bind(socket.getaddrinfo(address, 0, type=socket.SOCK_DGRAM)[0][4])
            except OSError:
                continue
            with self.subTest(address=address):
                self.check_dns_client(address)
            tested += 1
        if not tested:
            self.skipTest("no IPv6 loopback address")

    def check_dns_client(self, address):
        family, _, _, _, local = socket.getaddrinfo(address, 0, type=socket.SOCK_DGRAM)[0]
        with socket.socket(family, socket.SOCK_DGRAM) as server:
            server.bind(local)

            def answer(rcode):
                query, client = server.recvfrom(512)
                server.sendto(b"??" + query[2:], client)  # A stray reply must be ignored
                server.sendto(query[:2] + bytes([0x81, 0x80 | rcode]) + query[4:], client)

            for rcode, ok in ((0, True), (3, True), (2, False)):
                threading.Thread(target=answer, args=(rcode,), daemon=True).start()
                got = wd.dns_query(address, "a.example.com", port=server.getsockname()[1])
                self.assertEqual((got["ok"], got["rcode"]), (ok, rcode))
            got = wd.dns_query(address, "a.example.com", 0.1, server.getsockname()[1])
            self.assertEqual(got, {"ok": False, "error": "no answer"})

    def test_faked_dns_answers_are_spotted(self):
        def query(answer):
            question = b"\x01a\x07example\x03com\x00\x00\x01\x00\x01"
            return b"id\x81\x80\x00\x01\x00\x01\x00\x00\x00\x00" + question + answer

        record = b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x00\x00\x04\x0a\x00\x00\x01"
        self.assertEqual(wd.dns_addresses(query(record)), ["10.0.0.1"])
        self.assertEqual(wd.dns_addresses(query(b"\xc0")), [])
        cases = (
            (["17.253.144.10"], [], True),  # A real server
            (["10.0.0.1"], ["10.0.0.1"], False),  # The router answers everything itself
            ([], [], False),  # The router answers, but with nothing
        )
        for known, made_up, real in cases:

            def reply(_, name, known=known, made_up=made_up):
                ips = known if name in wd.DNS_NAMES else made_up
                return {"ok": True, "ms": 5.0, "rcode": 0, "ips": ips}

            with mock.patch.object(wd, "dns_query", reply):
                got = wd.check_dns(["192.168.50.1"])["192.168.50.1"]
            self.assertEqual((got["fresh_ok"], got["made_up_answer"]), (real, made_up))

    def test_router_questions(self):
        kind = "urn:schemas-upnp-org:service:WANIPConnection:1"

        class Router(http.server.BaseHTTPRequestHandler):
            def reply(self, text):
                self.send_response(200)
                self.end_headers()
                self.wfile.write(text.encode())

            def do_GET(self):
                self.reply(
                    f"<service><serviceType>{kind}</serviceType><controlURL>/c</controlURL></service>"
                    "<service><serviceType>urn:x:service:WANIPConnection:2</serviceType>"
                    "<controlURL>http://203.0.113.9/c</controlURL></service>"
                )

            def do_POST(self):
                self.rfile.read(int(self.headers["Content-Length"]))
                self.reply("<NewConnectionStatus>Connected</NewConnectionStatus>")

            def log_message(self, format, *args):
                pass

        with LocalHTTPServer(Router) as server:
            threading.Thread(target=server.serve_forever, args=(0.01,), daemon=True).start()
            url = f"http://127.0.0.1:{server.server_port}/d.xml"
            info = wd.RouterInfo("127.0.0.1", url)
            self.assertEqual(list(info.services), [kind], "must not follow links off the router")
            self.assertEqual(info.status()["NewConnectionStatus"], "Connected")
            self.assertIsNone(info.traffic())
            self.assertEqual(wd.RouterInfo("192.0.2.1", url).services, {})
            server.shutdown()

    def test_peer_speed(self):
        bound = []

        def bind(sock, address):
            bound.append(address)
            return socket.SocketType.bind(sock, address)

        sockets = type("RecordingSocket", (socket.socket,), {"bind": bind})
        with (
            mock.patch.object(wd, "PEER_SECONDS", 0.3),
            mock.patch.object(wd.socket, "socket", sockets),
        ):
            port, said = start_serving(self)
            result = wd.peer_speed("127.0.0.1", port, 0.3)
        self.assertEqual(bound[-1], ("127.0.0.1", port), "must not listen on other interfaces")
        self.assertGreater(result.get("up_mbps", 0), 1, json.dumps(result))
        self.assertGreater(result.get("down_mbps", 0), 1, json.dumps(result))
        self.assertIn("tested upload with 127.0.0.1", "\n".join(said))

    def test_mistyped_peer_name_is_explained(self):
        unknown = socket.gaierror(socket.EAI_NONAME, "nodename nor servname provided")
        with mock.patch.object(wd.socket, "create_connection", side_effect=unknown):
            self.assertEqual(wd.peer_speed("no-such-host")["error"], "no such computer name")
        busy = socket.gaierror(socket.EAI_AGAIN, "Temporary failure in name resolution")
        self.assertEqual(wd.error_name(busy), "Temporary failure in name resolution")
        self.assertEqual(
            wd.error_name(OSError(wd.errno.EHOSTUNREACH, "x")),
            wd.os.strerror(wd.errno.EHOSTUNREACH),
        )


class Safety(unittest.TestCase):
    def test_lan_only_talks_to_the_router_alone(self):
        opts = wd.parse_args(["--lan-only"])
        seen = []

        class FakePinger:
            def __init__(self, targets, *_):
                seen.extend(ip for ip, _ in targets.values())

            def start(self):
                pass

            def finish(self):
                return []

        def fail(*args, **kwargs):
            raise AssertionError(f"internet check ran: {args}")

        blocked = (
            "check_system_dns",
            "check_public_ip",
            "check_dns",
            "check_web",
            "check_mtu",
            "check_trace",
            "check_ipv6",
        )
        with (
            mock.patch.multiple(
                wd,
                net_state=lambda _: state(),
                is_hotspot=lambda *_: False,
                vpn_name=lambda _: "",
                Pinger=FakePinger,
                check_natpmp=lambda _: {"ok": False},
                find_gateways=lambda *_: {},
                take_snapshot=lambda *_: [],
                router_speed=lambda _: {"mbps": 100, "steps": []},
                check_neighbors=lambda _: {},
                read_lease=lambda _: {},
                system_nameservers=lambda: [],
                say=mock.Mock(),
                check_tcp=lambda ip, port: seen.append(ip) or {"ok": True},
            ),
            mock.patch.object(wd.time, "sleep"),
            contextlib.ExitStack() as stack,
        ):
            for name in blocked:
                stack.enter_context(mock.patch.object(wd, name, fail))
            session = mock.Mock(iface="en0", radio=[], changes=[], root=False)
            wd.measure(session, opts, 0)
        self.assertEqual(set(seen), {state()["router"]})

    def router(self, post_reply):
        """A fake router on 127.0.0.1 whose control URL answers with post_reply(handler)."""
        kind = "urn:schemas-upnp-org:service:WANIPConnection:1"
        hits = []

        class Router(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                hits.append(self.path)
                self.send_response(200)
                self.end_headers()
                body = f"<service><serviceType>{kind}</serviceType><controlURL>/c</controlURL>"
                self.wfile.write((body + "</service>").encode())

            def do_POST(self):
                hits.append(self.path)
                self.rfile.read(int(self.headers["Content-Length"]))
                post_reply(self)

            def log_message(self, format, *args):
                pass

        server = LocalHTTPServer(Router)
        threading.Thread(target=server.serve_forever, args=(0.01,), daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        url = f"http://127.0.0.1:{server.server_port}/d.xml"
        return wd.RouterInfo("127.0.0.1", url), hits

    def test_router_redirects_are_refused(self):
        def redirect(handler):
            handler.send_response(303)
            handler.send_header("Location", "/elsewhere")
            handler.end_headers()

        info, hits = self.router(redirect)
        self.assertEqual(info.status(), {})
        self.assertNotIn("/elsewhere", hits)

    def test_router_text_cannot_drive_the_terminal(self):
        def reply(handler):
            handler.send_response(200)
            handler.end_headers()
            handler.wfile.write(b"<NewConnectionStatus>Up\x1b[2J\x07</NewConnectionStatus>")

        info, _ = self.router(reply)
        self.assertEqual(info.status()["NewConnectionStatus"], "Up[2J")
        with mock.patch.object(sys, "stdout") as out:
            out.isatty.return_value = False
            wd.say("router says \x1b]0;title\x07 ok\x9b")
        printed = "".join(call.args[0] for call in out.write.call_args_list)
        self.assertEqual(printed, "router says ]0;title ok\n")

    def test_results_are_private(self):
        old = wd.os.umask(0o022)
        self.addCleanup(wd.os.umask, old)
        with (
            tempfile.TemporaryDirectory() as home,
            mock.patch.dict(wd.os.environ, {"XDG_STATE_HOME": home}),
        ):
            session = wd.Session("en0", False)
            session.write("summary.md", "x")
            self.assertEqual(wd.os.stat(session.dir).st_mode & 0o777, 0o700)
            self.assertEqual(wd.os.stat(session.path("summary.md")).st_mode & 0o777, 0o600)

    def test_bad_options(self):
        for argv in (["--minutes", "-1"], ["--lan-only", "--internet-speed"], ["nope"], ["--here"]):
            with self.assertRaises(SystemExit), mock.patch.object(sys, "stderr"):
                wd.parse_args(argv)


IFCONFIG = """en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
\tether aa:aa:aa:aa:aa:aa
\tinet6 fe80::1c2a:3b4c:5d6e:7f80%en0 prefixlen 64 secured scopeid 0xb
\tinet6 2001:db8::10 prefixlen 64 autoconf secured
\tinet 192.168.50.191 netmask 0xffffff00 broadcast 192.168.50.255
\tstatus: active
"""
ROUTE = "   route to: 1.1.1.1\ndestination: 1.0.0.0\n  interface: utun11\n      flags: <UP>\n"
VPN_LIST = """Available network connection services in the current set (*=enabled):
* (Connected)      00000000-0000-0000-0000-000000000001 VPN (com.example.vpn) "Example VPN"  [VPN:x]
* (Disconnected)   00000000-0000-0000-0000-000000000002 VPN (com.example.other) "Other"      [VPN:y]
"""


class Commands(unittest.TestCase):
    """Parsers for macOS command output, fed what the commands print."""

    def with_run(self, answers, call, *args):
        with mock.patch.object(wd, "run", fake_run(answers)) as run:
            return call(*args), run

    def test_run_never_raises(self):
        self.assertEqual(wd.run("/bin/echo hello there"), (0, "hello there\n"))
        self.assertEqual(wd.run(["/bin/sh", "-c", "echo oops >&2; exit 3"]), (3, "oops\n"))
        self.assertEqual(wd.run(["/nonexistent/tool"])[0], 127)
        for limit in (0.3, 3, 10):  # A busy machine can take a while to start the shell
            code, text = wd.run(["/bin/sh", "-c", "echo partial; exec sleep 60"], limit)
            self.assertEqual(code, 124)
            self.assertIn(f"[stopped after {limit}s]", text)
            if "partial" in text:
                break
        self.assertIn("partial", text)

    def test_net_state(self):
        answers = {
            "/sbin/ifconfig en0": IFCONFIG,
            "getoption en0 router": "192.168.50.1\n",
            "getoption en0 server_identifier": "192.168.50.2\n",
            "/usr/sbin/arp": "? (192.168.50.1) at b:b:bb:bb:bb:bb on en0 ifscope [ethernet]\n",
            "/sbin/route": ROUTE,
        }
        got, run = self.with_run(answers, wd.net_state, "en0")
        expected = state(dhcp_server="192.168.50.2", router_mac="b:b:bb:bb:bb:bb")
        self.assertEqual(got, {**expected, "ipv6": ["2001:db8::10"], "internet_via": "utun11"})
        # Ctrl-C reaches every child of the terminal; a killed probe reads as a lost connection.
        self.assertTrue(all(o.get("detached") for o in run.options), run.options)

        answers["/usr/sbin/arp"] = "192.168.50.1 (192.168.50.1) -- no entry\n"
        answers["getoption en0 server_identifier"] = (1, "")
        got, _ = self.with_run(answers, wd.net_state, "en0")
        self.assertEqual((got["router_mac"], got["dhcp_server"]), ("", ""))

        off = {"/sbin/ifconfig": "en0: flags=8822\n\tstatus: inactive\n", "/sbin/route": (1, "")}
        got, _ = self.with_run(off, wd.net_state, "en0")
        self.assertEqual((got["active"], got["ip"], got["prefix"]), (False, "", 0))
        self.assertEqual((got["router"], got["internet_via"]), ("", ""))

    def test_wifi_interface(self):
        ports = "Hardware Port: Ethernet\nDevice: en4\n\nHardware Port: Wi-Fi\nDevice: en1\n"
        self.assertEqual(self.with_run({"networksetup": ports}, wd.wifi_interface)[0], "en1")
        self.assertEqual(self.with_run({"networksetup": ""}, wd.wifi_interface)[0], "en0")

    def test_vpn_name(self):
        def name(via, listing):
            return self.with_run({"--nc list": listing}, wd.vpn_name, state(internet_via=via))[0]

        self.assertEqual(name("en0", VPN_LIST), "")
        self.assertEqual(name("utun11", VPN_LIST), "Example VPN")
        self.assertEqual(
            name("utun11", VPN_LIST.replace("(Connected)", "(Disconnected)")), "VPN on utun11"
        )

    def test_is_hotspot(self):
        def metered(router, summary):
            answers = {"getsummary en0": summary}
            return self.with_run(answers, wd.is_hotspot, state(router=router), "en0")[0]

        self.assertTrue(metered("172.20.10.1", ""))
        self.assertTrue(metered("192.168.50.1", "  IsExpensive : TRUE\n"))
        self.assertFalse(metered("192.168.50.1", "  IsExpensive : FALSE\n"))

    def test_nameservers(self):
        resolver = "resolver #{}\n  nameserver[0] : {}\n  if_index : 11 (en0)\n"
        text = resolver.format(1, "192.168.50.1") + resolver.format(2, "1.1.1.1")
        text += resolver.format(3, "192.168.50.1") + resolver.format(4, "2001:db8::53")
        text += resolver.format(5, "fe80::1%en0")
        got, _ = self.with_run({"scutil --dns": text}, wd.system_nameservers)
        self.assertEqual(got, ["192.168.50.1", "1.1.1.1", "2001:db8::53", "fe80::1%en0"])

    def test_system_dns_and_public_ip(self):
        found = {"dscacheutil": "name: wikipedia.org\nip_address: 198.51.100.7\n"}
        self.assertTrue(self.with_run(found, wd.check_system_dns)[0]["ok"])
        self.assertFalse(self.with_run({"dscacheutil": ""}, wd.check_system_dns)[0]["ok"])
        got, _ = self.with_run({"/usr/bin/dig": '"203.0.113.7"\n'}, wd.check_public_ip)
        self.assertEqual(got, "203.0.113.7")
        got, _ = self.with_run({"/usr/bin/dig": (9, ";; timed out\n")}, wd.check_public_ip)
        self.assertEqual(got, "")

    def test_trace(self):
        text = (
            "traceroute to 1.1.1.1 (1.1.1.1), 10 hops max, 40 byte packets\n"
            " 1  192.168.50.1  7.272 ms\n 2  *\n 3  96.120.1.1  20.712 ms\n"
        )
        got, run = self.with_run({"traceroute": text}, wd.check_trace, ["-i", "en0", "1.1.1.1"])
        self.assertEqual(
            got,
            [
                {"ip": "192.168.50.1", "ms": 7.272},
                {"ip": "*", "ms": None},
                {"ip": "96.120.1.1", "ms": 20.712},
            ],
        )
        self.assertTrue(run.lines[0].endswith("-i en0 1.1.1.1"))

    def test_mtu(self):
        def network(largest):
            def ping(cmd, timeout=15, **_):
                return (0 if int(cmd[cmd.index("-s") + 1]) + 28 <= largest else 2), ""

            with mock.patch.object(wd, "run", ping):
                return wd.check_mtu("1.1.1.1")

        self.assertEqual([network(n) for n in (1500, 1420, 1400, 576)], [1500, 1420, 1380, 0])

    def test_ipv6(self):
        self.assertEqual(wd.check_ipv6(state()), {"has_address": False})
        answers = {"/sbin/ping6": (2, "100.0% packet loss"), "/usr/bin/curl": "\n000 0 0 0 0"}
        got, run = self.with_run(answers, wd.check_ipv6, state(ipv6=["2001:db8::10"]))
        self.assertEqual(
            (got["has_address"], got["ping_ok"], got["web"]["ok"]), (True, False, False)
        )
        self.assertTrue(any(line.endswith(" -6") for line in run.lines))

    def test_internet_speed(self):
        def speed(code, text):
            return self.with_run({"networkQuality": (code, text)}, wd.internet_speed)[0]

        works = json.dumps({"dl_throughput": 222_200_000, "ul_throughput": 11_100_000})
        self.assertEqual(speed(0, works), {"up_mbps": 11.1, "down_mbps": 222.2})
        # networkQuality exits 0 even when it could not reach its server.
        failed = json.dumps({"error_code": -1004, "error_domain": "NSURLErrorDomain"})
        self.assertIn("-1004", speed(0, failed)["error"])
        for text in ("{\n[stopped after 60s]", "", json.dumps({"dl_throughput": 5})):
            got = speed(124, text)
            self.assertEqual(list(got), ["error"], text)
            self.assertIn("no answer", got["error"])


class FakeIcmp:
    """Stands in for the ICMP socket: loops echo requests back according to the address.

    With done set to the event that stops a Pinger, the fifth ping sets it, and the held
    answers arrive when the Pinger looks for them after that.
    """

    def __init__(self, behavior):
        self.behavior = behavior  # ip -> "reply", "drop", "hold" or an errno
        self.sent, self.held = 0, []
        self.done, self.looks = None, 0
        self.near, self.far = socket.socketpair(socket.AF_UNIX, socket.SOCK_DGRAM)
        self.near.setblocking(False)
        self.far.setblocking(False)

    def fileno(self):
        """select() calls this once for every wait."""
        if self.done and self.done.is_set():
            self.looks += 1
            # The first wait began before the stop was noticed, and the second one could be
            # the last look. A third one shows that late answers are still waited for.
            if self.looks == 3:
                for reply in self.held:
                    self.far.send(reply)
        return self.near.fileno()

    def recv(self, size):
        return self.near.recv(size)

    def setsockopt(self, *args):
        pass

    def close(self):
        self.near.close()
        self.far.close()

    def sendto(self, packet, address):
        action = self.behavior[address[0]]
        if isinstance(action, int):
            raise OSError(action, wd.os.strerror(action))
        self.sent += 1
        if action == "reply":
            self.far.send(b"\0" + packet[1:])
        elif action == "hold":
            self.held.append(b"\0" + packet[1:])
        if self.done and self.sent == 5:
            self.done.set()


class Pings(unittest.TestCase):
    def test_pinger_records_replies_losses_and_errors(self):
        behavior = {"10.0.0.1": "reply", "10.0.0.2": "drop", "10.0.0.3": wd.errno.EHOSTUNREACH}
        targets = {
            "up": ("10.0.0.1", wd.TC_NORMAL),
            "down": ("10.0.0.2", wd.TC_PRIORITY),
            "cut": ("10.0.0.3", wd.TC_NORMAL),
        }
        seen = []
        with (
            mock.patch.object(wd, "icmp_socket", lambda *_: FakeIcmp(behavior)),
            mock.patch.object(wd, "LOST_AFTER", 0.05),
        ):
            pinger = wd.Pinger(targets, lambda *row: seen.append(row), every=0.01)
            began = wd.time.time()
            pinger.start()
            give_up = wd.time.monotonic() + 10
            while wd.time.monotonic() < give_up:
                if all(sum(n == name for _, n, _ in list(seen)) >= 3 for name in targets):
                    break
                wd.time.sleep(0.01)
            results = pinger.finish()
        self.assertFalse(pinger.is_alive())
        self.assertEqual(results, seen)
        values = {name: [v for _, n, v in results if n == name] for name in targets}
        self.assertTrue(all(len(v) >= 3 for v in values.values()), values)
        self.assertTrue(all(isinstance(v, float) for v in values["up"]), values["up"])
        self.assertEqual(set(values["down"]), {None})
        self.assertEqual(set(values["cut"]), {wd.os.strerror(wd.errno.EHOSTUNREACH)})
        self.assertTrue(all(began <= sent <= wd.time.time() for sent, _, _ in results))

    def finish_with_pings_out(self, action, grace):
        """Stop a Pinger while five pings are unanswered. Returns what it says about them."""
        icmp = FakeIcmp({"10.0.0.1": action})
        with (
            mock.patch.object(wd, "icmp_socket", lambda *_: icmp),
            mock.patch.object(wd, "LAST_ANSWERS", grace),
        ):
            pinger = wd.Pinger({"x": ("10.0.0.1", wd.TC_NORMAL)}, every=0.01)
            icmp.done = pinger.done
            pinger.start()
            self.assertTrue(pinger.done.wait(10))
            results = pinger.finish()
        self.assertFalse(pinger.is_alive())
        return [value for _, _, value in results]

    def test_unanswered_pings_count_as_lost_when_a_short_run_ends(self):
        self.assertEqual(self.finish_with_pings_out("drop", 0.1), [None] * 5)

    def test_answers_that_arrive_while_stopping_count(self):
        values = self.finish_with_pings_out("hold", 4)
        self.assertEqual(len(values), 5)
        self.assertTrue(all(isinstance(v, float) for v in values), values)

    def speed(self, action, tick=0.001):
        """router_speed() on a clock that moves one tick per look, so no step takes real time."""
        clock = fast_clock(tick)
        with (
            mock.patch.object(wd, "icmp_socket", lambda *_: FakeIcmp({"10.0.0.1": action})),
            mock.patch.object(wd, "time", clock),
        ):
            return wd.router_speed("10.0.0.1")

    def test_router_speed(self):
        good = self.speed("reply")
        self.assertGreater(good["mbps"], 0)
        self.assertGreaterEqual(len(good["steps"]), 3)
        self.assertEqual([s["in_flight"] for s in good["steps"][:3]], [16, 32, 64])
        self.assertTrue(all(s["p50"] is not None for s in good["steps"]))
        silent = self.speed("drop", 0.1)
        self.assertEqual((silent["mbps"], silent["steps"][0]["loss"]), (0.0, 100.0))
        cut = self.speed(wd.errno.EHOSTUNREACH)
        self.assertEqual(cut["error"], wd.os.strerror(wd.errno.EHOSTUNREACH))

    def test_icmp_socket_asks_for_the_traffic_class(self):
        with mock.patch.object(wd.socket, "socket") as make:
            made = wd.icmp_socket(wd.TC_PRIORITY)
            make.return_value.setsockopt.side_effect = OSError("not on this system")
            self.assertIs(wd.icmp_socket(), made)
        make.assert_called_with(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_ICMP)
        self.assertEqual(made.setsockopt.call_args_list[0].args[1:], (wd.SO_TRAFFIC_CLASS, 900))
        made.setblocking.assert_called_with(False)

    def test_neighbors(self):
        made = []

        class FakePinger:
            def __init__(self, targets, on_result=None, every=0.2):
                self.targets = targets
                made.append(self)

            def start(self):
                self.at = wd.time.time()

            def finish(self):
                answers = {"192.168.50.7": 5.0, "192.168.50.8": None}
                return [(self.at, n, v) for n, v in answers.items() if n in self.targets]

        with (
            mock.patch.object(wd, "Pinger", FakePinger),
            mock.patch.object(wd.time, "sleep"),
        ):
            got = wd.check_neighbors(state())
            self.assertEqual(wd.check_neighbors(state(prefix=16)), {})
            self.assertEqual(wd.check_neighbors(state(ip="203.0.113.5")), {})
        self.assertEqual(len(made[0].targets), 252)  # 254 hosts, less this Mac and the router
        self.assertEqual(list(got), ["192.168.50.7"])
        self.assertEqual(got["192.168.50.7"]["p50"], 5.0)


class RouterProtocols(unittest.TestCase):
    def natpmp(self, data):
        with mock.patch.object(wd.socket, "socket") as make:
            conn = make.return_value.__enter__.return_value
            conn.recv.return_value = data
            got = wd.check_natpmp("192.168.50.1")
        conn.connect.assert_called_with(("192.168.50.1", 5351))
        return got

    def test_natpmp(self):
        address = socket.inet_aton("198.51.100.4")
        # An uptime above 65535 needs all four of its bytes in the right place.
        good = self.natpmp(struct.pack("!BBHI4s", 0, 128, 0, 100_000, address))
        self.assertEqual(good, {"ok": True, "uptime_s": 100_000, "external_ip": "198.51.100.4"})
        self.assertFalse(self.natpmp(struct.pack("!BBHI4s", 0, 128, 3, 100_000, address))["ok"])
        for odd in (b"\0\x80\0\0", struct.pack("!BBHI4s", 0, 1, 0, 1, address)):
            self.assertEqual(self.natpmp(odd), {"ok": False, "error": "unexpected answer"})

    def test_find_gateways(self):
        reply = (
            b"HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:5431/rootDesc.xml\r\n"
            b"ST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r\n\r\n"
        )
        asked = []
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as server:
            server.bind(("127.0.0.1", 0))
            server.settimeout(5)

            def answer():
                data, client = server.recvfrom(2048)
                asked.append(data)
                server.sendto(reply, client)

            t = threading.Thread(target=answer, daemon=True)
            t.start()
            real, port = socket.socket.sendto, server.getsockname()[1]

            def unicast_only(sock, data, address):
                if address[0].startswith("127."):  # Keep the multicast search off the network
                    return real(sock, data, address)
                return len(data)

            sockets = type("LocalSocket", (socket.socket,), {"sendto": unicast_only})
            with (
                mock.patch.object(wd.socket, "socket", sockets),
                mock.patch.object(wd, "time", fast_clock(1)),
            ):
                got = wd.find_gateways("127.0.0.1", "127.0.0.1", port)
            t.join(5)
        self.assertEqual(got, {"127.0.0.1": "http://127.0.0.1:5431/rootDesc.xml"})
        self.assertTrue(asked[0].startswith(b"M-SEARCH * HTTP/1.1\r\n"))
        self.assertIn(b"InternetGatewayDevice:1", asked[0])

    def test_malformed_descriptions_are_ignored(self):
        self.assertEqual(wd.RouterInfo("192.168.50.1", "http://[bad/d.xml").services, {})
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            listener.listen(1)

            def garbage():
                conn, _ = listener.accept()
                with conn:
                    conn.recv(4096)
                    conn.sendall(b"garbage\r\n\r\n")

            threading.Thread(target=garbage, daemon=True).start()
            url = f"http://127.0.0.1:{listener.getsockname()[1]}/d.xml"
            info = wd.RouterInfo("127.0.0.1", url)
            self.assertEqual(info.services, {})
            # The same reply to a question, from a router whose description was fine.
            info.services = {"urn:schemas-upnp-org:service:WANIPConnection:1": url}
            threading.Thread(target=garbage, daemon=True).start()
            self.assertEqual(info.ask("WANIPConnection", "GetStatusInfo"), {})

    def status(self, **services):
        info = wd.RouterInfo("192.168.50.1", "http://elsewhere.invalid/")

        def ask(service, action):
            says = services.get(service, {})
            key = "NewConnectionStatus" if action == "GetStatusInfo" else "NewExternalIPAddress"
            return {key: says[key]} if key in says else {}

        with mock.patch.object(info, "ask", ask):
            return info.status()

    def test_the_connected_service_speaks_for_the_router(self):
        up = {"NewConnectionStatus": "Connected", "NewExternalIPAddress": "198.51.100.4"}
        unused = {"NewConnectionStatus": "Unconfigured", "NewExternalIPAddress": "0.0.0.0"}
        self.assertEqual(self.status(WANIPConnection=up, WANPPPConnection=unused), up)
        self.assertEqual(self.status(WANIPConnection=unused, WANPPPConnection=up), up)
        self.assertEqual(self.status(WANIPConnection=unused), unused)
        only_address = {"NewExternalIPAddress": "192.168.86.40"}
        self.assertEqual(self.status(WANIPConnection=only_address), only_address)


L2_METRICS = (
    "{} Df symptomsd[766:6e0ba19] [com.apple.symptomsd:rnf] L2 Metrics on {}: rssi: {} [-1,-1] ->"
    " -55, snr: 35 (cca [wake/total] self/other/intf): [3,3]/[11,12]/[5,5]/21"
    " (txFrames/txReTx/txFail): 295/44/0 -> (was/is) 0/0, txRate: 1200.0, rxRate: 1080.0,"
    " rssiEMA: -54.8, snrEMA: 34.7, txRateEMA: 1192.6, rxRateEMA: 1200.0, isPrimary: 1,"
    " radio: 802.11ax"
)
LQM = (
    "{} Df airportd[1:2] LQM: rssi=-51dBm per_ant_rssi=(-52dBm) snr=35 cca=23.0% txRate=960.7Mbps"
    " txFrames=800 txFail=80 txRetrans=8 txFallbackRate=576.5Mbps channel = 149 BW = 80"
)


def stamp(epoch):
    return wd.dt.datetime.fromtimestamp(epoch).strftime("%Y-%m-%d %H:%M:%S") + ".697"


class SystemLog(unittest.TestCase):
    """The parts that read macOS's log, with `log show` replaced by canned lines."""

    def setUp(self):
        self.session = temporary_session(self)
        self.ranges = []  # What was asked of the log: (start, end) epochs
        self.predicates = []

    def read(self, name):
        return pathlib.Path(self.session.path(name)).read_text()

    def log(self, lines, cut_off=()):
        """A run() that prints the lines inside the asked range. Pieces in cut_off time out."""

        def show(cmd, timeout=15, **_):
            self.assertEqual(cmd[:2], ["/usr/bin/log", "show"])
            asked = {k: cmd[cmd.index(k) + 1] for k in ("--start", "--end", "--predicate")}
            lo, hi = asked["--start"], asked["--end"]
            epochs = [wd.dt.datetime.fromisoformat(t).timestamp() for t in (lo, hi)]
            piece = len(self.ranges)
            self.ranges.append(tuple(epochs))
            self.predicates.append(asked["--predicate"])
            text = "Timestamp               Ty Process[PID:TID]\n"
            text += "".join(x + "\n" for x in lines if lo <= x[:19] < hi)
            if piece in cut_off:
                return 124, text + f"\n[stopped after {timeout}s]"
            return 0, text

        return mock.patch.object(wd, "run", show)

    def test_current_link_reports(self):
        line = L2_METRICS.format(stamp(0), "en0", -55)
        s = wd.lqm_summary(wd.parse_lqm(line + "\nnoise\n", "en0"))
        self.assertEqual((s["samples"], s["rssi"], s["send_rate"]), (1, -55, 1200.0))
        self.assertEqual((s["retried_pct"], s["failed_pct"]), (14.9, 0.0))
        self.assertEqual((s["channel_busy_pct"], s["channels"]), (21, []))
        self.assertEqual(wd.parse_lqm(L2_METRICS.format(stamp(0), "en7", -55), "en0"), [])
        self.assertEqual(wd.parse_lqm(L2_METRICS.format(stamp(0), "en0", 0), "en0"), [])

    def test_two_sources_are_not_counted_twice(self):
        both = L2_METRICS.format(stamp(0), "en0", -55) + "\n" + LQM.format(stamp(0))
        s = wd.lqm_summary(wd.parse_lqm(both, "en0"))
        self.assertEqual((s["samples"], s["rssi"]), (1, -55))

    def test_history(self):
        now = self.session.started
        lines = [L2_METRICS.format(stamp(now - 5 * 3600 + i), "en0", -55) for i in range(3)]
        lines.append(LQM.format(stamp(now - 3600)))
        lines.append(f"{stamp(now - 1800)} Df configd[1:2] en0 link ACTIVE")
        with self.log(lines):
            wd.save_history(self.session)
        signal, _, joins = self.read("history.tsv").partition("\n# Joins, drops and addresses\n")
        rows = [row.split("\t") for row in signal.splitlines()[1:] if row]
        self.assertEqual({float(row[1]) for row in rows}, {-55}, signal)
        self.assertIn("link ACTIVE", joins)
        self.assertEqual(len(joins.splitlines()), 1, "link reports belong in the table")
        self.assertIn("L2 Metrics on", self.predicates[0])
        self.assertEqual(min(self.ranges)[0], int(now) - 12 * 3600)
        self.assertEqual(max(self.ranges)[1], int(now))

    def test_history_says_when_it_is_incomplete(self):
        with self.log([], cut_off=(0,)):
            wd.save_history(self.session)
        self.assertIn("could not be read", self.read("history.tsv"))

    def test_harvest(self):
        now = self.session.started = wd.time.time() - 100
        result = {"window": [now + 10, now + 60]}
        inside, before = stamp(now + 30), stamp(now - 5)
        stall = "{} E  kernel[0:1] () Datapath timeout on AC BE"
        stuck = "{} Df nesessionmanager[1:2] session in state reasserting"
        lines = [stall.format(before), stuck.format(before)]
        lines.append(L2_METRICS.format(before, "en0", -80))
        lines += [stall.format(inside), stuck.format(inside), stuck.format(inside)]
        lines.append(L2_METRICS.format(inside, "en0", -55))
        lines.append(
            f"{inside} Df kernel[0:1] () LQM-WiFi: BE : Count: 9 avgLatencyMs:5 maxLatencyMs:90"
        )
        with self.log(lines):
            wd.harvest_logs(self.session, result)
        self.assertEqual(result["stalls_logged"], 1)
        self.assertEqual(result["vpn_stuck_messages"], 2)
        self.assertEqual(result["send_delays"], {"typical_ms": 5, "max_ms": 90})
        self.assertEqual(
            (result["link_report"]["samples"], result["link_report"]["rssi"]), (1, -55)
        )
        self.assertFalse(result.get("log_incomplete"))
        self.assertEqual(self.read("events.txt").count("Datapath timeout"), 2)
        with wd.gzip.open(self.session.path("system-log.txt.gz"), "rt") as f:
            self.assertEqual(f.read().count("reasserting"), 3)

    def test_long_runs_are_read_in_pieces(self):
        now = wd.time.time()
        self.session.started = now - 6 * 3600
        lines = [f"{stamp(now - h * 3600)} E  kernel[0:1] () Datapath timeout" for h in (5, 3, 1)]
        for cut_off in ((), (1,)):
            self.ranges.clear()
            result = {"window": [self.session.started, now]}
            with self.log(lines, cut_off):
                wd.harvest_logs(self.session, result)
            asked = sorted(self.ranges)
            self.assertEqual(asked[0][0], int(self.session.started - 60))
            self.assertGreaterEqual(asked[-1][1], int(now))
            for (_, end), (start, _) in zip(asked, asked[1:]):
                self.assertEqual(end, start, "the pieces must not leave a hole")
            self.assertLessEqual(max(b - a for a, b in asked), 7201)
            self.assertEqual(result["stalls_logged"], 3)
            self.assertEqual(bool(result.get("log_incomplete")), bool(cut_off))
            events = self.read("events.txt").splitlines()
            self.assertEqual(events, sorted(events))

    def test_captured_address_traffic_is_decoded(self):
        pcap = pathlib.Path(self.session.path("raw", "addressing.pcap"))
        for size, decoded in ((24, False), (100, True)):  # 24 bytes is a file with no packets
            pcap.write_bytes(bytes(size))
            answers = {"/usr/bin/log": "", "/usr/sbin/tcpdump": "ARP, Request who-has"}
            with mock.patch.object(wd, "run", fake_run(answers)):
                wd.harvest_logs(self.session, {"window": [0, 1]})
            text = pathlib.Path(self.session.path("raw", "addressing.txt"))
            self.assertEqual(text.exists(), decoded)

    def test_nearby_scan_and_snapshot_are_saved(self):
        text = "Other Local Wi-Fi Networks:\n    name:\n      Channel: 6 (2GHz, 20MHz)\n"
        result = {}
        with mock.patch.object(wd, "run", fake_run({"system_profiler": text})):
            wd.scan_nearby(self.session, result)
        self.assertEqual(result, {"nearby_channels": [6]})
        self.assertEqual(self.read("raw/wifi-nearby.txt"), text)

        for root in (False, True):
            self.session.root = root
            with (
                mock.patch.object(wd, "run", fake_run({"": (3, "output")})) as run,
                wd.futures.ThreadPoolExecutor(4) as pool,
            ):
                for job in wd.take_snapshot(self.session, pool):
                    job.result()
            self.assertEqual(any("sudo" in line for line in run.lines), root)
        summary = "$ /usr/sbin/ipconfig getsummary en0\n[exit 3]\noutput"
        self.assertEqual(self.read("raw/wifi-summary.txt"), summary)

    def test_watching_the_connection(self):
        states = [state(), state(), state(router="", router_mac="")]

        def net_state(iface):
            if len(states) == 1:
                self.session.stop.set()
            return states.pop(0)

        with (
            mock.patch.object(wd, "net_state", net_state),
            mock.patch.object(self.session.stop, "wait"),
        ):
            self.session._watch_state()
        self.assertEqual(
            [change[1:] for change in self.session.changes],
            [("router", "192.168.50.1", ""), ("router_mac", "bb:bb:bb:bb:bb:bb", "")],
        )
        last = self.read("timeline.tsv").splitlines()[-2].split("\t")
        self.assertEqual(last[2:], ["router", "-"])


# Stands in for tcpdump, with a socket for the traffic: it writes all that comes to its output,
# and sends it back to say so. Like tcpdump it stops at SIGINT, even one that the shell which
# started it ignores.
CAPTURE = """
import os, signal, socket, sys
signal.signal(signal.SIGINT, lambda *_: os._exit(0))
traffic = socket.socket(fileno=int(sys.argv[1]))
while data := traffic.recv(100):
    os.write(1, data)
    traffic.sendall(data)
"""


class Recorders(unittest.TestCase):
    """The helpers that run beside the measurement, and what Ctrl-C does to them."""

    def test_recorders_outlive_ctrl_c_and_stop_with_the_session(self):
        reading = {"rssi": -50, "noise": -90, "rate": 1200, "channel": 100, "width": 3, "band": 2}
        started = {}

        def popen(argv, **options):
            started[argv[0]] = options
            lines = ["not json\n", json.dumps(reading) + "\n"]
            return mock.Mock(stdin=None, stdout=iter(lines))

        session = temporary_session(self)
        with (
            mock.patch.object(wd.subprocess, "Popen", popen),
            mock.patch.object(wd, "net_state", lambda _: state()),
        ):
            session.start()
            session.threads[1].join(5)
            session.close()
        self.assertEqual(sorted(started), ["/usr/bin/caffeinate", "/usr/bin/osascript"])
        for name, options in started.items():
            self.assertTrue(options.get("start_new_session"), name)
        self.assertEqual(len(session.procs), 2)
        for p in session.procs:
            p.terminate.assert_called_once()
            p.wait.assert_called_once()
        self.assertFalse(any(t.is_alive() for t in session.threads))
        self.assertEqual([r["band"] for _, r in session.radio], ["5 GHz"])
        self.assertEqual(session.radio[0][1]["width"], 80)

    def test_root_helper_is_told_to_stop(self):
        session, helper = temporary_session(self), mock.Mock()
        session.procs.append(helper)
        session.close()
        helper.stdin.close.assert_called_once()  # Not signalled: it belongs to root
        helper.terminate.assert_not_called()

    def test_capture_outlives_signals_and_stops_with_the_session(self):
        # The helper runs without sudo, in a group of its own that gets the signals which sudo
        # passes on: from Ctrl-C, a closed terminal window, Ctrl-\ and kill.
        for number in (signal.SIGINT, signal.SIGHUP, signal.SIGQUIT, signal.SIGTERM):
            with self.subTest(signal=number.name):
                self.capture_across(number)

    def capture_across(self, number):
        session, popen = temporary_session(self), wd.subprocess.Popen
        near, far = socket.socketpair()
        self.addCleanup(near.close)  # Ends a capture that is still there
        near.settimeout(10)

        def without_sudo(argv, **options):
            self.assertEqual(argv[:2], ["/usr/bin/sudo", "-n"])
            # sudo looks for the password that was typed on the terminal of this session.
            self.assertNotIn("start_new_session", options)
            capture = shlex.join([sys.executable, "-c", CAPTURE, str(far.fileno())])
            argv = [arg.replace("/usr/sbin/tcpdump", capture) for arg in argv[2:]]
            return popen(argv, start_new_session=True, pass_fds=[far.fileno()], **options)

        def captured(packet):
            with contextlib.suppress(OSError):
                near.sendall(packet)
                return near.recv(100)
            return b""

        with far, mock.patch.object(wd.subprocess, "Popen", without_sudo):
            session._start_capture()
        self.addCleanup(session.close)
        self.assertEqual(captured(b"before,"), b"before,")
        wd.os.killpg(session.procs[0].pid, number)
        self.assertEqual(captured(b"after"), b"after", "the capture ended at the signal")
        session.close()
        self.assertEqual(near.recv(100), b"", "the capture is still there")
        pcap = pathlib.Path(session.path("raw", "addressing.pcap"))
        self.assertEqual(pcap.read_bytes(), b"before,after")

    def test_ctrl_c_spares_only_detached_commands(self):
        # In a session of its own, so the interrupt cannot reach the test runner.
        code = f"""
import importlib.machinery, importlib.util, os, signal, sys, threading, time
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("wifi_debug", {str(SCRIPT)!r})
wd = importlib.util.module_from_spec(importlib.util.spec_from_loader("wifi_debug", loader))
loader.exec_module(wd)
signal.signal(signal.SIGINT, lambda *_: None)
for name, options in (("detached", dict(detached=True)), ("default", dict())):
    ready, got = os.path.join(sys.argv[1], name), []
    os.mkfifo(ready + ".end")
    end = os.open(ready + ".end", os.O_RDWR)
    # The command ends when a line comes through the pipe, so it is running at the interrupt.
    argv = ["/bin/sh", "-c", 'echo > "$0"; exec head -n 1 "$0.end"', ready]
    t = threading.Thread(target=lambda: got.append(wd.run(argv, **options)[0]))
    t.start()
    while t.is_alive() and not os.path.exists(ready):
        time.sleep(0.01)
    os.killpg(0, signal.SIGINT)
    os.write(end, b"\\n")
    t.join()
    print(name, got)
"""
        with tempfile.TemporaryDirectory() as folder:
            p = wd.subprocess.run(
                [sys.executable, "-c", code, folder],
                start_new_session=True,
                capture_output=True,
                text=True,
                timeout=30,
            )
        self.assertEqual(p.stdout.split("\n")[:2], ["detached [0]", "default [-2]"], p.stderr)


class Measuring(unittest.TestCase):
    """measure() with every probe replaced, to check how it puts the answers together."""

    def measure(self, argv, sleep=lambda _: None, **patches):
        rows = []

        def record(value):
            at = wd.time.time()
            rows.append((at, "router", value))
            while wd.time.time() <= at:  # Windows end at the next look at the clock
                pass

        class FakePinger:
            def __init__(self, targets, *_):
                pass

            def start(self):
                record(1.0)

            def finish(self):
                record(2.0)
                return rows

        naps = []

        def nap(seconds):
            naps.append(seconds)
            if len(naps) == 1:
                record(5.0)
                sleep(seconds)

        def router_speed(_):
            record(50.0)
            return {"mbps": 100, "steps": []}

        ok = {"ok": True, "raw": ""}
        fakes = dict(
            net_state=lambda _: state(),
            is_hotspot=lambda *_: False,
            vpn_name=lambda _: "",
            Pinger=FakePinger,
            router_speed=router_speed,
            say=mock.Mock(),
            system_nameservers=lambda: [],
            take_snapshot=lambda *_: [],
        )
        for name in ("check_system_dns", "check_public_ip", "check_web", "check_mtu", "check_dns"):
            fakes[name] = lambda *_: ok
        for name in ("check_ipv6", "check_natpmp", "check_tcp", "check_neighbors", "read_lease"):
            fakes[name] = lambda *_: {}
        fakes.update(check_trace=lambda _: [], find_gateways=lambda *_: {})
        session = mock.Mock(iface="en0", radio=[], changes=[], root=False)
        with (
            mock.patch.multiple(wd, **{**fakes, **patches}),
            mock.patch.object(wd.time, "sleep", nap),
        ):
            return wd.measure(session, wd.parse_args(argv), 0)

    def test_idle_and_busy_times_come_from_their_own_windows(self):
        router = self.measure([])["pings"]["router"]
        self.assertEqual((router["idle"]["sent"], router["idle"]["p50"]), (1, 5.0))
        self.assertEqual((router["busy"]["sent"], router["busy"]["p50"]), (1, 50.0))

    def test_ctrl_c_ends_only_a_long_watch_early(self):
        interrupt = mock.Mock(side_effect=KeyboardInterrupt)
        with self.assertRaises(KeyboardInterrupt):
            self.measure([], interrupt)
        result = self.measure(["--minutes", "1"], interrupt)
        self.assertEqual(result["router_speed"]["mbps"], 100)

    def test_internet_speed_runs_with_or_without_a_router(self):
        speed = {"up_mbps": 1.0, "down_mbps": 2.0}
        for where in (state(), state(router="", ip="")):
            patches = {"net_state": lambda _, where=where: where, "internet_speed": lambda: speed}
            result = self.measure(["--internet-speed"], **patches)
            self.assertEqual(result["internet_speed"], speed)
        self.assertNotIn("internet_speed", self.measure([]))


class CommandLine(unittest.TestCase):
    def test_other_systems_are_refused(self):
        with (
            mock.patch.object(wd.sys, "platform", "linux"),
            mock.patch.object(wd, "Session", side_effect=AssertionError("started measuring")),
            mock.patch.object(sys, "stderr") as err,
        ):
            self.assertEqual(wd.main([]), 1)
        self.assertIn("macOS-only", "".join(call.args[0] for call in err.write.call_args_list))

    def test_serve_hangs_up_on_strangers(self):
        port, _ = start_serving(self)
        with (
            mock.patch.object(wd, "PEER_SECONDS", 0.2),
            mock.patch.object(wd, "is_private", return_value=False) as asked,
            socket.create_connection(("127.0.0.1", port), timeout=5) as conn,
        ):
            try:
                conn.sendall(b"D")
                got = conn.recv(1)
            except ConnectionError:
                got = b""
            asked.assert_called_with("127.0.0.1")
        self.assertEqual(got, b"")

    def test_serve_reports_only_tests_that_happened(self):
        with mock.patch.object(wd, "PEER_SECONDS", 0.05):
            port, said = start_serving(self)
            for mode in (b"", b"x", b"D"):  # One at a time, so the last one ends the wait
                with socket.create_connection(("127.0.0.1", port), timeout=5) as conn:
                    conn.sendall(mode)
                    conn.shutdown(socket.SHUT_WR)
                    while conn.recv(1 << 17):
                        pass
            give_up = wd.time.monotonic() + 5
            while "tested" not in said[-1] and wd.time.monotonic() < give_up:
                wd.time.sleep(0.01)
        tested = [text.split(" ", 1)[1] for text in said if "tested" in text]
        self.assertEqual(tested, ["tested download with 127.0.0.1"])

    def test_serve_explains_a_busy_port(self):
        with socket.socket() as other, mock.patch.object(sys, "stderr", io.StringIO()) as err:
            other.bind(("127.0.0.1", 0))
            other.listen(1)
            port = other.getsockname()[1]
            got = []  # In a thread, because serve() does not return once it has a port
            t = threading.Thread(
                target=lambda: got.append(wd.serve(port, "127.0.0.1")), daemon=True
            )
            t.start()
            t.join(5)
            self.assertEqual(got, [1])
        self.assertEqual(
            err.getvalue(), f"Port {port} is busy; is wifi-debug serve already running?\n"
        )

    def test_serve_command_listens_for_other_computers(self):
        with (
            mock.patch.object(wd.socket, "socket") as make,
            mock.patch.object(sys, "stderr", io.StringIO()) as err,
        ):
            listener = make.return_value.__enter__.return_value
            listener.bind.side_effect = PermissionError(wd.errno.EACCES, "x")
            self.assertEqual(wd.main(["serve"]), 1)
        listener.bind.assert_called_once_with(("", wd.PEER_PORT))
        self.assertIn(wd.os.strerror(wd.errno.EACCES), err.getvalue())

    def test_measurements_survive_a_failing_report(self):
        with tempfile.TemporaryDirectory() as folder:
            session = mock.Mock(iface="en0", started=0.0, dir=folder)
            session.write = lambda name, text: (pathlib.Path(folder) / name).write_text(text)
            for step in ("conclude", "connection_details", "analyze"):
                with (
                    mock.patch.object(wd, step, side_effect=ValueError("odd value")),
                    self.assertRaises(ValueError),
                ):
                    wd.write_report(session, measured(mtu=1492))
                saved = pathlib.Path(folder) / "results.json"
                self.assertEqual(json.loads(saved.read_text())["mtu"], 1492)
                saved.unlink()
            wd.write_report(session, measured(mtu=1492))
            self.assertIn("Everything works", json.loads(saved.read_text())["conclusion"])


if __name__ == "__main__":
    unittest.main()
