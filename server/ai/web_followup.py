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
CLAUSES = re.compile(r"[^。！？?!；;\n]+[！？?!]?")
JSON_FENCE = re.compile(r"\A```(?:json)?[^\S\n]*\n(.*?)\n```\s*\Z", re.I | re.S)
MODEL_FIELD = re.compile(r'(?:^|[{,，\n])\s*["“]?\s*([A-Za-z_][A-Za-z0-9_]{0,47})\s*["”]?\s*[:：]\s*')
MODEL_FIELDS = {"intent", "reply_text"}
UNSAFE_TEXT = {"Cc", "Cf", "Cs", "Zl", "Zp"}
PUNCTUATION = str.maketrans("：，｛｝［］", ":,{}[]")


def short_text(value, limit):
    return (isinstance(value, str) and 0 < len(value.strip()) <= limit
            and all(unicodedata.category(ch) not in UNSAFE_TEXT for ch in value))


def text_list(value, minimum, maximum, length):
    return (isinstance(value, list) and minimum <= len(value) <= maximum
            and all(short_text(text, length) for text in value))


def rule_sets_valid(value):
    return (isinstance(value, list) and 1 <= len(value) <= 20 and all(
        isinstance(rule, list) and 2 <= len(rule) <= 5
        and all(text_list(group, 1, 40, 32) for group in rule)
        for rule in value))


def fast_valid(value, registered):
    if (not isinstance(value, dict) or set(value) != {"version", "cases"}
            or type(value["version"]) is not int or value["version"] != 1
            or not isinstance(value["cases"], dict) or set(value["cases"]) != set(registered)):
        return False
    for case_id, row in value["cases"].items():
        if (not isinstance(row, dict)
                or set(row) != {"clue_id", "clue_reply", "trigger_groups", "smalltalk",
                                "fallback", "persona", "blocked_fact_keywords", "spoken_groups",
                                "model_clue_groups", "distinct_clue_terms"}
                or row["clue_id"] != registered[case_id]["clue_id"]
                or not short_text(row["clue_reply"], gateway.MAX_REPLY)
                or not short_text(row["fallback"], 60)
                or not text_list(row["persona"], 3, 5, 80)
                or not text_list(row["blocked_fact_keywords"], 1, 40, 48)
                or not isinstance(row["trigger_groups"], list) or not 1 <= len(row["trigger_groups"]) <= 5
                or not all(text_list(group, 1, 20, 32) for group in row["trigger_groups"])
                or not rule_sets_valid(row["spoken_groups"]) or not rule_sets_valid(row["model_clue_groups"])
                or not text_list(row["distinct_clue_terms"], 1, 20, 32)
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
             "question_markers", "fast_quota_timeout_seconds", "concrete_claim_markers",
             "fast_match_threshold", "model_match_threshold", "short_question_max_chars", "model_clue_denials"}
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
            and text_list(value["model_clue_denials"], 1, 40, 32)
            and text_list(value["question_markers"], 1, 35, 12)
            and all(type(value[key]) in (int, float) and 0 < value[key] <= 1
                    for key in ("fast_match_threshold", "model_match_threshold"))
            and type(value["short_question_max_chars"]) is int and 0 < value["short_question_max_chars"] <= 12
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


def score_groups(text, groups):
    """Score the best set of nonoverlapping synonym spans with a subject hit."""
    ending_at = [[] for _ in range(len(text) + 1)]
    for index, group in enumerate(groups):
        for term in map(folded, group):
            if not term:
                continue
            start = text.find(term)
            while start >= 0:
                ending_at[start + len(term)].append((start, 1 << index))
                start = text.find(term, start + 1)
    masks = [{0}]
    for spans in ending_at[1:]:
        candidates = masks[-1].copy()
        for start, bit in spans:
            candidates.update(mask | bit for mask in masks[start] if not mask & bit)
        masks.append(candidates)
    count = max((mask.bit_count() for mask in masks[-1] if mask & 1), default=0)
    return count / len(groups) if count >= 2 else 0.0

def best_score(text, rule_sets):
    return max((score_groups(text, groups) for groups in rule_sets), default=0.0)


def question_segments(request, player_text, policy):
    if request.get("topic_id") or matches(folded(player_text), policy["no_clue_phrases"]):
        return []
    fragments = CLAUSES.findall(player_text)
    segments = []
    for clause in fragments:
        segment = folded(clause)
        conversational_short = (len(fragments) == 1 and player_text.strip() == clause
                                and len(segment) <= policy["short_question_max_chars"])
        if clause.endswith(("?", "？")) or matches(segment, policy["question_markers"]) or conversational_short:
            segments.append(segment)
    return segments


def clue_score(segments, row):
    for segment in segments:
        if all(matches(segment, group) for group in row["trigger_groups"]):
            return 1.0
    return max((best_score(segment, row["spoken_groups"]) for segment in segments), default=0.0)


def fast_reply(request, player_text, row, policy):
    segments = question_segments(request, player_text, policy)
    if clue_score(segments, row) >= policy["fast_match_threshold"]:
        return reply(request, "reveal_clue", row["clue_reply"])
    text = folded(player_text)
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


def structural_punctuation(text):
    converted = []
    closing = ""
    escaped = False
    for ch in text:
        if escaped:
            converted.append(ch)
            escaped = False
        elif closing:
            if ch == "\\":
                converted.append(ch)
                escaped = True
            elif ch == closing:
                converted.append('"')
                closing = ""
            else:
                converted.append('\\"' if ch == '"' else ch)
        elif ch in ('"', '“', '＂'):
            converted.append('"')
            closing = "”" if ch == "“" else ch
        else:
            converted.append(ch.translate(PUNCTUATION))
    return "".join(converted)


class DuplicateModelField(ValueError):
    pass


def unique_model_fields(pairs):
    values = {}
    for key, value in pairs:
        if key in MODEL_FIELDS and key in values:
            raise DuplicateModelField
        values[key] = value
    return values


def parse_model_text(content):
    if not isinstance(content, str):
        return None
    text = content.strip()
    fence = JSON_FENCE.fullmatch(text)
    if fence:
        text = fence.group(1).strip()
    try:
        value = json.loads(structural_punctuation(text), object_pairs_hook=unique_model_fields)
    except DuplicateModelField:
        return None
    except (ValueError, RecursionError):
        fields = list(MODEL_FIELD.finditer(text))
        value = {}
        for index, field in enumerate(fields):
            key = field[1]
            if key not in MODEL_FIELDS:
                continue
            if key in value:
                return None
            end = fields[index + 1].start() if index + 1 < len(fields) else len(text)
            entry = text[field.end():end].strip().rstrip(",，}｝").strip()
            if entry.startswith(('"', '“', '＂')):
                try:
                    encoded = structural_punctuation(entry)
                    entry, consumed = json.JSONDecoder().raw_decode(encoded)
                    if encoded[consumed:].strip():
                        return None
                except ValueError:
                    return None
            else:
                entry = entry.splitlines()[0] if entry else ""
            value[key] = entry
    if not isinstance(value, dict) or not isinstance(value.get("reply_text"), str):
        return None
    return {"intent": value.get("intent", "clarify"), "reply_text": value["reply_text"]}


def parse_completion(value):
    choices = value.get("choices") if isinstance(value, dict) else None
    first = choices[0] if isinstance(choices, list) and choices else None
    if not isinstance(first, dict) or first.get("finish_reason", "stop") != "stop":
        return None
    message = first.get("message")
    return parse_model_text(message.get("content")) if isinstance(message, dict) else None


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


def has_unsupported_claim(text, known, policy):
    for clause in re.split(r"[，。！？；,.?!;\n]", text):
        segment = folded(clause)
        if matches(segment, policy["concrete_claim_markers"]) and segment not in known:
            return True
    return False


def narrative_reason(text, row, sources, policy):
    folded_text = folded(text)
    known = folded("\n".join(source["text"] for source in sources))
    if (not gateway.text_safe(text, sources)
            or any(term in folded_text and term not in known for term in map(folded, row["blocked_fact_keywords"]))
            or has_unsupported_claim(text, known, policy)):
        return "new_fact"
    return ""


def model_clue_hit(segment, row, policy):
    return (matches(segment, row["distinct_clue_terms"])
            or best_score(segment, row["model_clue_groups"]) >= policy["model_match_threshold"])


def model_result(raw, request, player_text, cases, sources, policy):
    row = cases[request["case_id"]]
    if raw is None:
        return None, "parse"
    intent, text = raw["intent"], raw["reply_text"].strip()
    if intent not in ("clarify", "reveal_clue"):
        return None, "intent_not_allowed"
    if len(text) > policy["max_reply_chars"]:
        return None, "too_long"
    if (not short_text(text, policy["max_reply_chars"])
            or not any(unicodedata.name(ch, "").startswith("CJK ") for ch in text)):
        return None, "parse"
    if not gateway.family_text_safe(text) or matches(folded(text), policy["blocked_words"]):
        return None, "banned_word"
    if any(other["clue_id"] in text for other in cases.values()):
        return None, "clue_leak"
    if folded(text) == folded(row["fallback"]):
        return None, ""
    clauses = CLAUSES.findall(text)
    normalized = [folded(clause) for clause in clauses]
    strong = {index for index, segment in enumerate(normalized) if model_clue_hit(segment, row, policy)}
    if any(model_clue_hit(segment, other, policy)
           for other in cases.values() if other is not row for segment in normalized):
        return None, "clue_leak"
    if strong:
        if any(matches(normalized[index], policy["model_clue_denials"]) for index in strong):
            return None, "clue_leak"
        segments = question_segments(request, player_text, policy)
        subject = any(matches(segment, rule[0]) for segment in segments
                      for rule in [row["trigger_groups"], *row["spoken_groups"]])
        if not subject:
            return None, "clue_leak"
        known = folded("\n".join([row["clue_reply"], *(source["text"] for source in sources)]))
        for index, clause in enumerate(clauses):
            if index in strong:
                if has_unsupported_claim(clause, known, policy):
                    return None, "new_fact"
            elif narrative_reason(clause, row, sources, policy):
                return None, "new_fact"
        return reply(request, "reveal_clue", row["clue_reply"]), ""
    if intent != "clarify":
        return None, "intent_not_allowed"
    reason = narrative_reason(text, row, sources, policy)
    return (None, reason) if reason else (reply(request, "clarify", text), "")


def fallback(request, row):
    output = reply(request, "clarify", row["fallback"])
    output["error_code"] = "FOLLOWUP_RETRY"
    return output
