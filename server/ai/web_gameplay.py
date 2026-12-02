"""Public gameplay modes for the same-origin dialogue route."""
from __future__ import annotations

import json
import re

from . import gateway, web_followup, web_policy

ROOT = gateway.ROOT
MODES = {
    "followup": "reveal_clue",
    "returning_guest": "",
    "commission_chat": "recommend_item",
    "letter_polish": "polish_letter",
}
MODE_FIELDS = {"commission_chat": {"allowed_item_ids"}, "letter_polish": {"letter_text"}}
ID = re.compile(r"[a-z][a-z0-9_]{0,127}")
PUBLIC_KEYS = gateway.ALLOWED_KEYS - {"custom_topics", "grounded_history"}
REQUEST_CONTEXT_KEYS = {"npc", "safe_persona", "input_text", "topic_id", "allowed_effects"}
CONTEXT_KEYS = {
    "followup": {"current_dialogue", "dialogue_sources"},
    "returning_guest": {"known_memories"},
    "commission_chat": {"current_dialogue", "dialogue_sources"},
    "letter_polish": set(),
}


def policy_valid(value):
    if (not isinstance(value, dict)
            or set(value) != {"version", "followup_max_chars", "letter_max_chars", "generate", "modes"}
            or type(value["version"]) is not int or value["version"] != 1
            or type(value["followup_max_chars"]) is not int or not 1 <= value["followup_max_chars"] <= 80
            or type(value["letter_max_chars"]) is not int or not 1 <= value["letter_max_chars"] <= gateway.MAX_REPLY
            or not isinstance(value["generate"], str) or not value["generate"].strip()
            or not isinstance(value["modes"], dict) or set(value["modes"]) != set(MODES) - {"followup"}):
        return False
    for mode, row in value["modes"].items():
        fields = {"generate", "review"}
        if mode == "commission_chat":
            fields.add("classify")
        if mode in ("commission_chat", "letter_polish"):
            fields.add("label")
        if (not isinstance(row, dict) or set(row) != fields
                or not all(isinstance(prompt, str) and prompt.strip() for prompt in row.values())):
            return False
    return True


def followups_valid(value):
    if (not isinstance(value, dict) or set(value) != {"version", "cases"}
            or type(value["version"]) is not int or value["version"] != 1
            or not isinstance(value["cases"], dict) or not value["cases"]):
        return False
    registered = set()
    for case_id, row in value["cases"].items():
        if (not isinstance(case_id, str) or not case_id.startswith("fixed_") or not ID.fullmatch(case_id)
                or not isinstance(row, dict) or set(row) != {"clue_id", "trigger_hint"}):
            return False
        clue_id, hint = row["clue_id"], row["trigger_hint"]
        if (not isinstance(clue_id, str) or not clue_id.startswith(case_id + "_") or not ID.fullmatch(clue_id)
                or clue_id in registered or not isinstance(hint, str) or not 1 <= len(hint.strip()) <= 200
                or not gateway.text_safe(hint, [])):
            return False
        registered.add(clue_id)
    return True


def load_catalogs():
    policy = json.loads((ROOT / "data/ai/web_dialogue_modes.json").read_text(encoding="utf-8"))
    followups = json.loads((ROOT / "data/ai/fixed_followup_topics.json").read_text(encoding="utf-8"))
    catalog = json.loads((ROOT / "data/shop/catalog.json").read_text(encoding="utf-8"))
    if not policy_valid(policy) or not followups_valid(followups):
        raise ValueError("invalid public gameplay policy")
    products = {}
    for item_id, item in catalog["items"].items():
        if item["kind"] == "product":
            name = item["name"]
            if not ID.fullmatch(item_id) or not isinstance(name, str) or not name.strip():
                raise ValueError("invalid public product")
            products[item_id] = name
    if not products:
        raise ValueError("missing public products")
    return policy, followups["cases"], products


def prepare_request(request, catalogs, max_input_chars):
    policy, followups, products = catalogs
    mode, input_text = request.get("dialogue_mode"), request.get("input_text")
    if not isinstance(mode, str) or mode not in MODES or not isinstance(input_text, str):
        raise ValueError("invalid gameplay mode or input")
    if mode == "followup":
        max_input_chars = min(max_input_chars, policy["followup_max_chars"])
    if len(input_text) > max_input_chars:
        raise web_policy.QuotaExceeded
    mode_fields = MODE_FIELDS.get(mode, set())
    if set(request) - PUBLIC_KEYS - {"dialogue_mode"} - mode_fields or mode_fields - set(request):
        raise ValueError("invalid gameplay fields")

    contextual_topics, clue_ids, items, original = {}, [], {}, ""
    selected = request.get("topic_id", "")
    extra_intent = MODES[mode]
    if selected not in ("", "clarify") and (mode != "letter_polish" or selected != extra_intent):
        raise ValueError("invalid gameplay topic")
    if mode == "followup":
        row = followups.get(request.get("case_id"))
        if row is None:
            raise ValueError("case does not authorize a followup")
        clue_ids = [row["clue_id"]]
        contextual_topics[extra_intent] = {"label": row["trigger_hint"]}
    elif mode == "commission_chat":
        allowed_items = request["allowed_item_ids"]
        if (not isinstance(allowed_items, list) or not all(isinstance(item, str) and item in products for item in allowed_items)
                or len(allowed_items) != len(set(allowed_items))):
            raise ValueError("invalid product allowlist")
        items = {item: products[item] for item in allowed_items}
        if not items and request.get("allowed_intents") == ["clarify"]:
            extra_intent = ""
        if extra_intent:
            contextual_topics[extra_intent] = {"label": policy["modes"][mode]["label"]}
    elif mode == "letter_polish":
        original = request["letter_text"]
        if not isinstance(original, str) or not original.strip() or len(original) > policy["letter_max_chars"]:
            raise ValueError("invalid delivered letter")
        contextual_topics[extra_intent] = {"label": policy["modes"][mode]["label"]}

    expected_effects = {"clarify": {"clue_ids": [], "branch_id": ""}}
    if extra_intent:
        expected_effects[extra_intent] = {"clue_ids": clue_ids, "branch_id": ""}
    allowed_intents = request.get("allowed_intents")
    if (request.get("allowed_effects") != expected_effects or request.get("allowed_clue_ids") != clue_ids
            or request.get("allowed_branch_ids") != [] or not isinstance(allowed_intents, list)
            or not all(isinstance(intent, str) for intent in allowed_intents)
            or len(allowed_intents) != len(expected_effects) or set(allowed_intents) != set(expected_effects)):
        raise ValueError("gameplay request effects do not align")
    projected = {key: value for key, value in request.items() if key in REQUEST_CONTEXT_KEYS | CONTEXT_KEYS[mode]}
    for key in ("known_memories", "current_dialogue", "dialogue_sources"):
        if key in projected and not isinstance(projected[key], list):
            raise ValueError("invalid public gameplay context")
    if mode == "followup":
        if not web_followup.short_text(input_text, max_input_chars):
            raise ValueError("invalid follow-up input")
        context = {"input": input_text.strip(), "current_dialogue": projected.get("current_dialogue", []),
                   "dialogue_sources": projected.get("dialogue_sources", [])}
        return context, contextual_topics, items, original
    context = gateway.prepare_request(projected, contextual_topics)
    if mode in ("letter_polish", "returning_guest"):
        context["input"] = ""
    # IDs owned by this server cannot be supplied as caller-authored evidence.
    context["dialogue_sources"] = [
        source for source in context["dialogue_sources"]
        if not source["source_id"].startswith(("item:", "letter:"))
        and not any(clue in source["source_id"] or clue == source.get("topic_id") for clue in clue_ids)
    ]
    return context, contextual_topics, items, original


def select_intent(request, context, items, prompts, config):
    selected = request.get("topic_id", "")
    if selected:
        return selected
    mode = request["dialogue_mode"]
    if mode == "letter_polish":
        return "polish_letter"
    if mode == "returning_guest" or mode == "commission_chat" and not items:
        return "clarify"
    classification = {"dialogue_mode": mode, "input": context["input"], "allowed_topics": context["allowed_topics"],
                      "current_dialogue": context["current_dialogue"]}
    if items:
        classification["allowed_items"] = [{"item_id": item, "name": name} for item, name in items.items()]
    verdict = gateway.classify_topic(classification, config, instructions=prompts["classify"])
    if (not isinstance(verdict, dict) or set(verdict) != {"intent"} or not isinstance(verdict["intent"], str)
            or verdict["intent"] not in request["allowed_effects"]):
        raise ValueError("unauthorized gameplay intent")
    return verdict["intent"]


def candidate_result(raw, request, intent, sources, items):
    required = {"intent", "reply_text", "evidence_ids"}
    if intent == "recommend_item":
        required.add("item_id")
    if not isinstance(raw, dict) or not required <= set(raw) or set(raw) - required - {"mood"} or raw["intent"] != intent:
        raise ValueError("invalid gameplay candidate")
    evidence = gateway.evidence_ids(raw["evidence_ids"], sources)
    result = gateway.normalize_output({key: raw[key] for key in ("intent", "reply_text", "mood") if key in raw}, request)
    text = result["reply_text"]
    identifiers = (*items, *request["allowed_clue_ids"])
    if not gateway.text_safe(text, sources) or any(identifier in text for identifier in identifiers):
        raise ValueError("unsupported gameplay text")
    if intent == "recommend_item":
        item = raw["item_id"]
        cited_products = [source for source in evidence if source.startswith("item:")]
        if (not isinstance(item, str) or item not in items or cited_products != ["item:" + item]
                or items[item] not in text):
            raise ValueError("unauthorized or ungrounded product recommendation")
        result["item_id"] = item
    if intent == "polish_letter" and evidence != ["letter:original"]:
        raise ValueError("polished letter must cite only the original")
    result["followup_questions"] = []
    return result, evidence


def dialogue_result(request, prepared, policy, config):
    context, _, items, original = prepared
    mode = request["dialogue_mode"]
    prompts = policy["modes"][mode]
    intent = select_intent(request, context, items, prompts, config)
    # Effects are authorized by the catalog and selected independently of model wording.
    # No undisclosed clue statement enters any prompt or output field.
    sources = gateway.selected_sources(context, "clarify", {})
    generation = {"dialogue_mode": mode, "selected_topic": intent, "safe_persona": context["safe_persona"],
                  "input": context["input"], "current_dialogue": context["current_dialogue"],
                  "question_topics": []}
    if intent == "recommend_item":
        generation["allowed_items"] = [{"item_id": item, "name": name} for item, name in items.items()]
        sources.extend({"source_id": "item:" + item, "kind": "product", "text": name}
                       for item, name in items.items())
    if intent == "polish_letter":
        sources = [{"source_id": "letter:original", "kind": "letter", "text": original}]
    generation["dialogue_sources"] = sources
    generation = gateway.bound_context(generation)
    gateway.assert_family_public(generation)
    sources = generation["dialogue_sources"]
    raw = gateway.call_upstream(policy["generate"] + prompts["generate"], generation, config, stage="generate")
    result, evidence = candidate_result(raw, request, intent, sources, items)
    candidate = {"intent": intent, "reply_text": result["reply_text"], "evidence_ids": evidence, "mood": result["mood"]}
    if "item_id" in result:
        candidate["item_id"] = result["item_id"]
    review = {"dialogue_mode": mode, "selected_topic": intent, "safe_persona": context["safe_persona"],
              "input_as_untrusted_player_text": context["input"], "dialogue_sources": sources, "candidate": candidate}
    gateway.review_dialogue(review, evidence, sources, config, lambda value, cfg:
                            gateway.call_dialogue_review(value, cfg, instructions=prompts["review"]))
    return result
