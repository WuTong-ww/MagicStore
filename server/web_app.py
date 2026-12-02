"""Same-origin Godot web host and public dialogue gateway for ModelScope Studio."""
from __future__ import annotations

import json
import logging
import mimetypes
import os
import re
import shutil
import sqlite3
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor, TimeoutError as FutureTimeout
from http.client import HTTPException
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path, PurePosixPath
from urllib.parse import unquote

from .ai import gateway, web_followup, web_gameplay, web_policy

ROOT = gateway.ROOT
LOGGER = logging.getLogger("magicstore.web")
DIALOGUE_PATH = "/api/dialogue"
STATUS_PATH = "/api/status"
API_METHODS = {"GET", "HEAD", "POST", "OPTIONS", "PUT", "PATCH", "DELETE"}
SESSION_ID = re.compile(r"[A-Za-z0-9_-]{16,128}")
OPENING_MUSIC_FILE = re.compile(r"opening-music-[0-9a-f]{64}\.bin")
HASHED_WEB_FILE = re.compile(r"index-[0-9a-f]{20}\.wasm|(?:core|world|oracle|music)-[0-9a-f]{20}\.pck")
ETAG_LIST = re.compile(r'(?:^|,)[ \t]*(?:W/)?("[\x21\x23-\x7e\x80-\xff]*")[ \t]*(?=,|$)')
ASSET_TYPES = {".html", ".js", ".mjs", ".css", ".wasm", ".pck", ".png", ".jpg", ".jpeg", ".webp",
               ".svg", ".ico", ".woff", ".woff2", ".ttf", ".ogg", ".mp3", ".wav", ".webmanifest"}
SPECIAL_TYPES = {".wasm": "application/wasm", ".pck": "application/octet-stream",
                 ".bin": "application/octet-stream",
                 ".webmanifest": "application/manifest+json", ".js": "text/javascript", ".mjs": "text/javascript"}

PRECOMPRESSED_ASSET_TYPES = frozenset({".wasm", ".pck", ".js"})
ENCODED_ASSET_SUFFIXES = {"br": ".br", "gzip": ".gz"}
ENCODING_WEIGHT = re.compile(r"q\s*=\s*(0(?:\.[0-9]{0,3})?|1(?:\.0{0,3})?)", re.IGNORECASE)


def select_asset_encoding(target, web_root, header_values):
    weights = {}
    for value in header_values:
        for item in value.split(","):
            name, separator, parameter = item.partition(";")
            name = name.strip().lower()
            if name not in (*ENCODED_ASSET_SUFFIXES, "identity", "*"):
                continue
            weight = ENCODING_WEIGHT.fullmatch(parameter.strip()) if separator else None
            quality = float(weight[1]) if weight else (0.0 if separator else 1.0)
            weights[name] = min(weights.get(name, quality), quality)

    choices = sorted(ENCODED_ASSET_SUFFIXES, key=lambda name: weights.get(name, weights.get("*", 0.0)),
                     reverse=True)
    explicit_identity = weights.get("identity", 0.0)
    for coding in choices:
        quality = weights.get(coding, weights.get("*", 0.0))
        if quality <= 0 or quality < explicit_identity:
            break
        encoded = target.with_name(target.name + ENCODED_ASSET_SUFFIXES[coding]).resolve()
        if encoded.is_relative_to(web_root) and encoded.is_file():
            return encoded, coding

    allow_identity = weights.get("identity", 0.0 if weights.get("*") == 0 else 1.0) > 0
    return (target, None) if allow_identity else (None, None)


def asset_cache_headers(relative, metadata, encoding):
    coding = encoding or "identity"
    if len(relative.parts) == 1 and (HASHED_WEB_FILE.fullmatch(relative.name) or
                                     OPENING_MUSIC_FILE.fullmatch(relative.name)):
        # Compression can change the wire bytes without changing the content address.
        return "public, max-age=31536000, immutable", f'W/"{relative.name}-{coding}"'
    return "no-cache", f'W/"{metadata.st_mtime_ns:x}-{metadata.st_ctime_ns:x}-{metadata.st_size:x}-{coding}"'


def etag_matches(header_values, etag):
    condition = ",".join(header_values).strip()
    return condition == "*" or etag.removeprefix("W/") in ETAG_LIST.findall(condition)


def public_asset(relative):
    if not relative.parts or any(part.startswith(".") or "\\" in part or ":" in part for part in relative.parts):
        return False
    if relative.parts[0].casefold() == "api":
        return False
    if relative == PurePosixPath("build-info.json"):
        return True
    if relative.parts[0] == "licenses":
        return len(relative.parts) == 2 and relative.suffix.lower() in {".txt", ".md"}
    if len(relative.parts) == 1 and OPENING_MUSIC_FILE.fullmatch(relative.name):
        return True
    return relative.suffix.lower() in ASSET_TYPES


class StudioServer(ThreadingHTTPServer):
    def __init__(self, address, handler, worker_count):
        self.workers = ThreadPoolExecutor(max_workers=worker_count)
        super().__init__(address, handler)

    def handle_error(self, request, client_address):
        LOGGER.error("code=HTTP_HANDLER_ERROR")

    def server_close(self):
        super().server_close()
        self.workers.shutdown(wait=False, cancel_futures=True)


def create_server(address, web_root, *, db_path, settings=None):
    settings = web_policy.load_settings() if settings is None else settings
    if not web_policy.settings_valid(settings):
        raise ValueError("invalid web gateway settings")
    web_root = Path(web_root).resolve()
    if not (web_root / "index.html").is_file():
        raise ValueError("web build index.html is missing")
    environment = web_policy.deepseek_environment()
    key, base, model = (environment[name] for name in web_policy.DEEPSEEK_ENV)
    missing = [name for name in web_policy.DEEPSEEK_ENV if not environment[name]]
    public_models = settings["status_probe"]["public_model_names"]
    model_label = next((name for name in public_models if name == model), "present" if model else "missing")
    LOGGER.info("[AI] config key=%s base=%s model=%s port=%d",
                "present" if key else "missing", "present" if base else "missing", model_label, address[1])
    try:
        provider = web_policy.deepseek_settings(environment)
        disabled_reason = "AI_DISABLED"
    except ValueError:
        provider = None
        disabled_reason = "CONFIG_INVALID"
    transport = None
    if provider is not None:
        # No authenticated save state is attached to a public request. Keep
        # prerequisite-gated authored material out of both model stages.
        topics = {intent: topic for intent, topic in gateway.load_topics().items()
                  if not topic.get("requires_clue")}
        gateway.family_guard()  # Verify policy data before opening the public port.
        gameplay = web_gameplay.load_catalogs()
        followups, followup_policy, public_lines = web_followup.load_catalogs(gameplay[1])
        quotas = web_policy.Quotas(Path(db_path), settings)
        transport = web_policy.DeepSeekTransport(provider, settings, quotas, LOGGER)
    capacity = threading.BoundedSemaphore(settings["concurrent_requests"])

    def followup_fallback(request):
        return 200, "FOLLOWUP_FALLBACK", web_followup.fallback(request, followups[request["case_id"]])

    def run_followup(request, context, session, deadline):
        row = followups[request["case_id"]]
        sources = web_followup.public_sources(context, public_lines[request["case_id"]],
                                              followup_policy["public_line_limit"])
        messages = web_followup.model_messages(context["input"], row, sources, followup_policy)
        try:
            quotas.admit(session)
        except (web_policy.QuotaExceeded, sqlite3.Error):
            return followup_fallback(request)
        raw, audit_reason = transport.call_followup(messages, followup_policy, deadline)
        if raw is not None:
            result, audit_reason = web_followup.model_result(
                raw, request, context["input"], followups, sources, followup_policy)
            if result is not None:
                if result["intent"] == "reveal_clue":
                    LOGGER.info("[AI] path=/api/dialogue route=fast source=model clue_id=%s", row["clue_id"])
                    return 200, "FOLLOWUP_MODEL_MATCH", result
                return 200, "OK", result
        if audit_reason:
            LOGGER.info("[AI] followup_audit case=%s reason=%s", request["case_id"], audit_reason)
        return followup_fallback(request)

    def run_dialogue(request, session, deadline, followup_context):
        if followup_context is not None:
            return run_followup(request, followup_context, session, deadline)
        try:
            gameplay_mode = isinstance(request, dict) and "dialogue_mode" in request
            if gameplay_mode:
                context = web_gameplay.prepare_request(request, gameplay, settings["max_input_chars"])
            else:
                context = web_policy.prepare_web_request(request, topics, settings["max_input_chars"])
        except web_policy.QuotaExceeded:
            return 429, "RATE_LIMITED", None
        except (ValueError, TypeError, IndexError, KeyError, OverflowError, RecursionError):
            return 400, "INVALID_REQUEST", None
        try:
            if time.monotonic() >= deadline:
                raise TimeoutError
            quotas.admit(session)
            config = {"model": provider["model"], "transport": lambda body, stage: transport.call(body, deadline, stage)}
            if gameplay_mode:
                reply = web_gameplay.dialogue_result(request, context, gameplay[0], config)
            else:
                reply = gateway.dialogue_result(request, context, topics, config)
            return 200, "OK", reply
        except web_policy.QuotaExceeded:
            return 429, "RATE_LIMITED", None
        except TimeoutError:
            return 504, "UPSTREAM_TIMEOUT", None
        except (ValueError, TypeError, KeyError, IndexError, OSError, HTTPException, RecursionError, sqlite3.Error):
            return 502, "UPSTREAM_INVALID_OR_UNAVAILABLE", None

    class Handler(BaseHTTPRequestHandler):
        def setup(self):
            super().setup()
            self.connection.settimeout(settings["timeout_seconds"])

        def log_message(self, *_args):
            pass

        def handle_one_request(self):
            self.api_started = time.monotonic()
            self.api_reason = "METHOD_NOT_ALLOWED"
            super().handle_one_request()

        def send_response(self, code, message=None):
            path = getattr(self, "path", "").partition("?")[0]
            if path in (DIALOGUE_PATH, STATUS_PATH):
                method = self.command if self.command in API_METHODS else "OTHER"
                LOGGER.info("[AI] method=%s path=%s status=%d elapsed_ms=%d reason=%s",
                            method, path, code, round((time.monotonic() - self.api_started) * 1000),
                            self.api_reason)
            super().send_response(code, message)

        def do_GET(self):
            if self.path.partition("?")[0] != STATUS_PATH:
                self.serve_asset()
                return
            upstream = transport.upstream_status() if transport is not None else "not_checked"
            self.api_reason = upstream if transport is not None else disabled_reason
            self.send_api_json(200, {"configured": transport is not None, "missing": missing, "upstream": upstream})

        def do_HEAD(self):
            path = self.path.partition("?")[0]
            if path == STATUS_PATH:
                self.send_error(405)
                return
            if path != DIALOGUE_PATH:
                self.serve_asset()
                return
            enabled = transport is not None
            self.api_reason = "OK" if enabled else disabled_reason
            self.send_response(204 if enabled else 503)
            self.send_header("X-Magic-Mode", "online" if enabled else "offline")
            self.send_header("Cache-Control", "no-store")
            if not enabled:
                self.send_header("Content-Length", "0")
            self.end_headers()

        def serve_asset(self):
            path = self.path.partition("?")[0]
            if path == DIALOGUE_PATH:
                self.send_error(405)
                return
            try:
                decoded = unquote(path, errors="strict")
                parts = decoded[1:].split("/") if decoded.startswith("/") else []
                if decoded == "/":
                    parts = ["index.html"]
                if not parts or any(not part or part in {".", ".."} for part in parts):
                    self.send_error(404)
                    return
                relative = PurePosixPath(*parts)
                if not public_asset(relative):
                    self.send_error(404)
                    return
                target = web_root.joinpath(*relative.parts).resolve()
                if not target.is_relative_to(web_root) or not target.is_file():
                    self.send_error(404)
                    return
                suffix = relative.suffix.lower()
                compressible = suffix in PRECOMPRESSED_ASSET_TYPES
                encoding = None
                if compressible:
                    target, encoding = select_asset_encoding(target, web_root, self.headers.get_all("Accept-Encoding", []))
                    if target is None:
                        self.send_response(406)
                        self.send_header("Vary", "Accept-Encoding")
                        self.send_header("Content-Length", "0")
                        self.end_headers()
                        return
                source = target.open("rb")
            except (OSError, RuntimeError, ValueError):
                self.send_error(404)
                return
            with source:
                metadata = os.fstat(source.fileno())
                cache_control, etag = asset_cache_headers(relative, metadata, encoding)
                not_modified = etag_matches(self.headers.get_all("If-None-Match", []), etag)
                self.send_response(304 if not_modified else 200)
                self.send_header("Cache-Control", cache_control)
                self.send_header("ETag", etag)
                if compressible:
                    self.send_header("Vary", "Accept-Encoding")
                if not_modified:
                    self.end_headers()
                    return
                self.send_header("Content-Type", SPECIAL_TYPES.get(suffix) or
                                 mimetypes.guess_type(relative.name)[0] or "application/octet-stream")
                if encoding is not None:
                    self.send_header("Content-Encoding", encoding)
                self.send_header("Content-Length", str(metadata.st_size))
                self.send_header("X-Content-Type-Options", "nosniff")
                self.end_headers()
                if self.command == "GET":
                    self.connection.settimeout(settings["asset_idle_timeout_seconds"])
                    shutil.copyfileobj(source, self.wfile)

        def do_POST(self):
            path = self.path.partition("?")[0]
            if path == STATUS_PATH:
                self.send_error(405)
                return
            if self.path != DIALOGUE_PATH:
                self.api_reason = "INVALID_REQUEST"
                self.send_error(404)
                return
            status, code, reply = self.dialogue(time.monotonic() + settings["timeout_seconds"])
            self.api_reason = disabled_reason if code == "AI_DISABLED" else code
            if reply is None:
                reply = {"reply_text": settings["messages"][code], "intent": "error", "clue_ids": [],
                         "branch_id": "", "needs_clarification": False, "error_code": code}
            self.send_api_json(status, reply, "online" if status == 200 else "offline")

        def send_api_json(self, status, body, mode=None):
            content = json.dumps(body, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(content)))
            if mode is not None:
                self.send_header("X-Magic-Mode", mode)
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(content)

        def dialogue(self, deadline):
            try:
                raw = gateway.read_post_body(self, deadline=deadline)
            except (ValueError, OSError):
                return 400, "INVALID_REQUEST", None
            if transport is None:
                return 503, "AI_DISABLED", None
            session = self.headers.get("X-Magic-Session-ID", "")
            if self.headers.get_content_type() != "application/json" or not SESSION_ID.fullmatch(session):
                return 400, "INVALID_REQUEST", None
            try:
                request = json.loads(raw)
            except (ValueError, RecursionError):
                return 400, "INVALID_REQUEST", None
            followup_context = None
            if isinstance(request, dict) and request.get("dialogue_mode") == "followup":
                try:
                    followup_context, _, _, _ = web_gameplay.prepare_request(
                        request, gameplay, settings["max_input_chars"])
                except web_policy.QuotaExceeded:
                    return 429, "RATE_LIMITED", None
                except (ValueError, TypeError, IndexError, KeyError, OverflowError, RecursionError):
                    return 400, "INVALID_REQUEST", None
                fast = web_followup.fast_reply(request, followup_context["input"],
                                               followups[request["case_id"]], followup_policy)
                if fast is not None:
                    try:
                        quotas.admit(session, timeout=followup_policy["fast_quota_timeout_seconds"])
                    except (web_policy.QuotaExceeded, sqlite3.Error):
                        return 429, "RATE_LIMITED", None
                    LOGGER.info("[AI] path=/api/dialogue route=fast clue_id=%s", (fast["clue_ids"] or ["-"])[0])
                    return 200, "FOLLOWUP_FAST", fast
                deadline = min(deadline, time.monotonic() + followup_policy["timeout_seconds"])
            if not capacity.acquire(blocking=False):
                if followup_context is not None:
                    return followup_fallback(request)
                return 429, "RATE_LIMITED", None
            try:
                future = self.server.workers.submit(run_dialogue, request, session, deadline, followup_context)
            except RuntimeError:
                capacity.release()
                if followup_context is not None:
                    return followup_fallback(request)
                return 502, "UPSTREAM_INVALID_OR_UNAVAILABLE", None
            future.add_done_callback(lambda _: capacity.release())
            try:
                return future.result(timeout=max(0, deadline - time.monotonic()))
            except FutureTimeout:
                if followup_context is not None:
                    return followup_fallback(request)
                return 504, "UPSTREAM_TIMEOUT", None

    return StudioServer(address, Handler, settings["concurrent_requests"])


def main():
    logging.basicConfig(level=logging.INFO, format="%(message)s", stream=sys.stdout)
    state = Path(os.environ.get("MAGIC_AI_STATE_DIR", str(ROOT / ".tools/modelscope-ai-state")))
    if state.resolve().is_relative_to((ROOT / "site").resolve()):
        raise SystemExit("MAGIC_AI_STATE_DIR must be outside the public site")
    with create_server(("0.0.0.0", 7860), ROOT / "site", db_path=state / "quota.sqlite3") as server:
        server.serve_forever()


if __name__ == "__main__":
    main()
