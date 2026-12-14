#!/usr/bin/env python3
"""
Generates ShieldPadBlocker/Resources/blockerList.json directly from Shared/RuleEngine.swift
and validates every rule against Apple WebKit Safari Content Blocker constraints.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RULE_ENGINE_SWIFT = ROOT / "Shared" / "RuleEngine.swift"
OUTPUT_JSON = ROOT / "ShieldPadBlocker" / "Resources" / "blockerList.json"

FORBIDDEN_REGEX_PATTERNS = [
    (r"\(\?[=!<:]", "Lookaround or non-capturing group not supported by WebKit Content Blocker"),
    (r"\{\d+(,\d*)?\}", "Quantifier {m,n} not supported by WebKit Content Blocker"),
    (r"\\[1-9]", "Backreferences not supported by WebKit Content Blocker"),
]


def extract_swift_string_array(source: str, name: str) -> list[str]:
    pattern = rf"static let {re.escape(name)}:\s*\[String\]\s*=\s*\[(.*?)\n    \]"
    match = re.search(pattern, source, re.DOTALL)
    if not match:
        raise RuntimeError(f"Could not find Swift array '{name}' in {RULE_ENGINE_SWIFT}")
    block = match.group(1)
    # Parse Swift string literals line-by-line, handling escaped quotes/backslashes
    items: list[str] = []
    for line in block.splitlines():
        stripped = line.strip().rstrip(",")
        if not stripped or stripped.startswith("//"):
            continue
        if stripped.startswith('"') and stripped.endswith('"'):
            # json.loads decodes Swift-compatible escape sequences cleanly
            items.append(json.loads(stripped))
    return items


def domain_regex(domain: str) -> str:
    escaped = domain.replace(".", r"\.")
    return rf"^https?://([^/]+\.)?{escaped}[:/]"


def validate_rule(rule: dict, index: int) -> None:
    trigger = rule.get("trigger")
    action = rule.get("action")
    if not isinstance(trigger, dict) or not isinstance(action, dict):
        raise ValueError(f"Rule #{index}: trigger and action must be objects")

    url_filter = trigger.get("url-filter")
    if not isinstance(url_filter, str) or not url_filter:
        raise ValueError(f"Rule #{index}: missing url-filter")

    if not url_filter.isascii():
        raise ValueError(f"Rule #{index}: url-filter must be ASCII: {url_filter!r}")

    for bad_pat, reason in FORBIDDEN_REGEX_PATTERNS:
        if re.search(bad_pat, url_filter):
            raise ValueError(f"Rule #{index}: {reason}: {url_filter!r}")

    # Validate standard regex syntax as a baseline
    re.compile(url_filter)

    action_type = action.get("type")
    if action_type not in {"block", "block-cookies", "css-display-none", "ignore-previous-rules", "make-https"}:
        raise ValueError(f"Rule #{index}: invalid action type {action_type!r}")

    if action_type == "css-display-none":
        selector = action.get("selector")
        if not isinstance(selector, str) or not selector.strip():
            raise ValueError(f"Rule #{index}: css-display-none requires non-empty selector")


def main() -> int:
    swift_src = RULE_ENGINE_SWIFT.read_text(encoding="utf-8")

    ad_domains = extract_swift_string_array(swift_src, "adNetworkDomains")
    popup_domains = extract_swift_string_array(swift_src, "popupAndMalvertisingDomains")
    tracker_domains = extract_swift_string_array(swift_src, "trackerDomains")
    generic_patterns = extract_swift_string_array(swift_src, "genericAdURLPatterns")
    cosmetic_selectors = extract_swift_string_array(swift_src, "cosmeticAdSelectors")
    annoyance_selectors = extract_swift_string_array(swift_src, "annoyanceSelectors")

    rules: list[dict] = []

    for d in ad_domains:
        rules.append({"trigger": {"url-filter": domain_regex(d)}, "action": {"type": "block"}})

    for pat in generic_patterns:
        rules.append({
            "trigger": {"url-filter": pat, "load-type": ["third-party"]},
            "action": {"type": "block"},
        })

    for d in popup_domains:
        rules.append({"trigger": {"url-filter": domain_regex(d)}, "action": {"type": "block"}})

    for d in tracker_domains:
        rules.append({
            "trigger": {"url-filter": domain_regex(d), "load-type": ["third-party"]},
            "action": {"type": "block"},
        })

    rules.append({
        "trigger": {"url-filter": ".*"},
        "action": {"type": "css-display-none", "selector": ", ".join(cosmetic_selectors)},
    })

    rules.append({
        "trigger": {"url-filter": ".*"},
        "action": {"type": "css-display-none", "selector": ", ".join(annoyance_selectors)},
    })

    for i, rule in enumerate(rules):
        validate_rule(rule, i)

    OUTPUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT_JSON.write_text(json.dumps(rules, indent=2) + "\n", encoding="utf-8")
    print(f"Generated and validated {len(rules)} WebKit Content Blocker rules -> {OUTPUT_JSON}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
