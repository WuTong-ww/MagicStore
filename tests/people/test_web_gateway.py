import copy
import gzip
import json
import logging
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, contextmanager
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
    encoded = json.dumps(data, ensure_ascii=False).encode("utf-8") if data is not None else None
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
        self.completion_tokens = 50
        self.redirect = False
        self.reply = "她确实留了一句手写的话。"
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
                context = json.loads(payload["messages"][1]["content"])
                test.calls.append((self.path, self.headers["Authorization"], payload))
                if test.redirect:
                    self.send_response(307)
                    self.send_header("Location", "/elsewhere")
                    self.end_headers()
                    return
                if test.refuse_thinking and "thinking" in payload:
                    self.send_json(400, {"error": {"param": "thinking", "code": "unsupported_parameter",
                                                  "message": "thinking is not supported: " + FAKE_KEY}}, drip=test.drip)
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
                    value = {"intent": intent, "reply_text": test.reply, "mood": "neutral", "evidence_ids": ids}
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

    def test_precompressed_static_asset_falls_back_when_a_sidecar_is_missing(self):
        (self.web / "index.wasm.gz").write_bytes(b"gzip wire")
        base = self.start_app()
        url = base + "/index.wasm"
        code, body_headers, body = exchange(url, headers={"Accept-Encoding": "br, gzip"})
        self.assertEqual((code, body_headers.get("Content-Encoding"), body), (200, "gzip", b"gzip wire"))
        (self.web / "index.wasm.gz").unlink()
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
        command = [sys.executable, "-B", str(ROOT / "tools/deploy_modelscope_app.py"),
                   "--web-build", str(web), "--output", str(output)]
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((output / "site/index.wasm").read_bytes(), b"wasm")
        self.assertTrue((output / "site/licenses/OFL.txt").is_file())
        for unexpected in ("site/.env", "site/private.json", "tests", "data/cases", ".git"):
            self.assertFalse((output / unexpected).exists(), unexpected)
        self.assertTrue((output / "Dockerfile").is_file())
        self.assertTrue((output / "requirements.txt").is_file())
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
