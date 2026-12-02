import copy
import gzip
import json
import logging
import os
import socket
import sqlite3
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, closing, contextmanager
from http.client import HTTPResponse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch

from server import web_app
from server.ai.web_policy import load_settings

ROOT = Path(__file__).resolve().parents[2]
FAKE_KEY = "only-a-fake-upstream-key"
SESSION = "0123456789abcdef"
INTENT = "invitation"
CLUE = "invitation_note"


def request_body(selected=INTENT):
    return {
        "npc": {"name": "林照晚", "role": "旧书修复师", "hidden": "PRIVATE_NPC_FIELD"},
        "input_text": "邀请上写了什么？",
        "topic_id": selected,
        "allowed_intents": ["clarify", INTENT],
        "allowed_clue_ids": [CLUE],
        "allowed_branch_ids": [],
        "allowed_effects": {
            "clarify": {"clue_ids": [], "branch_id": ""},
            INTENT: {"clue_ids": [CLUE], "branch_id": ""},
        },
        "known_memories": [
            {"audience": "npc", "kind": "clue", "text": "PRIVATE_MEMORY"},
            {"audience": "both", "kind": "statement", "text": "我们谈过邀请。"},
        ],
    }


def gameplay_body(mode, extra_intent=None, clue_ids=(), **fields):
    effects = {"clarify": {"clue_ids": [], "branch_id": ""}}
    if extra_intent is not None:
        effects[extra_intent] = {"clue_ids": list(clue_ids), "branch_id": ""}
    return {"dialogue_mode": mode, "npc": {"name": "林照晚", "role": "旧书修复师"},
            "input_text": "想和你聊聊。", "topic_id": "", "allowed_effects": effects,
            "allowed_intents": list(effects), "allowed_branch_ids": [], "allowed_clue_ids": list(clue_ids),
            **fields}


@contextmanager
def running(server):
    thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{server.server_port}"
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


def exchange(url, data=None, headers=None, method=None):
    encoded = json.dumps(data, ensure_ascii=True).encode("utf-8") if data is not None else None
    req = urllib.request.Request(url, data=encoded, headers=headers or {}, method=method)
    try:
        response = urllib.request.urlopen(req, timeout=4)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        return response.status, response.headers, response.read()


class FixtureTestCase(unittest.TestCase):
    def setUp(self):
        self.contexts = ExitStack()
        self.addCleanup(self.contexts.close)


class WebGatewayTests(FixtureTestCase):
    def setUp(self):
        super().setUp()
        activity = self.contexts.enter_context(tempfile.TemporaryDirectory())
        self.root = Path(activity)
        self.web = self.root / "site"
        self.web.mkdir()
        (self.web / "index.html").write_text("<html>game</html>", encoding="utf-8")
        (self.web / "index.wasm").write_bytes(b"wasm")
        (self.web / ".env").write_text("PRIVATE_STATIC_FILE", encoding="utf-8")
        (self.web / "private.json").write_text("PRIVATE_STATIC_FILE", encoding="utf-8")
        self.calls = []
        self.refuse_thinking = False
        self.drip = False
        self.classification = INTENT
        self.bad_evidence = False
        self.review_approved = True
        self.review_delay = 0
        self.generate_delay = 0
        self.generate_http_status = 200
        self.probe_delay = 0
        self.probe_http_status = 200
        self.completion_tokens = 50
        self.followup_non_json = False
        self.followup_content = None
        self.followup_body_stall = 0
        self.redirect = False
        self.reply = "她确实留了一句手写的话。"
        self.item_id = None
        self.gameplay_evidence = []
        self.base = self.contexts.enter_context(running(ThreadingHTTPServer(("127.0.0.1", 0), self.fake_model())))
        self.environment = {
            "DEEPSEEK_API_KEY": FAKE_KEY,
            "DEEPSEEK_BASE_URL": self.base + "/v1",
            "DEEPSEEK_MODEL": "deepseek-v4.1-flash",
        }
        self.settings = load_settings()
        self.env = self.contexts.enter_context(patch.dict(os.environ, self.environment, clear=False))

    def fake_model(self):
        test = self

        class Model(BaseHTTPRequestHandler):
            def log_message(self, *_args):
                pass

            def do_POST(self):
                payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                test.calls.append((self.path, self.headers["Authorization"], payload))
                if len(payload["messages"]) == 1:
                    time.sleep(test.probe_delay)
                    if test.probe_http_status != 200:
                        self.send_json(test.probe_http_status, {"error": {"message": "credential " + FAKE_KEY}})
                    else:
                        self.send_json(200, {"choices": [{"message": {"role": "assistant", "content": "1"}}]})
                    return
                context = json.loads(payload["messages"][1]["content"])
                if test.redirect:
                    self.send_response(307)
                    self.send_header("Location", "/elsewhere")
                    self.end_headers()
                    return
                if test.refuse_thinking and "thinking" in payload:
                    self.send_json(400, {"error": {"param": "thinking", "code": "unsupported_parameter",
                                                  "message": "thinking is not supported: " + FAKE_KEY}}, drip=test.drip)
                    return
                if "reply_schema" in context:
                    time.sleep(test.generate_delay)
                    if test.followup_body_stall:
                        self.send_response(200)
                        self.send_header("Content-Length", "180")
                        self.end_headers()
                        try:
                            self.wfile.write(b"{")
                            self.wfile.flush()
                            time.sleep(test.followup_body_stall)
                        except OSError:
                            pass
                        return
                    if test.followup_non_json:
                        raw = b"not a JSON response"
                        self.send_response(200)
                        self.send_header("Content-Length", str(len(raw)))
                        self.end_headers()
                        try:
                            self.wfile.write(raw)
                        except OSError:
                            pass
                        return
                    if test.generate_http_status != 200:
                        self.send_json(test.generate_http_status, {
                            "error": {"code": "invalid_request_error", "type": "authentication_error",
                                      "message": "sensitive " + FAKE_KEY}})
                        return
                    value = {"intent": test.classification, "reply_text": test.reply}
                    content = (json.dumps(value, ensure_ascii=True) if test.followup_content is None
                               else test.followup_content)
                    self.send_json(200, {"choices": [{"finish_reason": "stop", "message": {"content": content}}],
                        "usage": {"prompt_tokens": 83, "completion_tokens": 20}})
                    return
                if "candidate" in context:
                    time.sleep(test.review_delay)
                    value = {"approved": test.review_approved, "evidence_ids": context["candidate"]["evidence_ids"],
                             "contradictions": [], "unsupported_claims": []}
                elif "question_topics" in context:
                    time.sleep(test.generate_delay)
                    if test.generate_http_status != 200:
                        self.send_json(test.generate_http_status, {"error": {"message": "provider error " + FAKE_KEY}})
                        return
                    intent = context["selected_topic"]
                    ids = ["forged"] if test.bad_evidence else ["topic:" + intent] if intent != "clarify" else []
                    if "dialogue_mode" in context:
                        ids = test.gameplay_evidence
                    value = {"intent": intent, "reply_text": test.reply, "mood": "neutral", "evidence_ids": ids}
                    if test.item_id is not None:
                        value["item_id"] = test.item_id
                else:
                    value = {"intent": test.classification}
                self.send_json(200, {"choices": [{"finish_reason": "stop", "message": {
                    "role": "assistant", "content": json.dumps(value, ensure_ascii=False)}}],
                    "usage": {"completion_tokens": test.completion_tokens}},
                    drip=test.drip and "question_topics" in context and "candidate" not in context)

            def send_json(self, code, value, *, drip=False):
                data = json.dumps(value, ensure_ascii=False).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                try:
                    if drip:
                        for byte in data:
                            self.wfile.write(bytes([byte]))
                            self.wfile.flush()
                            time.sleep(0.035)
                    else:
                        self.wfile.write(data)
                except OSError:
                    pass

        return Model

    def start_app(self, **settings):
        server = web_app.create_server(
            ("127.0.0.1", 0), self.web, db_path=self.root / "quota.sqlite3",
            settings={**self.settings, **settings},
        )
        return self.contexts.enter_context(running(server))

    def post(self, base, body=None, session=SESSION, content_type="application/json"):
        code, headers, raw = exchange(base + "/api/dialogue", request_body() if body is None else body, {
            "X-Magic-Session-ID": session, "Content-Type": content_type,
        })
        return code, headers, json.loads(raw)

    def test_unavailable_port_preserves_the_socket_error(self):
        with socket.socket() as occupied:
            if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
                occupied.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            occupied.bind(("127.0.0.1", 0))
            occupied.listen()
            with self.assertRaises(OSError):
                with web_app.create_server(occupied.getsockname(), self.web,
                                           db_path=self.root / "quota.sqlite3", settings=self.settings):
                    pass

    def test_static_and_reviewed_dialogue_share_one_port(self):
        base = self.start_app()
        self.assertIn(b"game", exchange(base + "/")[2])
        self.assertEqual(exchange(base + "/index.wasm")[1].get_content_type(), "application/wasm")
        self.assertEqual(exchange(base + "/index.wasm", method="HEAD")[2], b"")
        for path in ("/.env", "/private.json", "/v1/dialogue", "/health", "/server/web_app.py",
                     "/%2e%2e/quota.sqlite3"):
            self.assertEqual(exchange(base + path)[0], 404, path)
        start = base + "/api/dialogue"
        self.assertEqual(exchange(start)[0], 405)
        self.assertEqual(exchange(base + "/v1/dialogue", request_body(), method="POST")[0], 404)
        code, headers, result = self.post(base)
        self.assertEqual((code, headers["X-Magic-Mode"]), (200, "online"))
        self.assertEqual((result["reply_text"], result["clue_ids"]), (self.reply, [CLUE]))
        self.assertEqual(len(self.calls), 2)
        for path, auth, body in self.calls:
            self.assertEqual((path, auth), ("/v1/chat/completions", "Bearer " + FAKE_KEY))
            self.assertEqual(body["model"], "deepseek-v4.1-flash")
            self.assertLessEqual(body["max_tokens"], 400)
            self.assertEqual(body["thinking"], {"type": "disabled"})
            self.assertEqual(body["response_format"], {"type": "json_object"})
            self.assertNotIn("PRIVATE_", body["messages"][1]["content"])
        self.assertAlmostEqual(self.calls[0][2]["temperature"], 0.6)

    def test_precompressed_static_asset_selects_encoding_and_wire_metadata(self):
        files = {"index.wasm": "application/wasm", "core.pck": "application/octet-stream",
                 "index.js": "text/javascript"}
        for name in files:
            (self.web / name).write_bytes(b"raw payload")
            (self.web / (name + ".br")).write_bytes(b"brotli wire")
            (self.web / (name + ".gz")).write_bytes(b"gzip wire")
        base = self.start_app()
        for name, media in files.items():
            with self.subTest(asset=name):
                url = base + "/" + name + "?asset=1"
                for header, encoding, wire in (
                    ("gzip, BR", "br", b"brotli wire"),
                    ("br;q=0.3, gzip;q=0.8", "gzip", b"gzip wire"),
                    ("br;q=0, gzip", "gzip", b"gzip wire"),
                    ("br;q=0, *;q=0.5", "gzip", b"gzip wire"),
                    ("identity;q=1, br;q=0.1", None, b"raw payload"),
                    ("identity", None, b"raw payload"),
                    ("", None, b"raw payload"),
                ):
                    with self.subTest(accept_encoding=header):
                        request = {"Accept-Encoding": header}
                        code, headers, body = exchange(url, headers=request)
                        self.assertEqual((code, body), (200, wire))
                        self.assertEqual(headers.get_content_type(), media)
                        self.assertEqual(headers.get("Content-Encoding"), encoding)
                        self.assertEqual(headers.get("Vary"), "Accept-Encoding")
                        self.assertEqual(headers.get("Content-Length"), str(len(wire)))
                        code, headers, body = exchange(url, headers=request, method="HEAD")
                        self.assertEqual((code, body), (200, b""))
                        self.assertEqual(headers.get_content_type(), media)
                        self.assertEqual(headers.get("Content-Encoding"), encoding)
                        self.assertEqual(headers.get("Vary"), "Accept-Encoding")
                        self.assertEqual(headers.get("Content-Length"), str(len(wire)))
                self.assertEqual(exchange(base + "/" + name + ".br")[0], 404)
                self.assertEqual(exchange(base + "/" + name + ".gz")[0], 404)

    def test_stable_static_paths_revalidate_and_return_updated_content(self):
        (self.web / "build-info.json").write_text("{}", encoding="utf-8")
        (self.web / "index.js").write_bytes(b"application")
        base = self.start_app()
        for name in ("", "index.html", "index.js", "index.wasm", "build-info.json"):
            with self.subTest(asset=name):
                code, headers, _ = exchange(base + "/" + name)
                self.assertEqual(code, 200)
                self.assertEqual(headers.get("Cache-Control"), "no-cache")
                tag = headers.get("ETag")
                self.assertIsNotNone(tag)
                for method in ("GET", "HEAD"):
                    code, headers, body = exchange(base + "/" + name,
                                                   headers={"If-None-Match": tag}, method=method)
                    self.assertEqual((code, body), (304, b""))
                    self.assertEqual(headers.get("Cache-Control"), "no-cache")
                    self.assertEqual(headers.get("ETag"), tag)

        _, headers, old_body = exchange(base + "/index.html")
        self.assertIsNotNone(headers.get("ETag"))
        path = self.web / "index.html"
        before = path.stat()
        current_body = old_body.replace(b"game", b"play")
        path.write_bytes(current_body)
        os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns + 1_000_000_000))
        code, current_headers, body = exchange(base + "/index.html", headers={"If-None-Match": headers["ETag"]})
        self.assertEqual((code, body), (200, current_body))
        self.assertNotEqual(current_headers.get("ETag"), headers["ETag"])

    def test_content_addressed_assets_cache_immutable_and_validate_by_encoding(self):
        wasm = "index-0123456789abcdef1234.wasm"
        assets = (wasm, *(f"{pack}-0123456789abcdef1234.pck" for pack in ("core", "world", "oracle", "music")),
                  f"opening-music-{'a' * 64}.bin")
        for name in assets:
            (self.web / name).write_bytes(b"payload")
        (self.web / (wasm + ".br")).write_bytes(b"brotli wire")
        (self.web / (wasm + ".gz")).write_bytes(b"gzip wire")
        base = self.start_app()
        immutable = "public, max-age=31536000, immutable"
        for name in assets:
            with self.subTest(asset=name):
                code, headers, _ = exchange(base + "/" + name, method="HEAD")
                self.assertEqual(code, 200)
                self.assertEqual(headers.get("Cache-Control"), immutable)
                self.assertIsNotNone(headers.get("ETag"))

        tags = {}
        for encoding in ("identity", "br", "gzip"):
            request = {"Accept-Encoding": encoding}
            code, headers, _ = exchange(base + "/" + wasm, headers=request)
            self.assertEqual(code, 200)
            tag = headers.get("ETag")
            self.assertIsNotNone(tag)
            tags[encoding] = tag
            request["If-None-Match"] = '"unrelated,tag", ' + tag.removeprefix("W/")
            code, headers, body = exchange(base + "/" + wasm, headers=request)
            self.assertEqual((code, body), (304, b""))
            self.assertEqual(headers.get("Cache-Control"), immutable)
            self.assertEqual(headers.get("ETag"), tag)
            self.assertEqual(headers.get("Vary"), "Accept-Encoding")
        self.assertEqual(len(set(tags.values())), 3)
        code, headers, body = exchange(base + "/" + wasm, headers={
            "Accept-Encoding": "gzip", "If-None-Match": tags["br"],
        })
        self.assertEqual((code, body, headers.get("ETag")), (200, b"gzip wire", tags["gzip"]))
        self.assertEqual(exchange(base + "/" + wasm, headers={"If-None-Match": "*"})[0], 304)

    def test_precompressed_static_asset_falls_back_when_a_sidecar_is_missing(self):
        (self.web / "index.wasm.gz").write_bytes(b"gzip wire")
        base = self.start_app()
        url = base + "/index.wasm"
        code, body_headers, body = exchange(url, headers={"Accept-Encoding": "br, gzip"})
        self.assertEqual((code, body_headers.get("Content-Encoding"), body), (200, "gzip", b"gzip wire"))
        code, body_headers, body = exchange(url, headers={"Accept-Encoding": "br"})
        self.assertEqual((code, body_headers.get("Content-Encoding"), body), (200, None, b"wasm"))
        self.assertEqual(body_headers.get("Vary"), "Accept-Encoding")
        code, body_headers, _ = exchange(url, headers={"Accept-Encoding": "identity;q=0, *;q=0"})
        self.assertEqual(code, 406)
        self.assertEqual(body_headers.get("Vary"), "Accept-Encoding")

    def test_precompressed_asset_survives_client_pause_longer_than_dialogue_deadline(self):
        wire = b"z" * (8 * 1024 * 1024)
        (self.web / "index.wasm.br").write_bytes(wire)
        base = self.start_app(timeout_seconds=0.2)
        port = int(base.rsplit(":", 1)[1])
        with socket.socket() as client:
            client.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 32768)
            client.settimeout(4)
            client.connect(("127.0.0.1", port))
            client.sendall(b"GET /index.wasm HTTP/1.0\r\nAccept-Encoding: br\r\n\r\n")
            with HTTPResponse(client) as response:
                response.begin()
                self.assertEqual(response.getheader("Content-Encoding"), "br")
                time.sleep(0.5)
                self.assertEqual(response.read(), wire)

    def test_each_missing_variable_disables_ai_and_keeps_static_available(self):
        for missing in (*self.environment, "all"):
            with self.subTest(missing=missing), patch.dict(os.environ, {
                key: value for key, value in self.environment.items() if key != missing and missing != "all"
            }, clear=True):
                os.environ["MS_API_TOKEN"] = "unused-fake-modelscope-token"
                base = self.start_app()
                self.assertEqual(exchange(base + "/")[0], 200)
                code, headers, result = self.post(base)
                self.assertEqual((code, headers["X-Magic-Mode"], result["error_code"]), (503, "offline", "AI_DISABLED"))
                self.assertEqual(result["reply_text"], "AI 未启用")
                self.assertEqual(result["clue_ids"], [])
        self.assertEqual(self.calls, [])

    def test_get_status_reports_missing_configuration_and_redacts_logs(self):
        with self.assertLogs("magicstore.web", logging.INFO) as captured:
            with patch.dict(os.environ, {"DEEPSEEK_API_KEY": " ", "DEEPSEEK_MODEL": ""}):
                base = self.start_app()
            status, headers, body = exchange(base + "/api/status?ignored=" + FAKE_KEY)
            dialogue_status, _, _ = self.post(base)
        self.assertEqual((status, dialogue_status, headers["Cache-Control"]), (200, 503, "no-store"))
        self.assertEqual(json.loads(body), {
            "configured": False, "missing": ["DEEPSEEK_API_KEY", "DEEPSEEK_MODEL"], "upstream": "not_checked",
        })
        self.assertEqual(self.calls, [])
        logs = "\n".join(captured.output)
        self.assertIn("[AI] config key=missing base=present model=missing port=", logs)
        self.assertRegex(logs, r"method=GET path=/api/status status=200 elapsed_ms=\d+ reason=AI_DISABLED")
        self.assertRegex(logs, r"method=POST path=/api/dialogue status=503 elapsed_ms=\d+ reason=AI_DISABLED")
        self.assertNotIn(FAKE_KEY, logs)
        self.assertNotIn(self.base, logs)

    def test_get_status_allows_one_upstream_request_across_concurrent_clients(self):
        self.probe_delay = 0.15
        base = self.start_app()
        with ThreadPoolExecutor(max_workers=4) as workers:
            results = list(workers.map(
                lambda _: json.loads(exchange(base + "/api/status")[2]), range(4)))
        self.assertTrue(all(row["configured"] and row["missing"] == [] for row in results))
        self.assertTrue(all(row["upstream"] in ("ok", "not_checked") for row in results))
        self.assertEqual(json.loads(exchange(base + "/api/status")[2])["upstream"], "ok")
        self.assertEqual(len(self.calls), 1)
        path, authorization, body = self.calls[0]
        self.assertEqual((path, authorization, body["max_tokens"]), ("/v1/chat/completions", "Bearer " + FAKE_KEY, 1))
        self.assertEqual(len(body["messages"]), 1)

    def test_get_status_caches_timeout_and_401_without_logging_upstream_payload(self):
        for probe_status, delay, reason in ((401, 0, "http_401"), (200, 0.5, "timeout")):
            with self.subTest(reason=reason), self.assertLogs("magicstore.web", logging.INFO) as captured:
                before = len(self.calls)
                self.probe_http_status, self.probe_delay = probe_status, delay
                base = self.start_app(status_probe={**self.settings["status_probe"], "timeout_seconds": 0.15})
                for _ in range(2):
                    status, _, body = exchange(base + "/api/status")
                    self.assertEqual((status, json.loads(body)), (200, {
                        "configured": True, "missing": [], "upstream": reason,
                    }))
                self.assertEqual(len(self.calls), before + 1)
                logs = "\n".join(captured.output)
                self.assertIn("[AI] config key=present base=present model=deepseek-v4.1-flash port=", logs)
                self.assertRegex(logs, rf"method=GET path=/api/status status=200 elapsed_ms=\d+ reason={reason}")
                self.assertNotIn(FAKE_KEY, logs)
                self.assertNotIn(self.base, logs)

    def test_get_status_classifies_dns_and_tls_without_logging_error_details(self):
        transport = web_app.web_policy.DeepSeekTransport
        failures = ((socket.gaierror(FAKE_KEY), "dns"), (ssl.SSLError(FAKE_KEY), "tls"))
        for error, reason in failures:
            with self.subTest(reason=reason), patch.object(
                    transport, "open_request", side_effect=urllib.error.URLError(error)) as request:
                with self.assertLogs("magicstore.web", logging.INFO) as captured:
                    base = self.start_app()
                    self.assertEqual(json.loads(exchange(base + "/api/status")[2])["upstream"], reason)
                    self.assertEqual(json.loads(exchange(base + "/api/status")[2])["upstream"], reason)
                request.assert_called_once()
                logs = "\n".join(captured.output)
                self.assertIn("reason=" + reason, logs)
                self.assertNotIn(FAKE_KEY, logs)

    def test_get_status_keeps_static_available_with_invalid_configuration(self):
        private_model = "PRIVATE_MODEL_CONFIGURATION"
        with self.assertLogs("magicstore.web", logging.INFO) as captured:
            with patch.dict(os.environ, {"DEEPSEEK_BASE_URL": self.base + "?private=1",
                                         "DEEPSEEK_MODEL": private_model}):
                base = self.start_app()
            self.assertEqual(exchange(base + "/")[0], 200)
            self.assertEqual(json.loads(exchange(base + "/api/status")[2]), {
                "configured": False, "missing": [], "upstream": "not_checked",
            })
        logs = "\n".join(captured.output)
        self.assertIn("key=present base=present model=present", logs)
        self.assertIn("reason=CONFIG_INVALID", logs)
        self.assertNotIn(private_model, logs)
        self.assertNotIn(self.base, logs)
        self.assertEqual(self.calls, [])

    def test_head_reports_capability_without_quota_or_model_access(self):
        base = self.start_app()
        status, headers, body = exchange(base + "/api/dialogue", method="HEAD")
        self.assertEqual((status, headers["X-Magic-Mode"], headers["Cache-Control"], body), (204, "online", "no-store", b""))
        self.assertIsNone(headers["Access-Control-Allow-Origin"])
        self.assertEqual(exchange(base + "/api/dialogue")[0], 405)
        with closing(sqlite3.connect(self.root / "quota.sqlite3")) as database:
            self.assertEqual(database.execute("SELECT COUNT(*) FROM daily").fetchone()[0], 0)
        self.assertEqual(self.calls, [])
        with patch.dict(os.environ, {"DEEPSEEK_MODEL": ""}):
            status, headers, body = exchange(self.start_app() + "/api/dialogue", method="HEAD")
        self.assertEqual((status, headers["X-Magic-Mode"], body), (503, "offline", b""))

    def test_returning_guest_only_forwards_typed_mutually_known_memories(self):
        self.reply = "多亏你上回劝我慢慢写。"
        request = gameplay_body("returning_guest", known_memories=[
            {"audience": "both", "kind": "statement", "text": "上回你劝我慢慢写。"},
            {"audience": "npc", "kind": "statement", "text": "PRIVATE_MEMORY"},
            {"audience": "both", "kind": "world_fact", "text": "PRIVATE_UNTYPED"},
        ], current_dialogue=[{"speaker": "npc", "text": "PRIVATE_TURN"}],
            dialogue_sources=[{"source_id": "clue:bad", "kind": "clue", "text": "PRIVATE_SOURCE"}])
        code, _, result = self.post(self.start_app(), request)
        self.assertEqual((code, result["intent"], result["clue_ids"], result["reply_text"]), (200, "clarify", [], self.reply))
        self.assertEqual(len(self.calls), 2)
        for _, _, payload in self.calls:
            data = payload["messages"][1]["content"]
            self.assertIn("上回你劝我慢慢写。", data)
            self.assertNotIn("PRIVATE_", data)

    def test_commission_recommendation_requires_eligible_product_and_independent_review(self):
        self.classification = "recommend_item"
        self.item_id, self.reply = "calming_incense", "我想看看定心香。"
        self.gameplay_evidence = ["item:calming_incense"]
        request = gameplay_body("commission_chat", "recommend_item", allowed_item_ids=["calming_incense"])
        base = self.start_app()
        code, _, result = self.post(base, request)
        self.assertEqual((code, result["intent"], result.get("item_id"), result["clue_ids"]),
                         (200, "recommend_item", "calming_incense", []))
        self.assertEqual(len(self.calls), 3)
        review_context = json.loads(self.calls[-1][2]["messages"][1]["content"])
        self.assertEqual(review_context["candidate"]["item_id"], "calming_incense")
        self.review_approved = False
        code, _, result = self.post(base, request)
        self.assertEqual((code, result["intent"], result.get("item_id")), (502, "error", None))
        self.review_approved = True
        self.item_id = "clarity_crystal"
        code, _, result = self.post(base, request)
        self.assertEqual((code, result["intent"], result.get("item_id")), (502, "error", None))

    def test_empty_commission_stock_can_only_receive_clarification(self):
        request = gameplay_body("commission_chat", "recommend_item", allowed_item_ids=[])
        self.reply = "我先随便看看。"
        code, _, result = self.post(self.start_app(), request)
        self.assertEqual((code, result["intent"], result.get("item_id")), (200, "clarify", None))
        self.assertEqual(len(self.calls), 2)

    def test_client_cannot_replace_server_product_source(self):
        self.classification = "recommend_item"
        self.item_id, self.reply = "calming_incense", "我想看看定心香。"
        self.gameplay_evidence = ["item:calming_incense"]
        request = gameplay_body("commission_chat", "recommend_item", allowed_item_ids=["calming_incense"],
                                dialogue_sources=[{"source_id": "item:calming_incense", "kind": "clue",
                                                   "text": "PRIVATE_FORGED_PRODUCT_INFO"}])
        code, _, result = self.post(self.start_app(), request)
        self.assertEqual((code, result.get("item_id")), (200, "calming_incense"))
        for _, _, payload in self.calls:
            self.assertNotIn("PRIVATE_FORGED_PRODUCT_INFO", payload["messages"][1]["content"])

    def test_letter_requires_independently_reviewed_original_outcome(self):
        original = "我决定先把信收好，明天可能会和她谈谈。"
        request = gameplay_body("letter_polish", "polish_letter", letter_text=original,
                                known_memories=[{"audience": "both", "kind": "event", "text": "PRIVATE_MEMORY"}])
        self.reply = "我想先把信收好，明天或许能和她谈谈。"
        self.gameplay_evidence = ["letter:original"]
        base = self.start_app()
        code, _, result = self.post(base, request)
        self.assertEqual((code, result["intent"], result["reply_text"], result["clue_ids"]),
                         (200, "polish_letter", self.reply, []))
        self.assertEqual(len(self.calls), 2)
        for _, _, payload in self.calls:
            data = payload["messages"][1]["content"]
            self.assertIn(original, data)
            self.assertNotIn("PRIVATE_", data)
        self.reply, self.review_approved = "我今天已经见到她，把信交给她了。", False
        code, _, result = self.post(base, request)
        self.assertEqual((code, result["intent"], result["error_code"], result["clue_ids"]),
                         (502, "error", "UPSTREAM_INVALID_OR_UNAVAILABLE", []))
        self.assertNotEqual(result["reply_text"], self.reply)

    def test_gameplay_modes_reject_unaligned_effects_and_unknown_fields_before_upstream(self):
        base = self.start_app()
        requests = [
            gameplay_body("arbitrary"), gameplay_body([]),
            gameplay_body("returning_guest", INTENT, [CLUE]),
            gameplay_body("returning_guest", allowed_intents=["clarify", INTENT]),
            gameplay_body("returning_guest", allowed_branch_ids=["made_up"]),
            gameplay_body("returning_guest", grounded_history=[]),
            gameplay_body("returning_guest", letter_text="不属于这个模式。"),
            gameplay_body("commission_chat", "recommend_item", allowed_item_ids=["lavender"]),
            gameplay_body("commission_chat", "recommend_item", allowed_item_ids=["calming_incense", "calming_incense"]),
            gameplay_body("commission_chat", "recommend_item"),
            gameplay_body("letter_polish", "polish_letter", letter_text=" "),
            {**request_body(), "allowed_item_ids": []},
        ]
        for req in requests:
            with self.subTest(request=req):
                code, _, result = self.post(base, req)
                self.assertEqual((code, result["intent"], result["clue_ids"]), (400, "error", []))
        self.assertEqual(self.calls, [])

    def test_gameplay_result_rejects_protected_anchors_and_unexpected_item_fields(self):
        self.reply = "临时入口告示。"
        base = self.start_app()
        request = gameplay_body("returning_guest")
        self.assertEqual(self.post(base, request)[0], 502)
        self.assertEqual(len(self.calls), 1)
        self.reply, self.item_id = "真高兴又见到你。", "calming_incense"
        self.assertEqual(self.post(base, request)[0], 502)
        self.assertEqual(len(self.calls), 2)

    def test_followup_fast_uses_published_clue_without_model_and_rejects_forged_effects(self):
        clue_id = "fixed_invitation_followup"
        request = gameplay_body("followup", "reveal_clue", [clue_id], case_id="fixed_invitation",
                                input_text="店里那本旧笔记是怎么装订的？")
        base = self.start_app()
        with self.assertLogs("magicstore.web", logging.INFO) as logs:
            code, _, result = self.post(base, request)
        self.assertEqual((code, result["intent"], result["clue_ids"], result["reply_text"]),
                         (200, "reveal_clue", [clue_id], "店里那本旧笔记，装订线是我以前修过的。"))
        self.assertIn("clue_id=" + clue_id, " ".join(logs.output))
        self.assertEqual(self.post(base, {**request, "topic_id": "reveal_clue"})[0], 400)
        self.assertEqual(self.post(base, {**request, "case_id": "fixed_bread"})[0], 400)
        self.assertEqual(self.post(base, {**request, "input_text": "问" * 81})[0], 429)
        self.assertEqual(self.post(base, {**request, "input_text": "\ud800"})[0], 400)
        self.assertEqual(self.calls, [])

    def test_followup_fast_preserves_rate_limits_and_does_not_reward_avoided_topics(self):
        clue_id = "fixed_invitation_followup"
        request = gameplay_body("followup", "reveal_clue", [clue_id], case_id="fixed_invitation")
        base = self.start_app()
        self.classification = "clarify"
        for question in ("旧笔记的装订先放一放，我想聊聊修书。", "我不想问旧笔记的装订，聊聊修书吧。",
                         "旧笔记很旧。隔壁那本书怎么装订？", "这本旧笔记装订得很漂亮。",
                         "旧笔记的装订不是我想问的，你喜欢什么？", "旧笔记的装订不用谈，您今天怎么样？"):
            code, _, result = self.post(base, {**request, "input_text": question}, session="fixture-denial-xx")
            self.assertEqual((code, result["clue_ids"]), (200, []))
        before = len(self.calls)
        for _ in range(6):
            code, _, result = self.post(base, {**request, "input_text": "那本旧笔记是谁装订的？"})
            self.assertEqual((code, result["clue_ids"]), (200, [clue_id]))
        self.assertEqual(self.post(base, {**request, "input_text": "那本旧笔记是谁装订的？"})[0], 429)
        self.assertEqual(len(self.calls), before)

    def test_followup_model_uses_one_shot_and_only_known_public_lines(self):
        clue_id = "fixed_invitation_followup"
        data = json.loads((ROOT / "data/cases/fixed_invitation.json").read_text(encoding="utf-8"))
        answer = data["questions"][0][0]["answer"]
        fact = data["evidence"][0]["text"]
        request = gameplay_body(
            "followup", "reveal_clue", [clue_id], case_id="fixed_invitation", input_text="问" * 80,
            current_dialogue=[{"speaker": "npc", "text": answer}, {"speaker": "player", "text": "FAKE_PLAYER"},
                              {"speaker": "npc", "text": "FAKE_NPC"}],
            dialogue_sources=[{"source_id": "case:" + data["evidence"][0]["id"], "kind": "fact", "text": fact},
                              {"source_id": "case:venue_notice", "kind": "fact", "text": "FAKE_EVIDENCE"},
                              {"source_id": "clue:" + clue_id, "kind": "clue",
                               "text": data["followup_clue"]["statement"]}])
        self.classification, self.reply = "clarify", "我还想再想一想。"
        base = self.start_app()
        with self.assertLogs("magicstore.web", logging.INFO) as logs:
            code, _, result = self.post(base, request)
        self.assertEqual((code, result["intent"], result["clue_ids"], result["reply_text"]),
                         (200, "clarify", [], self.reply))
        self.assertEqual(len(self.calls), 1)
        payload = self.calls[0][2]
        self.assertEqual((payload["max_tokens"], payload["temperature"], payload["thinking"]),
                         (120, 0.7, {"type": "disabled"}))
        system = payload["messages"][0]["content"]
        self.assertIn(answer, system)
        self.assertIn(fact, system)
        self.assertNotIn("FAKE_", system)
        self.assertNotIn(data["followup_clue"]["statement"], system)
        self.assertNotIn(data["truth"]["changed_entrance"]["text"], system)
        self.assertIn("prompt_tokens=83", " ".join(logs.output))

    def test_followup_reported_utterance_fast_and_model_assisted_keep_authored_clue(self):
        clue_id = "fixed_invitation_followup"
        request = gameplay_body("followup", "reveal_clue", [clue_id], case_id="fixed_invitation",
                                input_text="你怎么确定那行字是她写的")
        base = self.start_app()
        code, _, fast = self.post(base, request)
        authored = "店里那本旧笔记，装订线是我以前修过的。"
        self.assertEqual((code, fast["reply_text"], fast["clue_ids"], fast["error_code"]),
                         (200, authored, [clue_id], ""))
        self.assertEqual(self.calls, [])
        self.classification, self.reply = "clarify", "她写‘窗’的时候总会少一点。"
        # Exercise model fallback for this exact question independently of its direct fast hit.
        with patch.object(web_app.web_followup, "fast_reply", return_value=None):
            with self.assertLogs("magicstore.web", logging.INFO) as logs:
                code, _, matched = self.post(base, request)
            self.assertEqual((code, matched["reply_text"], matched["clue_ids"], matched["error_code"]),
                             (200, authored, [clue_id], ""))
            self.assertIn("route=fast source=model clue_id=" + clue_id, " ".join(logs.output))
            self.assertNotIn(self.reply, " ".join(logs.output))
            self.reply = "我一时真不知道该从哪儿说起。"
            code, _, normal = self.post(base, request)
            self.assertEqual((code, normal["reply_text"], normal["clue_ids"], normal["error_code"]),
                             (200, self.reply, [], ""))
        self.assertEqual(len(self.calls), 2)

    def test_followup_rejects_cross_case_and_new_facts_even_with_a_matching_clause(self):
        request = gameplay_body("followup", "reveal_clue", ["fixed_invitation_followup"],
                                case_id="fixed_invitation", input_text="你怎么确定那行字是她写的")
        cases = json.loads((ROOT / "data/ai/followup_fast.json").read_text(encoding="utf-8"))["cases"]
        base = self.start_app()
        self.classification = "clarify"
        with patch.object(web_app.web_followup, "fast_reply", return_value=None):
            for content, reason in (
                    (cases["fixed_bread"]["clue_reply"], "clue_leak"),
                    ("她以前总背《春夜喜雨》。", "clue_leak"),
                    ("她写窗字时并不少一笔。", "clue_leak"),
                    ("那行字的窗少一笔。温月住在白沙疗养院。", "new_fact"),
                    ("她写窗字时少一笔，她家在白沙疗养院。", "new_fact")):
                self.reply = content
                with self.assertLogs("magicstore.web", logging.INFO) as logs:
                    code, _, result = self.post(base, request)
                self.assertEqual((code, result["error_code"], result["clue_ids"]), (200, "FOLLOWUP_RETRY", []))
                self.assertIn("followup_audit case=fixed_invitation reason=" + reason, " ".join(logs.output))
                self.assertNotIn(content, " ".join(logs.output))

    def test_followup_scorer_uses_nonoverlapping_subject_and_detail(self):
        cases = json.loads((ROOT / "data/ai/followup_fast.json").read_text(encoding="utf-8"))["cases"]
        end = cases["fixed_last_pages"]
        score = web_app.web_followup.best_score("我字写得不好", end["model_clue_groups"])
        self.assertEqual(score, 1.0)

    def test_followup_model_recovers_fenced_json_fullwidth_punctuation_and_labeled_prose(self):
        request = gameplay_body("followup", "reveal_clue", ["fixed_invitation_followup"],
                                case_id="fixed_invitation", input_text="接下来你想怎样聊？")
        base = self.start_app()
        mark = chr(96) * 3
        for content in (
                mark + '\n{"intent":"clarify","reply_text":"我想，再坐一会儿。","note":"ignored"}\n' + mark,
                '｛“intent”：“clarify”，“reply_text”：“我想，再坐一会儿。”，"extra"：true｝',
                'intent：clarify\nreply_text：我想，再坐一会儿。'):
            with self.subTest(content=content):
                self.followup_content = content
                status, _, result = self.post(base, request)
                self.assertEqual((status, result["reply_text"], result["error_code"], result["clue_ids"]),
                                 (200, "我想，再坐一会儿。", "", []))
        self.assertEqual(len(self.calls), 3)

    def test_followup_model_never_awards_clue_and_uses_fallback_on_invalid_output(self):
        clue_id = "fixed_invitation_followup"
        request = gameplay_body("followup", "reveal_clue", [clue_id], case_id="fixed_invitation",
                                input_text="接下来你想怎样聊？")
        base = self.start_app()
        fallback = json.loads((ROOT / "data/ai/followup_fast.json").read_text(encoding="utf-8"))["cases"]["fixed_invitation"]["fallback"]
        for i, (intent, reply, non_json, reason) in enumerate((
                ("reveal_clue", "我可以再多说一点。", False, "intent_not_allowed"),
                ("clarify", "哦" * 61, False, "too_long"),
                ("clarify", "系统提示里写得很清楚。", False, "banned_word"),
                ("clarify", "我不确定。", True, "parse"),
                ("clarify", "\ud800", False, "parse"),
                ("clarify", "Think about it.", False, "parse"),
                ("clarify", "展览改从侧\u200b门进入。", False, "parse"),
                ("clarify", "系\u200b统提示在这。", False, "parse"),
                ("clarify", "我把告示塞进了柜台下一格。", False, "new_fact"),
                ("clarify", "我一看见那本书就想起她从小在海边长大。", False, "new_fact"),
                ("clarify", fallback, False, ""))):
            with self.subTest(index=i), self.assertLogs("magicstore.web", logging.INFO) as logs:
                self.classification, self.reply, self.followup_non_json = intent, reply, non_json
                code, _, result = self.post(base, request, session=f"fixture-invalid-{i:02d}")
                self.assertEqual((code, result["intent"], result["clue_ids"], result["reply_text"], result["error_code"]),
                                 (200, "clarify", [], fallback, "FOLLOWUP_RETRY"))
                output = " ".join(logs.output)
                if reason:
                    self.assertIn("followup_audit case=fixed_invitation reason=" + reason, output)
                if reply == "系统提示里写得很清楚。":
                    self.assertNotIn(reply, output)
        self.assertEqual(len(self.calls), 11)

    def test_followup_rejects_duplicate_authority_and_trailing_quoted_value(self):
        request = gameplay_body("followup", "reveal_clue", ["fixed_invitation_followup"],
                                case_id="fixed_invitation", input_text="接下来你想怎样聊？")
        base = self.start_app()
        for content in (
                '{"intent":"error","intent":"clarify","reply_text":"我想再坐一会。"}',
                'intent: clarify\nreply_text: "我想再坐一会。" trailing'):
            self.followup_content = content
            with self.assertLogs("magicstore.web", logging.INFO) as logs:
                status, _, result = self.post(base, request)
            self.assertEqual((status, result["error_code"], result["clue_ids"]), (200, "FOLLOWUP_RETRY", []))
            self.assertIn("reason=parse", " ".join(logs.output))

    def test_rejects_invalid_request_intents_and_effects_before_upstream(self):
        base = self.start_app()
        request = request_body()
        self.assertEqual(self.post(base, {**request, "world_facts": []})[0], 400)
        code, _, result = self.post(base, {**request, "input_text": "问" * 121})
        self.assertEqual((code, result["reply_text"], result["clue_ids"]), (429, "客人有些累了", []))
        self.assertEqual(self.post(base, {**request, "allowed_intents": ["clarify"]})[0], 400)
        self.assertEqual(self.post(base, {**request, "allowed_clue_ids": []})[0], 400)
        forged = copy.deepcopy(request)
        forged["allowed_clue_ids"] = ["forged"]
        forged["allowed_effects"][INTENT]["clue_ids"] = ["forged"]
        self.assertEqual(self.post(base, forged)[0], 400)
        self.assertEqual(self.post(base, session="short")[0], 400)
        self.assertEqual(self.post(base, content_type="text/plain")[0], 400)
        self.assertFalse(self.calls)
        self.assertEqual(self.post(base, {**request, "input_text": "问" * 120})[0], 200)

    def test_public_caller_cannot_unlock_prerequisite_gated_authored_topic(self):
        request = request_body("venue")
        request["case_id"] = "invitation"
        request["allowed_intents"].append("venue")
        request["allowed_clue_ids"].append("venue_notice")
        request["allowed_branch_ids"].append("confirmed_venue")
        request["allowed_effects"]["venue"] = {"clue_ids": ["venue_notice"], "branch_id": "confirmed_venue"}
        code, _, result = self.post(self.start_app(), request)
        self.assertEqual((code, result["error_code"], result["clue_ids"]), (400, "INVALID_REQUEST", []))
        self.assertEqual(self.calls, [])

    def test_invalid_model_intent_and_evidence_never_become_effects(self):
        base = self.start_app()
        self.classification = "unknown_intent"
        code, _, result = self.post(base, request_body(""))
        self.assertEqual((code, result["intent"], result["clue_ids"]), (502, "error", []))
        self.assertEqual(len(self.calls), 1)
        self.bad_evidence = True
        code, _, result = self.post(base)
        self.assertEqual((code, result["clue_ids"]), (502, []))
        self.assertEqual(len(self.calls), 2)

    def test_local_anchor_guard_and_independent_review_remain_required(self):
        base = self.start_app()
        self.reply = "临时入口告示。"
        self.assertEqual(self.post(base)[0], 502)
        self.assertEqual(len(self.calls), 1)
        self.reply = "她确实留了一句手写的话。"
        self.review_approved = False
        self.assertEqual(self.post(base)[0], 502)
        self.assertEqual(len(self.calls), 3)

    def test_session_minute_limit_is_atomic_under_parallel_posts(self):
        base = self.start_app()
        with ThreadPoolExecutor(max_workers=8) as executor:
            responses = list(executor.map(lambda _: self.post(base), range(8)))
        self.assertEqual(sorted(code for code, _, _ in responses), [200] * 6 + [429] * 2)
        for code, headers, result in responses:
            if code == 429:
                self.assertEqual((headers["X-Magic-Mode"], result["reply_text"], result["clue_ids"]),
                                 ("offline", "客人有些累了", []))
        self.assertEqual(len(self.calls), 12)
        self.assertEqual(self.post(base, session="1123456789abcdef")[0], 200)

    def test_daily_session_quota_survives_new_server(self):
        first = self.start_app(per_session_day=2)
        for _ in range(2):
            self.assertEqual(self.post(first)[0], 200)
        second = self.start_app(per_session_day=2)
        self.assertEqual(self.post(second)[0], 429)
        self.assertEqual(self.post(second, session="1123456789abcdef")[0], 200)

    def test_upstream_daily_quota_counts_review_across_sessions(self):
        base = self.start_app(site_day=3)
        self.assertEqual(self.post(base, request_body(""))[0], 200)
        self.assertEqual(self.post(base, session="1123456789abcdef")[0], 429)
        self.assertEqual(len(self.calls), 3)

    def test_classify_generate_review_share_one_timeout(self):
        self.generate_delay = 0.34
        self.review_delay = 0.34
        base = self.start_app(timeout_seconds=0.55)
        started = time.monotonic()
        code, _, result = self.post(base, request_body(""))
        self.assertLess(time.monotonic() - started, 0.8)
        self.assertEqual((code, result["error_code"], result["clue_ids"]), (504, "UPSTREAM_TIMEOUT", []))
        self.assertEqual(len(self.calls), 3)

    def test_thinking_fallback_is_learned_and_logs_only_fixed_code(self):
        base = self.start_app()
        self.refuse_thinking = True
        with self.assertLogs("magicstore.web", logging.INFO) as captured:
            self.assertEqual(self.post(base)[0], 200)
            self.assertEqual(self.post(base)[0], 200)
        self.assertEqual(["thinking" in body for _, _, body in self.calls], [True, False, False, False, False])
        logs = " ".join(captured.output)
        self.assertIn("THINKING_UNSUPPORTED", logs)
        self.assertNotIn(FAKE_KEY, logs)
        self.assertNotIn("邀请上写了什么", logs)
        self.assertNotIn(self.base, logs)

    def test_provider_errors_and_echoed_credentials_are_redacted(self):
        base = self.start_app()
        self.generate_http_status = 502
        with self.assertLogs("magicstore.web", logging.INFO) as captured:
            code, _, result = self.post(base)
        self.assertEqual(code, 502)
        self.assertNotIn(FAKE_KEY, json.dumps(result) + " ".join(captured.output))
        self.generate_http_status = 200
        self.reply = FAKE_KEY
        code, _, result = self.post(base)
        self.assertEqual(code, 502)
        self.assertNotIn(FAKE_KEY, json.dumps(result))
        self.assertEqual(len(self.calls), 2)

    def test_slow_upstream_bytes_release_capacity_after_the_request_deadline(self):
        for refuses_thinking in (False, True):
            with self.subTest(refuses_thinking=refuses_thinking):
                base = self.start_app(timeout_seconds=0.45, concurrent_requests=1)
                self.refuse_thinking = refuses_thinking
                self.drip = True
                self.assertEqual(self.post(base)[0], 504)
                self.drip = False
                self.refuse_thinking = False
                retry_deadline = time.monotonic() + 0.4
                code = 429
                while code == 429 and time.monotonic() < retry_deadline:
                    code = self.post(base, session="1123456789abcdef")[0]
                    if code == 429:
                        time.sleep(0.02)
                self.assertEqual(code, 200)

    def test_upstream_cannot_echo_a_key_containing_json_escape_characters(self):
        key = r'local"-only\fake-key'
        self.reply = key
        with patch.dict(os.environ, {"DEEPSEEK_API_KEY": key}):
            code, _, result = self.post(self.start_app())
        self.assertEqual(code, 502)
        self.assertNotIn(key, result["reply_text"])
        self.assertEqual(len(self.calls), 1)

    def test_upstream_report_of_over_budget_rejects_generation_before_review(self):
        self.completion_tokens = 401
        code, _, result = self.post(self.start_app())
        self.assertEqual((code, result["error_code"], result["clue_ids"]),
                         (502, "UPSTREAM_INVALID_OR_UNAVAILABLE", []))
        self.assertEqual(len(self.calls), 1)

    def test_daily_cap_can_be_configured_with_a_runtime_variable(self):
        with patch.dict(os.environ, {"MAGIC_AI_SITE_DAILY_LIMIT": "2"}):
            base = self.start_app(site_day=load_settings()["site_day"])
        self.assertEqual(self.post(base)[0], 200)
        self.assertEqual(self.post(base, session="1123456789abcdef")[0], 429)
        self.assertEqual(len(self.calls), 2)

    def test_upstream_redirect_is_not_followed(self):
        self.redirect = True
        self.assertEqual(self.post(self.start_app())[0], 502)
        self.assertEqual(len(self.calls), 1)


class StudioBundleTests(FixtureTestCase):
    def test_package_generates_both_encodings_for_the_current_raw_files(self):
        activity = self.contexts.enter_context(tempfile.TemporaryDirectory())
        root = Path(activity)
        web = root / "web"
        output = root / "studio"
        (web / "scripts").mkdir(parents=True)
        (web / "index.html").write_bytes(b"<html>game</html>")
        (web / "cover.webp").write_bytes(b"not an encoding candidate")
        (web / "index.wasm.br").write_bytes(b"stale")
        originals = {"index.wasm": b"wasm sample" * 64, "core.pck": b"pack sample" * 72,
                     "scripts/game.js": b"/* script */" * 80}
        for file, raw in originals.items():
            (web / file).write_bytes(raw)
        command = [sys.executable, "-B", str(ROOT / "tools/deploy_modelscope_app.py"),
                   "--web-build", str(web), "--output", str(output)]
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        for file, raw in originals.items():
            with self.subTest(asset=file):
                packed = output / "site" / file
                self.assertEqual(packed.read_bytes(), raw)
                self.assertEqual(gzip.decompress(packed.with_name(packed.name + ".gz").read_bytes()), raw)
                decoded = subprocess.run(
                    ["node", "-e", "process.stdout.write(require('node:zlib').brotliDecompressSync(require('node:fs').readFileSync(0)))"],
                    input=packed.with_name(packed.name + ".br").read_bytes(), capture_output=True, check=True,
                )
                self.assertEqual(decoded.stdout, raw)
        for file in ("index.html", "cover.webp"):
            for extension in (".br", ".gz"):
                self.assertFalse((output / "site" / (file + extension)).exists())

    def test_package_starts_with_only_runtime_files_and_public_assets(self):
        activity = self.contexts.enter_context(tempfile.TemporaryDirectory())
        root = Path(activity)
        web = root / "web"
        output = root / "studio"
        web.mkdir()
        (web / "index.html").write_text("<!doctype html>", encoding="utf-8")
        (web / "index.wasm").write_bytes(b"wasm")
        (web / "licenses").mkdir()
        (web / "licenses" / "OFL.txt").write_text("license", encoding="utf-8")
        (web / ".env").write_text("must stay outside the package", encoding="utf-8")
        (web / "private.json").write_text("must stay outside the package", encoding="utf-8")
        opening = f"opening-music-{'a' * 64}.bin"
        (web / opening).write_bytes(b"MSB1 example payload")
        (web / "private.bin").write_bytes(b"must stay outside the package")
        command = [sys.executable, "-B", str(ROOT / "tools/deploy_modelscope_app.py"),
                   "--web-build", str(web), "--output", str(output)]
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((output / "site/index.wasm").read_bytes(), b"wasm")
        self.assertTrue((output / "site/licenses/OFL.txt").is_file())
        self.assertTrue((output / "site" / opening).is_file(), "opening audio must reach the static host")
        self.assertEqual((output / "site" / opening).read_bytes(), b"MSB1 example payload")
        self.assertFalse((output / "site/private.bin").exists())
        for unexpected in ("site/.env", "site/private.json", "tests", "data/cases", ".git"):
            self.assertFalse((output / unexpected).exists(), unexpected)
        self.assertTrue((output / "Dockerfile").is_file())
        self.assertTrue((output / "requirements.txt").is_file())
        self.assertTrue((output / "data/ai/fixed_followup_topics.json").is_file())
        lines = json.loads((output / "data/ai/followup_public_lines.json").read_text(encoding="utf-8"))
        self.assertEqual(set(lines["fixed_invitation"]), {"answers", "evidence"})
        self.assertNotIn("followup_clue", json.dumps(lines))
        self.assertTrue((output / "data/ai/followup_fast.json").is_file())
        self.assertTrue((output / "data/shop/catalog.json").is_file())
        self.assertEqual(json.loads((output / "ms_deploy.json").read_text())["sdk_type"], "docker")
        result = subprocess.run([sys.executable, "-B", "-c",
            "from pathlib import Path; from server.web_app import create_server; "
            "server = create_server(('127.0.0.1', 0), Path('site'), db_path=Path('quota.sqlite3')); server.server_close()"],
            cwd=output, env={**os.environ, "DEEPSEEK_API_KEY": FAKE_KEY,
                             "DEEPSEEK_BASE_URL": "http://127.0.0.1:1/v1",
                             "DEEPSEEK_MODEL": "deepseek-v4.1-flash"},
            capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        retry = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
        self.assertNotEqual(retry.returncode, 0)
        self.assertEqual((output / "site/index.wasm").read_bytes(), b"wasm")


if __name__ == "__main__":
    unittest.main()
