"""Loopback acceptance for the five authored routes and the one-shot model."""
from concurrent.futures import ThreadPoolExecutor
import json
import logging
import math
from pathlib import Path
import re
import statistics
import sys
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT), str(ROOT / "tests/people")]
from test_web_gateway import WebGatewayTests, gameplay_body
from server.ai import web_followup, web_gameplay


def request(case_id, text):
    return gameplay_body("followup", "reveal_clue", [case_id + "_followup"], case_id=case_id, input_text=text)


def post(base, body, index):
    message = json.dumps(body, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(base + "/api/dialogue", data=message, headers={
        "X-Magic-Session-ID": f"fixtureSession{index:06d}", "Content-Type": "application/json",
    }, method="POST")
    start = time.perf_counter()
    with urllib.request.urlopen(req, timeout=8) as response:
        result = json.load(response)
        assert response.status == 200 and result["error_code"] in ("", "FOLLOWUP_RETRY")
    return result, (time.perf_counter() - start) * 1000


def metrics(times):
    assert times
    ranked = sorted(times)
    return {"n": len(times), "p50_ms": round(statistics.median(times), 2),
            "p95_ms": round(ranked[math.ceil(0.95 * len(times)) - 1], 2),
            "max_ms": round(ranked[-1], 2)}


def classify(result, case):
    if result["clue_ids"]:
        assert result["clue_ids"] == [case["clue_id"]] and result["reply_text"] == case["clue_reply"]
        return "clue"
    if result["reply_text"] in {line["reply"] for line in case["smalltalk"]}:
        return "smalltalk"
    return "model"


def authored(test, cases):
    document = (ROOT / "docs/live-dialogue-evaluation.md").read_text(encoding="utf-8")
    rows = re.findall(r"^\| (fixed_[a-z_]+) \| (clue|model|smalltalk) \| (.+?) \|$", document, re.M)
    legacy = json.loads((ROOT / "tests/live/plan.example.json").read_text(encoding="utf-8"))["turns"]
    assert len(rows) == 25 and len(legacy) == 14
    test.classification = "clarify"
    test.reply = "我还得慢慢想一想。"
    base = test.start_app()
    elapsed, totals, historical = [], {}, {}
    for i, (case_id, expected, question) in enumerate(rows, start=1):
        before = len(test.calls)
        result, ms = post(base, request(case_id, question), i)
        actual = classify(result, cases[case_id])
        assert actual == expected, (case_id, question, actual, expected)
        assert len(test.calls) - before == int(expected == "model")
        totals.setdefault(case_id, {"clue": 0, "smalltalk": 0, "model": 0})[actual] += 1
        if actual != "model":
            elapsed.append(ms)
    assert max(elapsed) < 100, metrics(elapsed)
    i = len(rows) + 1
    for case_id, case in cases.items():
        counts = {"clue": 0, "smalltalk": 0, "model": 0}
        for row in legacy:
            result, _ = post(base, request(case_id, row["text"]), i)
            counts[classify(result, case)] += 1
            i += 1
        assert counts["clue"] == 0, (case_id, counts)
        historical[case_id] = counts
    return {"cases": totals, "legacy_cross_check": historical, "fast_latency": metrics(elapsed)}


def spoken_cases(test, cases):
    corpus = json.loads((ROOT / "tests/web/modelscope_followup_spoken.json").read_text(encoding="utf-8"))
    assert set(corpus) == set(cases)
    _, registered, _ = web_gameplay.load_catalogs()
    _, policy, _ = web_followup.load_catalogs(registered)
    counts, crossed = {}, 0
    base = test.start_app()
    calls = len(test.calls)
    index = 1000
    for authored_case, questions in corpus.items():
        assert isinstance(questions, list) and len(questions) == len(set(questions)) == 15
        assert all(isinstance(question, str) and 0 < len(question) <= 80 for question in questions)
        counts[authored_case] = 0
        for question in questions:
            index += 1
            body = request(authored_case, question)
            direct = web_followup.fast_reply(body, question, cases[authored_case], policy)
            if direct and direct["intent"] == "reveal_clue":
                real, _ = post(base, body, index)
                assert classify(real, cases[authored_case]) == "clue" and not real["error_code"]
                counts[authored_case] += 1
            for other, row in cases.items():
                if other != authored_case:
                    crossed += 1
                    wrong = web_followup.fast_reply(request(other, question), question, row, policy)
                    assert not wrong or not wrong["clue_ids"], (authored_case, other, question)
    assert all(count >= 14 for count in counts.values()), counts
    assert len(test.calls) == calls
    return {"matched": counts, "per_case": 15, "cross_pairs": crossed, "cross_leaks": 0}


def typical_request(case_id, question):
    case = json.loads((ROOT / "data/cases" / (case_id + ".json")).read_text(encoding="utf-8"))
    body = request(case_id, question)
    asked = [step[0] for step in case["questions"]]
    gained = {item for answer in asked for item in answer["evidence_ids"]}
    kinds = {"fact": "fact", "testimony": "statement"}
    body["current_dialogue"] = [{"speaker": "npc", "text": answer["answer"]} for answer in asked]
    body["dialogue_sources"] = [
        {"source_id": "case:" + item["id"], "kind": kinds[item["type"]], "text": item["text"]}
        for item in case["evidence"] if item["id"] in gained and item["type"] in kinds
    ]
    return body


def model(test, case, label, delay, deny_thinking=False, non_json=False, http_status=200, body_stall=0):
    count = 5
    test.classification = "clarify"
    test.reply = "我还得慢慢想一想。"
    test.generate_delay = delay
    test.refuse_thinking = deny_thinking
    test.followup_non_json = non_json
    test.followup_body_stall = body_stall
    test.generate_http_status = http_status
    before = len(test.calls)
    first_base = test.start_app()
    bases = [first_base] * count
    if deny_thinking:
        bases[1:] = [test.start_app() for _ in range(count - 1)]
    offset = {"normal": 100, "thinking_rejected": 200, "non_json": 300, "timeout": 400,
              "http_401": 500, "partial_body_stall": 600}[label]
    question = "你现在愿意先整理一下思路吗？"
    with test.assertLogs("magicstore.web", logging.INFO) as logs, ThreadPoolExecutor(max_workers=count) as workers:
        body = typical_request("fixed_invitation", question)
        results = list(workers.map(lambda i: post(bases[i], body, offset + i), range(count)))
        # The handler can return the fallback just before a timed-out worker logs.
        log_deadline = time.monotonic() + 1
        expected_logs = count * (2 if deny_thinking else 1)
        while (sum("followup_upstream" in line for line in logs.output) < expected_logs
               and time.monotonic() < log_deadline):
            time.sleep(0.01)
    fallback = non_json or label in ("timeout", "http_401", "partial_body_stall")
    expected = case["fallback"] if fallback else test.reply
    assert all(row["reply_text"] == expected and row["clue_ids"] == []
               and row["error_code"] == ("FOLLOWUP_RETRY" if fallback else "") for row, _ in results), label
    calls = test.calls[before:]
    assert len(calls) == count * (2 if deny_thinking else 1), (label, len(calls))
    for path, _, body in calls:
        assert path == "/v1/chat/completions"
        assert body["max_tokens"] == 120 and body["temperature"] == 0.7
        assert body.get("thinking") in (None, {"type": "disabled"})
    assert sum("thinking" in call[2] for call in calls) == count
    log_text = "\n".join(logs.output)
    assert test.environment["DEEPSEEK_API_KEY"] not in log_text and question not in log_text
    http_times = [int(ms) for ms in re.findall(
        r"method=POST path=/api/dialogue status=200 elapsed_ms=(\d+)", log_text)]
    assert len(http_times) == count
    if label in ("timeout", "partial_body_stall"):
        assert "reason=timeout" in log_text
        assert max(http_times) < 5300, (label, http_times, metrics([ms for _, ms in results]))
    if label == "http_401":
        assert "status=401 provider_code=invalid_request_error provider_type=authentication_error" in log_text
    if deny_thinking:
        assert log_text.count("retried=false retry=true") == log_text.count("retried=true retry=false") == count
    tokens = sorted({(int(n), source) for n, source in re.findall(
        r"prompt_tokens=(\d+) prompt_tokens_source=(\w+)", log_text)})
    return {**metrics([ms for _, ms in results]), "gateway_latency": metrics(http_times),
            "upstream_calls": len(calls),
            "prompt_tokens": [{"value": n, "source": source} for n, source in tokens]}


def main():
    cases = json.loads((ROOT / "data/ai/followup_fast.json").read_text(encoding="utf-8"))["cases"]
    test = WebGatewayTests()
    test.setUp()
    try:
        report = authored(test, cases)
        report["spoken"] = spoken_cases(test, cases)
        report["models"] = {label: model(test, cases["fixed_invitation"], label, delay, **options)
                            for label, delay, options in (
                                ("normal", 2, {}),
                                ("thinking_rejected", 2, {"deny_thinking": True}),
                                ("non_json", 0, {"non_json": True}),
                                ("timeout", 6, {}),
                                ("http_401", 0, {"http_status": 401}),
                                ("partial_body_stall", 1.5, {"body_stall": 6}),
                            )}
        print(json.dumps(report, ensure_ascii=False, indent=2))
    finally:
        test.doCleanups()


if __name__ == "__main__":
    main()
