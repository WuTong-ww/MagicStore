"""Rules and public prompt projection for the optional fixed-case follow-up."""
from __future__ import annotations

import json
import re
import unicodedata

from . import gateway

ROOT = gateway.ROOT
FAST_PATH = "data/ai/followup_fast.json"
MODEL_PATH = "data/ai/followup_model.json"
PUBLIC_LINES_PATH = "data/ai/followup_public_lines.json"


def short_text(value, limit):
    return (isinstance(value, str) and 0 < len(value.strip()) <= limit
            and not any(0xD800 <= ord(ch) <= 0xDFFF for ch in value))


def text_list(value, minimum, maximum, length):
    return (isinstance(value, list) and minimum <= len(value) <= maximum
            and all(short_text(text, length) for text in value))


def fast_valid(value, registered):
    if (not isinstance(value, dict) or set(value) != {"version", "cases"}
            or type(value["version"]) is not int or value["version"] != 1
            or not isinstance(value["cases"], dict) or set(value["cases"]) != set(registered)):
        return False
    for case_id, row in value["cases"].items():
        if (not isinstance(row, dict)
                or set(row) != {"clue_id", "clue_reply", "trigger_groups", "smalltalk",
                                "fallback", "persona", "blocked_fact_keywords"}
                or row["clue_id"] != registered[case_id]["clue_id"]
                or not short_text(row["clue_reply"], gateway.MAX_REPLY)
                or not short_text(row["fallback"], 60)
                or not text_list(row["persona"], 3, 5, 80)
                or not text_list(row["blocked_fact_keywords"], 1, 40, 48)
                or not isinstance(row["trigger_groups"], list) or not 1 <= len(row["trigger_groups"]) <= 5
                or not all(text_list(group, 1, 20, 32) for group in row["trigger_groups"])
                or not isinstance(row["smalltalk"], list) or not 3 <= len(row["smalltalk"]) <= 5):
            return False
        for line in row["smalltalk"]:
            if (not isinstance(line, dict) or set(line) != {"keywords", "reply"}
                    or not text_list(line["keywords"], 1, 20, 32) or not short_text(line["reply"], 60)):
                return False
    return True


def model_valid(value):
    names = {"version", "max_tokens", "temperature", "timeout_seconds", "max_reply_chars",
             "public_line_limit", "persona_heading", "public_heading", "prohibitions",
             "reply_schema", "blocked_words", "no_clue_phrases", "provider_error_labels",
             "question_markers", "fast_quota_timeout_seconds", "concrete_claim_markers"}
    return (isinstance(value, dict) and set(value) == names and value["version"] == 1
            and type(value["max_tokens"]) is int and value["max_tokens"] == 120
            and value["temperature"] == 0.7 and value["timeout_seconds"] == 5
            and type(value["max_reply_chars"]) is int and value["max_reply_chars"] == 60
            and type(value["public_line_limit"]) is int and 1 <= value["public_line_limit"] <= 12
            and short_text(value["persona_heading"], 40) and short_text(value["public_heading"], 40)
            and text_list(value["prohibitions"], 3, 5, 80)
            and isinstance(value["reply_schema"], dict) and set(value["reply_schema"]) == {"intent", "reply_text"}
            and value["reply_schema"]["intent"] == "clarify"
            and short_text(value["reply_schema"]["reply_text"], 80)
            and text_list(value["blocked_words"], 1, 60, 64)
            and text_list(value["no_clue_phrases"], 1, 60, 64)
            and text_list(value["question_markers"], 1, 30, 12)
            and text_list(value["concrete_claim_markers"], 1, 60, 32)
            and type(value["fast_quota_timeout_seconds"]) in (int, float)
            and 0 < value["fast_quota_timeout_seconds"] <= 0.05
            and text_list(value["provider_error_labels"], 1, 60, 64))


def public_lines_valid(value, case_ids):
    if not isinstance(value, dict) or set(value) != set(case_ids):
        return False
    for row in value.values():
        if (not isinstance(row, dict) or set(row) != {"answers", "evidence"}
                or not text_list(row["answers"], 1, 30, 500)
                or not isinstance(row["evidence"], dict) or not row["evidence"]):
            return False
        for entry in row["evidence"].values():
            if (not isinstance(entry, dict) or set(entry) != {"text", "kind"}
                    or entry["kind"] not in ("fact", "statement", "hypothesis")
                    or not short_text(entry["text"], 500)):
                return False
    return True


def compile_public_lines(root, cases):
    records = {}
    for case_id, route in cases.items():
        case = json.loads((root / "data/cases" / (case_id + ".json")).read_text(encoding="utf-8"))
        clue = case["followup_clue"]
        if (case["id"] != case_id or clue["clue_id"] != route["clue_id"]
                or clue["statement"] != route["clue_reply"]):
            raise ValueError("mismatched authored follow-up clue")
        kinds = {"fact": "fact", "testimony": "statement", "misleading": "hypothesis"}
        records[case_id] = {
            "answers": [q["answer"] for step in case["questions"] for q in step],
            "evidence": {item["id"]: {"text": item["text"], "kind": kinds[item["type"]]}
                         for item in case["evidence"] if item["type"] in kinds},
        }
    if not public_lines_valid(records, cases):
        raise ValueError("invalid authored public follow-up lines")
    return records


def load_catalogs(registered):
    fast = json.loads((ROOT / FAST_PATH).read_text(encoding="utf-8"))
    model = json.loads((ROOT / MODEL_PATH).read_text(encoding="utf-8"))
    if not fast_valid(fast, registered) or not model_valid(model):
        raise ValueError("invalid follow-up policy")
    cases = fast["cases"]
    packaged = ROOT / PUBLIC_LINES_PATH
    lines = json.loads(packaged.read_text(encoding="utf-8")) if packaged.is_file() else compile_public_lines(ROOT, cases)
    if not public_lines_valid(lines, cases):
        raise ValueError("invalid public follow-up lines")
    return cases, model, lines


def folded(value):
    return "".join(ch for ch in unicodedata.normalize("NFKC", value).casefold()
                   if not ch.isspace() and not unicodedata.category(ch).startswith("P"))


def matches(text, keywords):
    return any(term in text for term in map(folded, keywords) if term)


def fast_reply(request, player_text, row, policy):
    text = folded(player_text)
    if not request.get("topic_id") and not matches(text, policy["no_clue_phrases"]):
        for clause in re.findall(r"[^。！？?!；;\n]+[！？?!]?", player_text):
            segment = folded(clause)
            if ((clause.endswith(("?", "？")) or matches(segment, policy["question_markers"]))
                    and all(matches(segment, group) for group in row["trigger_groups"])):
                return reply(request, "reveal_clue", row["clue_reply"])
    for line in row["smalltalk"]:
        if matches(text, line["keywords"]):
            return reply(request, "clarify", line["reply"])
    return None


def public_sources(context, lines, limit):
    sources = []
    for item in context["dialogue_sources"][-80:]:
        if not isinstance(item, dict) or not isinstance(item.get("source_id"), str):
            continue
        source_id = item["source_id"]
        if not source_id.startswith("case:"):
            continue
        authored = lines["evidence"].get(source_id[5:])
        if (authored and authored["text"] == item.get("text")
                and authored["kind"] in ("fact", "statement")
                and authored["kind"] == item.get("kind")):
            sources.append({"source_id": source_id, **authored})
    answers = set(lines["answers"])
    for item in context["current_dialogue"][-20:]:
        if (isinstance(item, dict) and item.get("speaker") == "npc" and isinstance(item.get("text"), str)
                and item["text"] in answers):
            sources.append({"source_id": "answer:" + str(len(sources)), "kind": "statement", "text": item["text"]})
    deduplicated = {source["text"]: source for source in sources}
    return list(deduplicated.values())[-limit:]


def model_messages(player_text, row, sources, policy):
    facts = [("事实：" if item["kind"] == "fact" else "客人的陈述：") + item["text"] for item in sources]
    system = "\n".join([policy["persona_heading"], *row["persona"], policy["public_heading"],
                        *facts, *policy["prohibitions"]])
    question = json.dumps({"question": player_text, "reply_schema": policy["reply_schema"]}, ensure_ascii=False)
    return [{"role": "system", "content": system}, {"role": "user", "content": question}]


def reply(request, intent, text):
    result = gateway.normalize_output({"intent": intent, "reply_text": text}, request)
    result["followup_questions"] = []
    return result


def model_result(raw, request, row, sources, policy):
    if not isinstance(raw, dict) or set(raw) != {"intent", "reply_text"} or raw["intent"] != "clarify":
        return None
    text = raw["reply_text"]
    if not short_text(text, policy["max_reply_chars"]) or not gateway.text_safe(text, sources):
        return None
    if not any(unicodedata.name(ch, "").startswith("CJK ") for ch in text):
        return None
    checked = folded(text)
    known = folded("\n".join(source["text"] for source in sources))
    if (matches(checked, policy["blocked_words"]) or row["clue_id"] in text
            or any(term in checked and term not in known for term in map(folded, row["blocked_fact_keywords"]))):
        return None
    for clause in re.split(r"[，。！？；,.?!;\n]", text):
        segment = folded(clause)
        if matches(segment, policy["concrete_claim_markers"]) and segment not in known:
            return None
    return reply(request, "clarify", text)


def fallback(request, row):
    return reply(request, "clarify", row["fallback"])
