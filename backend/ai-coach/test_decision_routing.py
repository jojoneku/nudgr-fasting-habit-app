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
