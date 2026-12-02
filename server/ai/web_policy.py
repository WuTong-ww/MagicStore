"""Configuration, quotas and the DeepSeek transport for the public dialogue route."""
from __future__ import annotations

import hashlib
import json
import os
import re
import socket
import sqlite3
import ssl
import threading
import time
import urllib.error
import urllib.request
from contextlib import closing
from datetime import datetime, timezone
from http.client import HTTPException
from pathlib import Path
from urllib.parse import urlsplit

from . import gateway, web_followup

ROOT = gateway.ROOT
DEEPSEEK_ENV = ("DEEPSEEK_API_KEY", "DEEPSEEK_BASE_URL", "DEEPSEEK_MODEL")
MESSAGE_CODES = {"AI_DISABLED", "RATE_LIMITED", "UPSTREAM_TIMEOUT", "UPSTREAM_INVALID_OR_UNAVAILABLE", "INVALID_REQUEST"}
COUNTS = {"max_input_chars", "concurrent_requests", "per_session_minute", "per_session_day", "site_day",
          "max_output_tokens"}


class QuotaExceeded(Exception):
    pass


def status_probe_valid(value):
    fields = {"interval_seconds", "timeout_seconds", "max_tokens", "prompt", "public_model_names"}
    return (isinstance(value, dict) and set(value) == fields
            and type(value["interval_seconds"]) is int and value["interval_seconds"] >= 600
            and type(value["timeout_seconds"]) in (int, float) and 0 < value["timeout_seconds"] <= 3
            and type(value["max_tokens"]) is int and value["max_tokens"] == 1
            and isinstance(value["prompt"], str) and 0 < len(value["prompt"].strip()) <= 20
            and isinstance(value["public_model_names"], list) and bool(value["public_model_names"])
            and all(isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}", name)
                    for name in value["public_model_names"]))


def settings_valid(value):
    required = COUNTS | {"version", "timeout_seconds", "asset_idle_timeout_seconds", "messages", "temperature",
                         "status_probe"}
    if not isinstance(value, dict) or set(value) != required:
        return False
    if not all(type(value[key]) is int and value[key] > 0 for key in COUNTS | {"version"}):
        return False
    messages = value["messages"]
    return (value["version"] == 1
            and value["max_input_chars"] <= 120 and value["max_output_tokens"] <= 400
            and value["per_session_minute"] <= 6 and value["per_session_day"] <= 80
            and type(value["timeout_seconds"]) in (int, float) and 0 < value["timeout_seconds"] <= 8
            and type(value["asset_idle_timeout_seconds"]) is int
            and value["timeout_seconds"] <= value["asset_idle_timeout_seconds"] <= 120
            and type(value["temperature"]) in (int, float) and 0 <= value["temperature"] <= 2
            and status_probe_valid(value["status_probe"])
            and isinstance(messages, dict) and set(messages) == MESSAGE_CODES
            and all(isinstance(text, str) and text.strip() for text in messages.values()))


def load_settings():
    value = json.loads((ROOT / "data/ai/web_gateway.json").read_text(encoding="utf-8"))
    if "MAGIC_AI_SITE_DAILY_LIMIT" in os.environ:
        try:
            value["site_day"] = int(os.environ["MAGIC_AI_SITE_DAILY_LIMIT"])
        except ValueError:
            raise ValueError("invalid MAGIC_AI_SITE_DAILY_LIMIT") from None
    if not settings_valid(value):
        raise ValueError("invalid web gateway settings")
    return value


def deepseek_environment():
    return {name: os.environ.get(name, "").strip() for name in DEEPSEEK_ENV}


def deepseek_settings(environment=None):
    environment = deepseek_environment() if environment is None else environment
    key, url, model = (environment[name] for name in DEEPSEEK_ENV)
    if not (key and url and model):
        return None
    endpoint = gateway.api_endpoint_policy().normalize_chat_url(url)
    if not endpoint["success"] or not endpoint["url"]:
        raise ValueError("invalid DEEPSEEK_BASE_URL")
    parts = urlsplit(endpoint["url"])
    if parts.scheme != "https" and parts.hostname not in {"127.0.0.1", "::1", "localhost"}:
        raise ValueError("DEEPSEEK_BASE_URL requires HTTPS outside loopback")
    if not key.isascii() or any(not 33 <= ord(char) <= 126 for char in key):
        raise ValueError("invalid DEEPSEEK_API_KEY format")
    return {"key": key, "url": endpoint["url"], "model": model}


def prepare_web_request(request, topics, max_input_chars):
    if not isinstance(request, dict) or not isinstance(request.get("input_text"), str):
        raise ValueError("invalid input")
    if len(request["input_text"]) > max_input_chars:
        raise QuotaExceeded
    if "custom_topics" in request:
        raise ValueError("public dialogue requires a server topic catalog")
    context = gateway.prepare_request(request, topics)
    allowlists = {}
    for name in ("allowed_intents", "allowed_clue_ids", "allowed_branch_ids"):
        if name in request:
            values = request[name]
            if not isinstance(values, list) or not all(isinstance(item, str) for item in values):
                raise ValueError("invalid allowlist")
            allowlists[name] = set(values)
    effects = request["allowed_effects"]
    if "allowed_intents" in allowlists and set(effects) - allowlists["allowed_intents"]:
        raise ValueError("intent outside request allowlist")
    for intent, effect in effects.items():
        topic = topics.get(intent, {}) if intent != "clarify" else {}
        clues, branch = set(effect["clue_ids"]), effect["branch_id"]
        if clues - set(topic.get("clue_ids", [])) or (branch and branch != topic.get("branch_id")):
            raise ValueError("effect outside server catalog")
        if ("allowed_clue_ids" in allowlists and clues - allowlists["allowed_clue_ids"]
                or branch and "allowed_branch_ids" in allowlists and branch not in allowlists["allowed_branch_ids"]):
            raise ValueError("effect outside request allowlist")
    return context


class Quotas:
    """Single Studio replica, backed by SQLite so a same-day restart preserves quotas."""
    def __init__(self, path: Path, settings):
        self.path = path
        self.settings = settings
        path.parent.mkdir(parents=True, exist_ok=True)
        with closing(self.connect()) as db, db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS daily (
                    day TEXT, bucket TEXT, count INTEGER NOT NULL, PRIMARY KEY(day, bucket)
                );
                CREATE TABLE IF NOT EXISTS recent (at REAL NOT NULL, session TEXT NOT NULL);
                CREATE INDEX IF NOT EXISTS recent_time ON recent(at);
                CREATE INDEX IF NOT EXISTS recent_session ON recent(session);
            """)

    def connect(self, timeout=1.0):
        return sqlite3.connect(self.path, timeout=timeout)

    @staticmethod
    def count(db, day, bucket):
        row = db.execute("SELECT count FROM daily WHERE day = ? AND bucket = ?", (day, bucket)).fetchone()
        return row[0] if row else 0

    @staticmethod
    def increment(db, day, bucket):
        db.execute("""
            INSERT INTO daily VALUES (?, ?, 1)
            ON CONFLICT(day, bucket) DO UPDATE SET count = count + 1
        """, (day, bucket))

    def admit(self, session, *, timeout=1.0):
        session = hashlib.sha256(session.encode("ascii")).hexdigest()
        with closing(self.connect(timeout)) as db, db:
            db.execute("BEGIN IMMEDIATE")
            now = time.time()
            day = datetime.fromtimestamp(now, timezone.utc).date().isoformat()
            db.execute("DELETE FROM recent WHERE at <= ?", (now - 60,))
            db.execute("DELETE FROM daily WHERE day < ?", (day,))
            recent = db.execute("SELECT COUNT(*) FROM recent WHERE session = ?", (session,)).fetchone()[0]
            if (recent >= self.settings["per_session_minute"]
                    or self.count(db, day, session) >= self.settings["per_session_day"]
                    or self.count(db, day, "dialogue") >= self.settings["site_day"]
                    or self.count(db, day, "upstream") >= self.settings["site_day"]):
                raise QuotaExceeded
            self.increment(db, day, session)
            self.increment(db, day, "dialogue")
            db.execute("INSERT INTO recent VALUES (?, ?)", (now, session))

    def admit_upstream(self):
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            day = datetime.now(timezone.utc).date().isoformat()
            if self.count(db, day, "upstream") >= self.settings["site_day"]:
                raise QuotaExceeded
            self.increment(db, day, "upstream")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # urllib's redirect handler closes the reply if it follows a redirect.
        # Rejection leaves the HTTPError response for the caller to close.
        return None


def read_upstream_body(response, deadline):
    data = bytearray()
    while len(data) <= gateway.MAX_BODY:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError
        # A partially received body gets only the remaining request budget.
        raw = getattr(getattr(response, "fp", None), "raw", None)
        socket_ref = getattr(raw, "_sock", None)
        if socket_ref is not None:
            socket_ref.settimeout(remaining)
        # A buffered read of the entire response can remain blocked as long as
        # the peer keeps delivering a byte before each socket inactivity timeout.
        chunk = response.read1(min(8192, gateway.MAX_BODY + 1 - len(data)))
        if time.monotonic() >= deadline:
            raise TimeoutError
        if not chunk:
            return bytes(data)
        data.extend(chunk)
    raise ValueError("upstream response too large")


def contains_key(value, key):
    if isinstance(value, str):
        return key in value
    if isinstance(value, dict):
        return any(key in field or contains_key(item, key) for field, item in value.items())
    if isinstance(value, list):
        return any(contains_key(item, key) for item in value)
    return False


def read_error_detail(error, deadline):
    try:
        payload = json.loads(read_upstream_body(error.fp, deadline))
    except TimeoutError:
        raise
    except (ValueError, OSError, HTTPException, RecursionError):
        return {}
    detail = payload.get("error") if isinstance(payload, dict) else None
    return detail if isinstance(detail, dict) else {}


def thinking_unsupported(error, deadline):
    return error.code in (400, 422) and thinking_detail_unsupported(read_error_detail(error, deadline))


def thinking_detail_unsupported(detail):
    code = detail.get("code")
    if detail.get("param") == "thinking" and code in ("unknown_parameter", "unsupported_parameter", "unrecognized_parameter"):
        return True
    message = detail.get("message")
    return (isinstance(message, str) and bool(re.search(r"\bthinking\b", message, re.I))
            and bool(re.search(r"unsupported|not supported|unknown|unrecognized|unexpected|不支持|未知参数", message, re.I)))


def probe_network_failure(error):
    if isinstance(error, TimeoutError):
        return "timeout"
    if isinstance(error, socket.gaierror):
        return "dns"
    if isinstance(error, ssl.SSLError):
        return "tls"
    return "http_502"


class DeepSeekTransport:
    def __init__(self, provider, settings, quotas, logger):
        self.provider = provider
        self.settings = settings
        self.quotas = quotas
        self.logger = logger
        transport = json.loads((ROOT / "data/ai/case_transport.json").read_text(encoding="utf-8"))
        self.thinking = transport["families"]["deepseek"]["parameters"]["thinking"]
        if self.thinking != {"type": "disabled"}:
            raise ValueError("invalid DeepSeek thinking policy")
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        context.load_default_certs()
        self.opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=context), NoRedirect())
        self.thinking_rejected = threading.Event()
        self.status_lock = threading.Lock()
        self.status_result = "not_checked"
        self.status_running = False
        self.next_status_probe = 0.0

    def upstream_status(self):
        probe = self.settings["status_probe"]
        with self.status_lock:
            started = time.monotonic()
            if self.status_running or started < self.next_status_probe:
                return self.status_result
            self.status_running = True

        deadline = started + probe["timeout_seconds"]
        completed = threading.Event()

        def finish(result):
            with self.status_lock:
                now = time.monotonic()
                self.status_result = result if now < deadline else "timeout"
                self.next_status_probe = now + probe["interval_seconds"]
                self.status_running = False
                completed.set()

        def check():
            try:
                result = self.probe(deadline)
            except Exception:
                # Never let a provider exception reach the thread's stderr.
                result = "http_502"
            finish(result)

        # DNS lookup can outlast a socket timeout. Bound the HTTP handler's
        # wait separately and keep a single probe in flight until it exits.
        try:
            threading.Thread(target=check, daemon=True).start()
        except RuntimeError:
            finish("http_502")
        completed.wait(max(0, deadline - time.monotonic()))
        with self.status_lock:
            if not completed.is_set():
                self.status_result = "timeout"
            return self.status_result

    def probe(self, deadline):
        config = self.settings["status_probe"]
        body = {"model": self.provider["model"], "max_tokens": config["max_tokens"],
                "messages": [{"role": "user", "content": config["prompt"]}]}
        try:
            self.quotas.admit_upstream()
            with self.open_request(body, deadline) as response:
                if response.status != 200:
                    return f"http_{response.status}"
                payload = json.loads(read_upstream_body(response, deadline))
            choices = payload.get("choices") if isinstance(payload, dict) else None
            if (isinstance(choices, list) and choices and isinstance(choices[0], dict)
                    and isinstance(choices[0].get("message"), dict)):
                return "ok"
            return "http_502"
        except QuotaExceeded:
            return "not_checked"
        except urllib.error.HTTPError as error:
            with error:
                return f"http_{error.code}"
        except urllib.error.URLError as error:
            return probe_network_failure(error.reason)
        except (OSError, ValueError, sqlite3.Error) as error:
            return probe_network_failure(error)
        except (HTTPException, RecursionError):
            return "http_502"

    def call(self, body, deadline, stage):
        # The configured endpoint is DeepSeek-compatible even if its model id
        # uses a provider alias. Keep only the OpenAI fields and DeepSeek switch.
        body.pop("enable_thinking", None)
        body.pop("reasoning_effort", None)
        body.pop("chat_template_kwargs", None)
        body.pop("thinking", None)
        body["max_tokens"] = self.settings["max_output_tokens"]
        if stage == "generate":
            body["temperature"] = self.settings["temperature"]
        if not self.thinking_rejected.is_set():
            body["thinking"] = self.thinking
        try:
            return self.exchange(body, deadline)
        except urllib.error.HTTPError as error:
            with error:
                if "thinking" not in body or not thinking_unsupported(error, deadline):
                    raise
            if not self.thinking_rejected.is_set():
                self.thinking_rejected.set()
                self.logger.warning("code=THINKING_UNSUPPORTED")
            body.pop("thinking")
            return self.exchange(body, deadline)

    def call_followup(self, messages, policy, deadline):
        body = {"model": self.provider["model"], "messages": messages, "max_tokens": policy["max_tokens"],
                "temperature": policy["temperature"], "response_format": {"type": "json_object"}}
        if not self.thinking_rejected.is_set():
            body["thinking"] = self.thinking
        labels = policy["provider_error_labels"]
        estimate = sum(len(message["content"].encode("utf-8")) for message in messages)
        credential = self.provider["key"]
        for retried in (False, True):
            started = time.monotonic()
            attempt_deadline = min(deadline, started + policy["timeout_seconds"])
            status, kind, detail, retry = "-", "ok", {}, False
            prompt_tokens, source = estimate, "utf8_estimate"
            result, audit_reason = None, ""
            try:
                self.quotas.admit_upstream()
                with self.open_request(body, attempt_deadline) as response:
                    status = response.status
                    response_bytes = read_upstream_body(response, attempt_deadline)
                try:
                    payload = json.loads(response_bytes)
                except ValueError:
                    payload = None
                usage = payload.get("usage") if isinstance(payload, dict) else None
                reported = usage.get("prompt_tokens") if isinstance(usage, dict) else None
                if type(reported) is int and reported >= 0:
                    prompt_tokens, source = reported, "provider"
                used = usage.get("completion_tokens") if isinstance(usage, dict) else None
                if type(used) is int and used > policy["max_tokens"]:
                    raise ValueError("follow-up completion exceeds token budget")
                result = (web_followup.parse_model_text(response_bytes.decode("utf-8")) if payload is None
                          else web_followup.parse_completion(payload))
                if result is None:
                    kind, audit_reason = "invalid_response", "parse"
                elif contains_key(result, credential):
                    kind, audit_reason, result = "invalid_response", "banned_word", None
            except urllib.error.HTTPError as error:
                status, kind = error.code, "http_failure"
                with error:
                    try:
                        detail = read_error_detail(error, attempt_deadline)
                    except TimeoutError:
                        kind = "timeout"
                retry = (not retried and "thinking" in body and status in (400, 422)
                         and thinking_detail_unsupported(detail) and time.monotonic() < deadline)
            except urllib.error.URLError as error:
                kind = probe_network_failure(error.reason)
            except (TimeoutError, OSError, HTTPException) as error:
                kind = probe_network_failure(error)
            except QuotaExceeded:
                kind = "rate_limited"
            except (ValueError, TypeError, IndexError, KeyError, RecursionError, sqlite3.Error):
                kind, audit_reason, result = "invalid_response", "parse", None
            code = detail.get("code")
            error_type = detail.get("type")
            self.logger.info(
                "[AI] followup_upstream status=%s provider_code=%s provider_type=%s elapsed_ms=%d "
                "retried=%s retry=%s reason=%s prompt_tokens=%d prompt_tokens_source=%s",
                status, code if code in labels and credential not in code else "-",
                error_type if error_type in labels and credential not in error_type else "-",
                round((time.monotonic() - started) * 1000), str(retried).lower(), str(retry).lower(),
                kind, prompt_tokens, source)
            if not retry:
                return result, audit_reason
            self.thinking_rejected.set()
            body.pop("thinking")
        return None, ""

    def open_request(self, body, deadline):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError
        key = self.provider["key"]
        req = urllib.request.Request(self.provider["url"], data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
                                     headers={"Content-Type": "application/json", "Authorization": "Bearer " + key},
                                     method="POST")
        return self.opener.open(req, timeout=remaining)

    def exchange(self, body, deadline):
        if time.monotonic() >= deadline:
            raise TimeoutError
        self.quotas.admit_upstream()
        key = self.provider["key"]
        try:
            with self.open_request(body, deadline) as response:
                response_bytes = read_upstream_body(response, deadline)
        except urllib.error.URLError as error:
            if isinstance(error.reason, TimeoutError):
                raise TimeoutError from None
            raise
        response_data = json.loads(response_bytes)
        usage = response_data.get("usage") if isinstance(response_data, dict) else None
        completion_tokens = usage.get("completion_tokens") if isinstance(usage, dict) else None
        if type(completion_tokens) is int and completion_tokens > self.settings["max_output_tokens"]:
            raise ValueError("upstream exceeded the output budget")
        result = gateway.model_request_policy().chat_object(response_data)
        if contains_key(result, key):
            raise ValueError("upstream echoed credential")
        return result
