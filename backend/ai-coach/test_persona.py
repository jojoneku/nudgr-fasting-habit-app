"""Tests for customizable Nudgy persona and RPG removal in lambda_function.py.

Run from backend/ai-coach/:
    BEDROCK_MODEL_ID=x SUPABASE_URL=https://p.supabase.co \\
    SUPABASE_ANON_KEY=k python -m pytest test_persona.py -q
"""

import io
import json
import re

import lambda_function as lf

_BANNED_RPG_RE = re.compile(
    r"the system|shadow monarch|solo leveling|the player|\brpg\b",
    re.IGNORECASE,
)


def test_respond_personas_have_no_rpg_wording():
    for entry_point, text in lf._RESPOND_PERSONAS.items():
        assert not _BANNED_RPG_RE.search(text), (
            f"_RESPOND_PERSONAS[{entry_point!r}] still has RPG text: {text}"
        )
        assert "Nudgy" in text


def test_format_persona_block_defaults_and_sanitizes():
    default_block = lf._format_persona_block({})
    assert "COMMUNICATION STYLE" in default_block
    assert "tone and voice ONLY" in default_block
    assert lf._PERSONA_PRESETS["friendly"] in default_block

    long_custom = "  Taglish\nplease! " + ("x" * 250)
    custom_block = lf._format_persona_block({
        "persona_preset": "direct",
        "custom_persona": long_custom,
    })
    assert lf._PERSONA_PRESETS["direct"] in custom_block
    assert "User style preference: Taglish please!" in custom_block
    pref_line = custom_block.splitlines()[-1]
    assert len(pref_line.removeprefix("User style preference: ")) <= lf._MAX_CUSTOM_PERSONA_LEN


def test_build_advisor_request_keeps_cached_prefix_unchanged_and_adds_persona_to_second_block():
    payload = {
        "messages": [{"role": "user", "text": "How am I doing?"}],
        "context": {
            "summary": "Cash: P1,000",
            "profile": "Paid on the 15th.",
            "persona_preset": "playful",
            "custom_persona": "Short witty bullets",
        },
        "tools": [{
            "name": "queryFinance",
            "description": "Query finance.",
            "input_schema": {"type": "object", "properties": {}},
        }],
    }
    request, err = lf._build_advisor_request(payload)
    assert err is None
    assert request["system"][0]["text"] == lf._ADVISOR_SYSTEM_PREFIX
    assert "cache_control" in request["system"][0]
    assert "cache_control" in request["system"][1]
    assert request["system"][1]["text"].endswith("</briefing>")
    persona_block = request["system"][2]
    assert "cache_control" not in persona_block
    assert "COMMUNICATION STYLE" in persona_block["text"]
    assert lf._PERSONA_PRESETS["playful"] in persona_block["text"]
    assert "Short witty bullets" in persona_block["text"]


def test_respond_injects_persona_without_rpg_or_player_label(monkeypatch):
    captured = {}

    class _FakeBedrock:
        def invoke_model(self, **kwargs):
            captured["body"] = json.loads(kwargs["body"])
            payload = {
                "content": [{"type": "text", "text": "ok"}],
                "usage": {"input_tokens": 10, "output_tokens": 2},
            }
            return {"body": io.BytesIO(json.dumps(payload).encode("utf-8"))}

    monkeypatch.setattr(lf, "_bedrock", _FakeBedrock())
    res = lf._respond({
        "messages": [{"role": "user", "text": "Status?"}],
        "context": {
            "entryPoint": "stats",
            "playerLevel": 5,
            "playerXp": 100,
            "playerHp": 90,
            "personaPreset": "coach",
            "customPersona": "Warm Taglish",
        },
    })
    assert res["statusCode"] == 200
    system = captured["body"]["system"]
    assert not _BANNED_RPG_RE.search(system)
    assert "Player:" not in system
    assert "Progress: Level 5" in system
    assert lf._PERSONA_PRESETS["coach"] in system
    assert "Warm Taglish" in system
