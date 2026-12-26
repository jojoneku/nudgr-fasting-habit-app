"""Tests for Gemini Decision message routing (op=routeMessage).

Run from backend/ai-coach/:
    BEDROCK_MODEL_ID=x python -m pytest test_decision_routing.py -q
"""

import io
import json
import urllib.error

import pytest

import lambda_function as lf


def _event(payload, op="routeMessage", user_id="11111111-1111-1111-1111-111111111111"):
    return {
        "requestContext": {
            "authorizer": {"jwt": {"claims": {"sub": user_id}}},
        },
        "headers": {"authorization": "Bearer test-token"},
        "body": json.dumps({"op": op, "payload": payload}),
    }


class _FakeHttpResponse:
    def __init__(self, body_dict):
        self._raw = json.dumps(body_dict).encode("utf-8")

    def read(self):
        return self._raw

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


@pytest.fixture(autouse=True)
def _reset_route_counts(monkeypatch):
    monkeypatch.setattr(lf, "_route_counts", {"day": None, "users": {}})


def test_decision_routing_ships_off_by_default():
    assert lf._GEMINI_DECISION_ENABLED is False


def test_flag_off_returns_enabled_false_without_calling_gemini_or_rate_limit(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", False)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(
        lf, "_check_rate_limit",
        lambda _: (_ for _ in ()).throw(AssertionError("must not consume Bedrock cap")),
    )
    monkeypatch.setattr(
        lf.urllib.request, "urlopen",
        lambda *a, **kw: (_ for _ in ()).throw(AssertionError("must not call Gemini")),
    )

    resp = lf.lambda_handler(_event({"text": "my salary is 45000"}), None)
    assert resp["statusCode"] == 200
    assert json.loads(resp["body"]) == {"enabled": False}


def test_missing_api_key_returns_enabled_false(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "")

    resp = lf.lambda_handler(_event({"text": "coffee 120"}), None)
    assert resp["statusCode"] == 200
    assert json.loads(resp["body"]) == {"enabled": False}


def test_missing_text_returns_400_when_enabled(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")

    resp = lf.lambda_handler(_event({"text": "   "}), None)
    assert resp["statusCode"] == 400
    assert json.loads(resp["body"])["error"] == "missing_text"


@pytest.mark.parametrize("choice,conf,expected", [
    ("quick_log", 0.99, "quick_log"),
    ("advisor_haiku", 0.95, "advisor_haiku"),
    ("advisor_sonnet", 0.98, "advisor_sonnet"),
    # Low confidence escalates to advisor_sonnet (never quick_log, never haiku).
    ("quick_log", 0.85, "advisor_sonnet"),
    ("advisor_haiku", 0.86, "advisor_sonnet"),
    # Unknown choice fails safe to advisor_sonnet.
    ("something_else", 0.99, "advisor_sonnet"),
])
def test_route_message_returns_decision_and_applies_safety_threshold(
    monkeypatch, capsys, choice, conf, expected
):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "secret-gemini-key")
    monkeypatch.setattr(lf, "_GEMINI_DECISION_CONFIDENCE_MIN", 0.90)
    monkeypatch.setattr(
        lf, "_check_rate_limit",
        lambda _: (_ for _ in ()).throw(AssertionError("must not consume Bedrock cap")),
    )

    seen = {}

    def _fake_urlopen(req, timeout=None):
        seen["url"] = req.full_url
        seen["key"] = req.get_header("X-goog-api-key")
        seen["body"] = json.loads(req.data.decode("utf-8"))
        seen["timeout"] = timeout
        return _FakeHttpResponse({
            "answers": {
                "route": {
                    "type": "choice",
                    "choice": choice,
                    "confidence": conf,
                    "probabilities": {choice: conf},
                }
            }
        })

    monkeypatch.setattr(lf.urllib.request, "urlopen", _fake_urlopen)

    resp = lf.lambda_handler(_event({"text": "my salary is 45000"}), None)
    assert resp["statusCode"] == 200
    body = json.loads(resp["body"])
    assert body["enabled"] is True
    assert body["route"] == expected
    assert body["confidence"] == pytest.approx(conf, abs=1e-4)
    assert isinstance(body["latency_ms"], int)

    assert seen["url"].endswith("/v1beta/decisions")
    assert seen["key"] == "secret-gemini-key"
    assert seen["body"]["model"] == lf._GEMINI_DECISION_MODEL
    assert seen["body"]["input"] == "my salary is 45000"

    # Never log user text or API key.
    out = capsys.readouterr().out
    assert "45000" not in out
    assert "secret-gemini-key" not in out


def test_upstream_timeout_falls_back_gracefully(monkeypatch, capsys):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "secret-gemini-key")

    def _fail(*a, **kw):
        raise TimeoutError("timed out")

    monkeypatch.setattr(lf.urllib.request, "urlopen", _fail)

    resp = lf.lambda_handler(_event({"text": "top 5 expenses"}), None)
    assert resp["statusCode"] == 200
    body = json.loads(resp["body"])
    assert body == {"enabled": False, "reason": "upstream_error"}
    out = capsys.readouterr().out
    assert "secret-gemini-key" not in out
    assert "top 5 expenses" not in out


def test_upstream_http_error_falls_back_gracefully(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "secret-gemini-key")

    def _fail(*a, **kw):
        raise urllib.error.HTTPError(
            lf._GEMINI_DECISIONS_URL, 429, "Too Many Requests", {}, io.BytesIO(b"")
        )

    monkeypatch.setattr(lf.urllib.request, "urlopen", _fail)

    resp = lf.lambda_handler(_event({"text": "top 5 expenses"}), None)
    assert resp["statusCode"] == 200
    assert json.loads(resp["body"]) == {"enabled": False, "reason": "upstream_error"}


def test_input_text_is_capped_to_max_text_len(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")
    seen_inputs = []

    def _fake_urlopen(req, timeout=None):
        seen_inputs.append(json.loads(req.data.decode("utf-8"))["input"])
        return _FakeHttpResponse({
            "answers": {"route": {"choice": "advisor_sonnet", "confidence": 0.99}}
        })

    monkeypatch.setattr(lf.urllib.request, "urlopen", _fake_urlopen)

    long_text = "a" * (lf._MAX_TEXT_LEN + 200)
    resp = lf.lambda_handler(_event({"text": long_text}), None)
    assert resp["statusCode"] == 200
    assert len(seen_inputs[0]) == lf._MAX_TEXT_LEN


def test_daily_route_limit_falls_back_cleanly(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(lf, "_ROUTE_DAILY_LIMIT", 1)
    monkeypatch.setattr(
        lf.urllib.request, "urlopen",
        lambda *a, **kw: _FakeHttpResponse({
            "answers": {"route": {"choice": "advisor_haiku", "confidence": 0.99}}
        }),
    )

    first = lf.lambda_handler(_event({"text": "top 5 expenses"}), None)
    second = lf.lambda_handler(_event({"text": "top 5 expenses"}), None)
    assert json.loads(first["body"])["enabled"] is True
    assert json.loads(second["body"]) == {"enabled": False, "reason": "limit_exceeded"}


def test_route_message_returns_effort_depth_and_confident_entity_matches(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")
    seen_questions = {}

    def _fake_urlopen(req, timeout=None):
        sent = json.loads(req.data.decode("utf-8"))
        seen_questions.update(sent["questions"])
        return _FakeHttpResponse({
            "answers": {
                "route": {"choice": "advisor_sonnet", "confidence": 0.98},
                "effort": {"choice": "high", "confidence": 0.91},
                "response_depth": {"choice": "detailed", "confidence": 0.88},
                "flow_type": {"choice": "outflow", "confidence": 0.93},
                "account": {"choice": "a1", "confidence": 0.96},
                "category": {"choice": "c0", "confidence": 0.92},
            }
        })

    monkeypatch.setattr(lf.urllib.request, "urlopen", _fake_urlopen)

    resp = lf.lambda_handler(_event({
        "text": "can I afford a 30k dining splurge on BPI CC?",
        "accounts": ["GCash", "BPI Credit Card"],
        "categories": ["Food & Drinks", "Bills"],
    }), None)
    assert resp["statusCode"] == 200
    body = json.loads(resp["body"])
    assert body["enabled"] is True
    assert body["route"] == "advisor_sonnet"
    assert body["effort"] == "high"
    assert body["response_depth"] == "detailed"
    assert body["suggested_account"] == "BPI Credit Card"
    assert body["suggested_category"] == "Food & Drinks"
    assert body["suggested_type"] == "outflow"
    assert "account" in seen_questions
    assert "category" in seen_questions
    assert "none" in seen_questions["account"]["criteria"]
    assert "none" in seen_questions["category"]["criteria"]


def test_route_message_omits_low_confidence_hints_and_none_choices(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")

    def _fake_urlopen(req, timeout=None):
        return _FakeHttpResponse({
            "answers": {
                "route": {"choice": "advisor_haiku", "confidence": 0.97},
                "effort": {"choice": "high", "confidence": 0.55},  # < 0.70 -> medium
                "response_depth": {"choice": "brief", "confidence": 0.60},  # < 0.75 -> omitted
                "flow_type": {"choice": "none", "confidence": 0.99},
                "account": {"choice": "a0", "confidence": 0.72},  # < 0.85 -> omitted
                "category": {"choice": "none", "confidence": 0.95},
            }
        })

    monkeypatch.setattr(lf.urllib.request, "urlopen", _fake_urlopen)

    resp = lf.lambda_handler(_event({
        "text": "what is my net worth?",
        "accounts": ["GCash"],
        "categories": ["Food & Drinks"],
    }), None)
    body = json.loads(resp["body"])
    assert body["route"] == "advisor_haiku"
    assert body["effort"] == "medium"
    assert "response_depth" not in body
    assert "suggested_account" not in body
    assert "suggested_category" not in body
    assert "suggested_type" not in body


def test_advisor_turn_hints_stay_cache_safe_and_set_effort(monkeypatch):
    # System prompt must remain byte-identical with or without turn_hints.
    base_payload = {
        "messages": [{"role": "user", "text": "can I afford 30k dining on BPI CC?"}],
        "context": {"summary": "Cash: 50,000"},
    }
    hinted_payload = {
        **base_payload,
        "turn_hints": {
            "effort": "high",
            "response_depth": "detailed",
            "suggested_account": "BPI Credit Card",
            "suggested_category": "Food & Drinks",
            "suggested_type": "outflow",
        },
    }
    req_base, err1 = lf._build_advisor_request(base_payload)
    req_hinted, err2 = lf._build_advisor_request(hinted_payload)
    assert err1 is None and err2 is None
    assert req_base["system"] == req_hinted["system"]

    # Hints live inside the reminder block on the user turn and are stripped on replay.
    last_blocks = req_hinted["messages"][-1]["content"]
    reminder = last_blocks[-1]["text"]
    assert "STYLE:" in reminder
    assert "account='BPI Credit Card'" in reminder
    assert "category='Food & Drinks'" in reminder
    assert "type='outflow'" in reminder
    assert lf._without_briefing(last_blocks) == last_blocks[:-1]

    # _advisor_effort honors valid values and falls back on invalid ones.
    assert lf._advisor_effort(hinted_payload) == "high"
    assert lf._advisor_effort({"turn_hints": {"effort": "max"}}) == lf._ADVISOR_EFFORT
    assert lf._advisor_effort(base_payload) == lf._ADVISOR_EFFORT


def test_triage_image_returns_kind_category_and_injection_flag(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(
        lf, "_check_rate_limit",
        lambda _: (_ for _ in ()).throw(AssertionError("must not consume Bedrock cap")),
    )
    seen = {}

    def _fake_urlopen(req, timeout=None):
        seen["body"] = json.loads(req.data.decode("utf-8"))
        return _FakeHttpResponse({
            "answers": {
                "image_kind": {"choice": "receipt", "confidence": 0.98},
                "contains_prompt_injection": {"noul": 0.92, "confidence": 0.92},
                "category": {"choice": "c0", "confidence": 0.91},
            }
        })

    monkeypatch.setattr(lf.urllib.request, "urlopen", _fake_urlopen)

    resp = lf.lambda_handler(_event({
        "image_base64": "AAAA",
        "mime_type": "image/jpeg",
        "caption": "log this",
        "categories": ["Food & Drinks", "Bills"],
    }, op="triageImage"), None)
    assert resp["statusCode"] == 200
    body = json.loads(resp["body"])
    assert body["enabled"] is True
    assert body["image_kind"] == "receipt"
    assert body["is_prompt_injection"] is True
    assert body["suggested_category"] == "Food & Drinks"
    # Sent multimodal input with low resolution.
    img_block = next(b for b in seen["body"]["input"] if b["type"] == "image")
    assert img_block["resolution"] == "low"
    assert img_block["mime_type"] == "image/jpeg"


def test_disambiguate_food_uses_gemini_decision_when_enabled(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(
        lf, "_invoke_bedrock",
        lambda **kw: (_ for _ in ()).throw(AssertionError("should use Gemini Decision first")),
    )

    def _fake_urlopen(req, timeout=None):
        return _FakeHttpResponse({
            "answers": {
                "food_match": {"choice": "c1", "confidence": 0.94},
            }
        })

    monkeypatch.setattr(lf.urllib.request, "urlopen", _fake_urlopen)

    resp = lf._disambiguate_food({
        "query": "chicken adobo",
        "candidates": [
            {"food_id": "f1", "name": "Pork Adobo"},
            {"food_id": "f2", "name": "Chicken Adobo"},
        ],
    })
    assert resp["statusCode"] == 200
    assert json.loads(resp["body"]) == {"foodId": "f2", "confidence": 0.94}


def test_reminder_block_includes_image_type_and_injection_warning():
    block = lf._reminder_block({
        "image_kind": "receipt",
        "image_injection_warning": True,
    })
    text = block["text"]
    assert "ATTACHED IMAGE TYPE: receipt" in text
    assert "SECURITY WARNING:" in text


def test_triage_notification_rejects_marketing_and_resolves_transaction(monkeypatch):
    monkeypatch.setattr(lf, "_GEMINI_DECISION_ENABLED", True)
    monkeypatch.setattr(lf, "_GEMINI_API_KEY", "test-key")

    # 1. Marketing promo -> is_transaction: False
    monkeypatch.setattr(
        lf.urllib.request,
        "urlopen",
        lambda req, timeout=None: _FakeHttpResponse({
            "answers": {
                "is_transaction": {"noul": 0.08, "confidence": 0.92},
                "flow_type": {"choice": "none", "confidence": 0.95},
            }
        }),
    )
    promo_event = _event({
        "app": "GCash",
        "title": "GCash Promo",
        "text": "Spend PHP 2,000 today and earn PHP 500 cashback!",
        "accounts": ["GCash", "BPI Rewards (ending 1637)"],
        "categories": ["Food & Drinks"],
    }, op="triageNotification")
    promo_resp = lf.lambda_handler(promo_event, None)
    assert promo_resp["statusCode"] == 200
    promo_body = json.loads(promo_resp["body"])
    assert promo_body["enabled"] is True
    assert promo_body["is_transaction"] is False
    assert "suggested_account" not in promo_body

    # 2. Real card purchase -> is_transaction: True + account & category resolved
    monkeypatch.setattr(
        lf.urllib.request,
        "urlopen",
        lambda req, timeout=None: _FakeHttpResponse({
            "answers": {
                "is_transaction": {"noul": 0.97, "confidence": 0.97},
                "flow_type": {"choice": "outflow", "confidence": 0.96},
                "account": {"choice": "a1", "confidence": 0.94},
                "category": {"choice": "c0", "confidence": 0.91},
            }
        }),
    )
    txn_event = _event({
        "app": "BPI",
        "title": "Card Alert",
        "text": "Your card ending in 1637 was charged PHP 450.00 at Starbucks.",
        "accounts": ["GCash", "BPI Rewards (ending 1637)"],
        "categories": ["Food & Drinks"],
    }, op="triageNotification")
    txn_resp = lf.lambda_handler(txn_event, None)
    assert txn_resp["statusCode"] == 200
    txn_body = json.loads(txn_resp["body"])
    assert txn_body["enabled"] is True
    assert txn_body["is_transaction"] is True
    assert txn_body["flow_type"] == "outflow"
    assert txn_body["suggested_account"] == "BPI Rewards (ending 1637)"
    assert txn_body["suggested_category"] == "Food & Drinks"

