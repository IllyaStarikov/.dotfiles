"""Checks for src/scripts/wifi-debug, run by wifi_debug_test.zsh.

Everything here is synthetic or on 127.0.0.1: no Wi-Fi, root or internet needed.
"""

import contextlib
import http.server
import importlib.machinery
import importlib.util
import json
import pathlib
import socket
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
        s = wd.lqm_summary(wd.parse_lqm(line + "\nnoise\n"))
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
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as server:
            server.bind(("127.0.0.1", 0))

            def answer(rcode):
                query, client = server.recvfrom(512)
                server.sendto(b"??" + query[2:], client)  # A stray reply must be ignored
                server.sendto(query[:2] + bytes([0x81, 0x80 | rcode]) + query[4:], client)

            for rcode, ok in ((0, True), (3, True), (2, False)):
                threading.Thread(target=answer, args=(rcode,), daemon=True).start()
                got = wd.dns_query("127.0.0.1", "a.example.com", port=server.getsockname()[1])
                self.assertEqual((got["ok"], got["rcode"]), (ok, rcode))
            got = wd.dns_query("127.0.0.1", "a.example.com", 0.1, server.getsockname()[1])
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

        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Router) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            url = f"http://127.0.0.1:{server.server_port}/d.xml"
            info = wd.RouterInfo("127.0.0.1", url)
            self.assertEqual(list(info.services), [kind], "must not follow links off the router")
            self.assertEqual(info.status()["NewConnectionStatus"], "Connected")
            self.assertIsNone(info.traffic())
            self.assertEqual(wd.RouterInfo("192.0.2.1", url).services, {})
            server.shutdown()

    def test_peer_speed(self):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        with mock.patch.object(wd, "PEER_SECONDS", 0.3), mock.patch.object(wd, "say"):
            threading.Thread(target=wd.serve, args=(port,), daemon=True).start()
            result = {"error": "not started"}
            for _ in range(50):
                result = wd.peer_speed("127.0.0.1", port, 0.3)
                if "error" not in result:
                    break
                wd.time.sleep(0.05)
        self.assertGreater(result.get("up_mbps", 0), 1, json.dumps(result))
        self.assertGreater(result.get("down_mbps", 0), 1, json.dumps(result))


class Safety(unittest.TestCase):
    def test_lan_only_never_targets_the_internet(self):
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
            contextlib.ExitStack() as stack,
        ):
            for name in blocked:
                stack.enter_context(mock.patch.object(wd, name, fail))
            session = mock.Mock(iface="en0", radio=[], changes=[], root=False)
            wd.measure(session, opts, 0)
        self.assertTrue(seen)
        self.assertTrue(all(wd.is_private(ip) for ip in seen), seen)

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

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Router)
        threading.Thread(target=server.serve_forever, daemon=True).start()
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


if __name__ == "__main__":
    unittest.main()
