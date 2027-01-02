import json
from io import BytesIO
from unittest.mock import MagicMock

import lambda_function as lf


def _make_bedrock_response(text: str):
    payload = json.dumps({"content": [{"type": "text", "text": text}]}).encode("utf-8")
    return {"body": BytesIO(payload)}


def test_summarize_finance_missing_facts():
    resp = lf._summarize_finance({})
    assert resp["statusCode"] == 400
    assert json.loads(resp["body"])["error"] == "missing_facts"


def test_summarize_finance_daily_uses_base_model(monkeypatch):
    mock_bedrock = MagicMock()
    expected_json = json.dumps({
        "headline": "Spent ₱500 across 1 transaction",
        "executiveSummary": "Yesterday you spent ₱500 on Food.",
        "sentiment": "neutral",
        "observations": [],
        "watchOuts": [],
        "actionPlan": [],
    })
    mock_bedrock.invoke_model.return_value = _make_bedrock_response(expected_json)
    monkeypatch.setattr(lf, "_bedrock", mock_bedrock)

    resp = lf._summarize_finance({
        "cadence": "daily",
        "periodKey": "2027-01-01",
        "facts": {"period": {"cadence": "daily"}, "totals": {"spent": 500}},
    })
    assert resp["statusCode"] == 200
    body = json.loads(resp["body"])
    assert body["modelId"] == lf._MODEL_ID
    assert json.loads(body["analysisJson"])["headline"] == "Spent ₱500 across 1 transaction"


def test_summarize_finance_monthly_uses_advisor_model(monkeypatch):
    mock_bedrock = MagicMock()
    mock_bedrock.invoke_model.return_value = _make_bedrock_response('{"headline":"ok","executiveSummary":"ok"}')
    monkeypatch.setattr(lf, "_bedrock", mock_bedrock)

    resp = lf._summarize_finance({
        "cadence": "monthly",
        "periodKey": "2026-12",
        "facts": {"period": {"cadence": "monthly"}, "totals": {"spent": 12000}},
    })
    assert resp["statusCode"] == 200
    body = json.loads(resp["body"])
    assert body["modelId"] == lf._ADVISOR_MODEL_ID


def test_summarize_finance_rejects_oversized_facts():
    resp = lf._summarize_finance({
        "cadence": "weekly",
        "facts": {"blob": "x" * 13000},
    })
    assert resp["statusCode"] == 400
    assert json.loads(resp["body"])["error"] == "facts_too_large"
