#!/usr/bin/env python3
"""
Generates ShieldPadBlocker/Resources/blockerList.json from Shared/RuleEngine.swift
plus (when --fetch-adguard is passed) official AdGuard & EasyList filter lists,
and validates every single rule against Apple WebKit Content Blocker constraints.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import re
import subprocess
import sys
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
RULE_ENGINE_SWIFT = ROOT / "Shared" / "RuleEngine.swift"
OUTPUT_JSON = ROOT / "ShieldPadBlocker" / "Resources" / "blockerList.json"

MAX_TOTAL_RULES = 35000
MAX_CSS_SELECTORS_PER_RULE = 25

# Official open-source AdGuard & EasyList filter lists (priority order: popups & mobile first).
ADGUARD_FILTER_URLS = [
    ("AdGuard Popups Filter", "https://filters.adtidy.org/extension/safari/filters/18.txt", True),
    ("AdGuard Mobile Ads Filter", "https://filters.adtidy.org/extension/safari/filters/11.txt", False),
    ("AdGuard Base Filter", "https://filters.adtidy.org/extension/safari/filters/2.txt", False),
    ("AdGuard Tracking Protection", "https://filters.adtidy.org/extension/safari/filters/3.txt", False),
    ("Peter Lowe Ad/Tracker List", "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0&mimetype=plaintext", False),
    ("EasyList", "https://easylist.to/easylist/easylist.txt", False),
]

# Never accidentally block essential web infrastructure, auth, CDNs, or Apple services.
PROTECTED_INFRA_DOMAINS = {
    "apple.com",
    "icloud.com",
    "google.com",
    "googleapis.com",
    "gstatic.com",
    "googleusercontent.com",
    "youtube.com",
    "ytimg.com",
    "googlevideo.com",
    "github.com",
    "githubusercontent.com",
    "cloudflare.com",
    "cdnjs.cloudflare.com",
    "jsdelivr.net",
    "unpkg.com",
    "jquery.com",
    "bootstrapcdn.com",
    "microsoft.com",
    "live.com",
    "amazon.com",
    "amazonaws.com",
    "cloudfront.net",
    "akamaihd.net",
    "fastly.net",
    "wikipedia.org",
    "wikimedia.org",
    "stripe.com",
    "paypal.com",
    "razorpay.com",
}

HOSTNAME_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$")
ADBLOCK_DOMAIN_LINE_RE = re.compile(r"^\|\|([a-z0-9.-]+)\^(?:\$([a-z0-9,=~_-]+))?$")

FORBIDDEN_REGEX_PATTERNS = [
    (r"\(\?[=!<:]", "Lookaround or non-capturing group not supported by WebKit Content Blocker"),
    (r"\{\d+(,\d*)?\}", "Quantifier {m,n} not supported by WebKit Content Blocker"),
    (r"\\[1-9]", "Backreferences not supported by WebKit Content Blocker"),
]

# Reject extended/procedural selectors not supported by native Safari css-display-none.
UNSUPPORTED_CSS_RE = re.compile(
    r"(?::-abp-|:-webkit-|:has\(|:not\(|:is\(|:where\(|:contains|:has-text|:xpath|:upward|:style|:matches-css|:remove|\[.*\\|//|/\*|\*/|@|{|}|;)"
)


def extract_swift_string_array(source: str, name: str) -> list[str]:
    pattern = rf"static let {re.escape(name)}:\s*\[String\]\s*=\s*\[(.*?)\n    \]"
    match = re.search(pattern, source, re.DOTALL)
    if not match:
        raise RuntimeError(f"Could not find Swift array '{name}' in {RULE_ENGINE_SWIFT}")
    block = match.group(1)
    items: list[str] = []
    for line in block.splitlines():
        stripped = line.strip().rstrip(",")
        if not stripped or stripped.startswith("//"):
            continue
        if stripped.startswith('"') and stripped.endswith('"'):
            items.append(json.loads(stripped))
    return items


def domain_regex(domain: str) -> str:
    escaped = domain.replace(".", r"\.")
    return rf"^https?://([^/]+\.)?{escaped}[:/]"


def is_protected_domain(domain: str) -> bool:
    if domain in PROTECTED_INFRA_DOMAINS:
        return True
    for safe in PROTECTED_INFRA_DOMAINS:
        if domain == safe:
            return True
    return False


def is_safe_css_selector(selector: str) -> bool:
    s = selector.strip()
    if not s or len(s) > 160 or not s.isascii():
        return False
    if UNSUPPORTED_CSS_RE.search(s):
        return False
    # Balanced brackets and quotes
    if s.count("[") != s.count("]") or s.count("(") != s.count(")"):
        return False
    if s.count('"') % 2 != 0 or s.count("'") % 2 != 0:
        return False
    # Basic safe CSS selector character set
    if not re.fullmatch(r"[A-Za-z0-9_.\-#\[\]=^$*~|>+ ,:'\"()]+", s):
        return False
    return True


def fetch_text(url: str, timeout: int = 25) -> str | None:
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "ShieldPad-FilterCompiler/2.0 (+https://github.com)"},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.read().decode("utf-8", errors="ignore")
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        # Fallback to curl (handles macOS Keychain SSL certs reliably on GitHub runners)
        try:
            proc = subprocess.run(
                ["curl", "-fsSL", "--max-time", str(timeout), url],
                capture_output=True,
                text=True,
                check=True,
            )
            return proc.stdout
        except Exception as curl_exc:
            print(f"Warning: could not fetch {url}: {exc} / {curl_exc}", file=sys.stderr)
            return None


def parse_adguard_list(
    text: str,
    is_popup_list: bool,
    seen_domains: set[str],
    seen_global_css: set[str],
    domain_rules_out: list[dict],
    global_css_out: list[str],
    scoped_css_out: dict[str, list[str]],
    max_domains: int,
) -> tuple[int, int]:
    added_domains = 0
    added_css = 0

    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith(("!", "[", "@@", "#@#", "#?#", "#$#", "#%#")):
            continue

        # 1) Cosmetic hiding rules: ##selector or domain.com##selector
        if "##" in line and not line.startswith("||"):
            prefix, selector = line.split("##", 1)
            if not is_safe_css_selector(selector):
                continue
            if not prefix:
                if selector not in seen_global_css and len(global_css_out) < 1500:
                    seen_global_css.add(selector)
                    global_css_out.append(selector)
                    added_css += 1
            elif "~" not in prefix and "," not in prefix:
                dom = prefix.strip().lower()
                if HOSTNAME_RE.match(dom) and not is_protected_domain(dom):
                    bucket = scoped_css_out.setdefault(dom, [])
                    if selector not in bucket and len(bucket) < 15 and len(scoped_css_out) < 1200:
                        bucket.append(selector)
                        added_css += 1
            continue

        # 2) Clean domain network rules: ||domain.tld^ or ||domain.tld^$options
        if len(domain_rules_out) >= max_domains:
            continue

        m = ADBLOCK_DOMAIN_LINE_RE.match(line.lower())
        if not m:
            continue

        domain = m.group(1)
        options_raw = m.group(2) or ""

        if domain in seen_domains or not HOSTNAME_RE.match(domain) or is_protected_domain(domain):
            continue

        options = [opt.strip() for opt in options_raw.split(",") if opt.strip()]
        # Skip rules with complex domain/app/csp/redirect/removeparam modifiers
        unsupported_opts = any(
            opt.startswith(("domain=", "denyallow=", "csp=", "redirect", "removeparam", "app=", "badfilter", "important"))
            and opt != "important"
            for opt in options
        )
        if unsupported_opts:
            continue

        is_popup_rule = is_popup_list or any(opt in {"popup", "document", "all"} for opt in options)
        is_third_party = "third-party" in options and "~third-party" not in options and not is_popup_rule

        trigger: dict = {"url-filter": domain_regex(domain)}
        if is_third_party:
            trigger["load-type"] = ["third-party"]

        seen_domains.add(domain)
        domain_rules_out.append({"trigger": trigger, "action": {"type": "block"}})
        added_domains += 1

    return added_domains, added_css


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

    re.compile(url_filter)

    if "if-domain" in trigger and "unless-domain" in trigger:
        raise ValueError(f"Rule #{index}: cannot combine if-domain and unless-domain")

    action_type = action.get("type")
    if action_type not in {"block", "block-cookies", "css-display-none", "ignore-previous-rules", "make-https"}:
        raise ValueError(f"Rule #{index}: invalid action type {action_type!r}")

    if action_type == "css-display-none":
        selector = action.get("selector")
        if not isinstance(selector, str) or not selector.strip() or not selector.isascii():
            raise ValueError(f"Rule #{index}: css-display-none requires non-empty ASCII selector")


def main() -> int:
    parser = argparse.ArgumentParser(description="Compile WebKit Safari Content Blocker JSON")
    parser.add_argument(
        "--fetch-adguard",
        action="store_true",
        help="Fetch and merge official AdGuard & EasyList filter lists into blockerList.json",
    )
    args = parser.parse_args()

    swift_src = RULE_ENGINE_SWIFT.read_text(encoding="utf-8")

    ad_domains = extract_swift_string_array(swift_src, "adNetworkDomains")
    popup_domains = extract_swift_string_array(swift_src, "popupAndMalvertisingDomains")
    tracker_domains = extract_swift_string_array(swift_src, "trackerDomains")
    generic_patterns = extract_swift_string_array(swift_src, "genericAdURLPatterns")
    cosmetic_selectors = extract_swift_string_array(swift_src, "cosmeticAdSelectors")
    annoyance_selectors = extract_swift_string_array(swift_src, "annoyanceSelectors")

    rules: list[dict] = []
    seen_domains: set[str] = set()
    seen_global_css: set[str] = set(cosmetic_selectors) | set(annoyance_selectors)

    # 1) Core built-in ShieldPad rules (highest priority)
    for d in ad_domains:
        if d not in seen_domains:
            seen_domains.add(d)
            rules.append({"trigger": {"url-filter": domain_regex(d)}, "action": {"type": "block"}})

    for pat in generic_patterns:
        rules.append({
            "trigger": {"url-filter": pat, "load-type": ["third-party"]},
            "action": {"type": "block"},
        })

    for d in popup_domains:
        if d not in seen_domains:
            seen_domains.add(d)
            rules.append({"trigger": {"url-filter": domain_regex(d)}, "action": {"type": "block"}})

    for d in tracker_domains:
        if d not in seen_domains:
            seen_domains.add(d)
            rules.append({
                "trigger": {"url-filter": domain_regex(d), "load-type": ["third-party"]},
                "action": {"type": "block"},
            })

    # Chunk core CSS rules cleanly
    all_core_css = cosmetic_selectors + annoyance_selectors
    for i in range(0, len(all_core_css), MAX_CSS_SELECTORS_PER_RULE):
        chunk = all_core_css[i : i + MAX_CSS_SELECTORS_PER_RULE]
        rules.append({
            "trigger": {"url-filter": ".*"},
            "action": {"type": "css-display-none", "selector": ", ".join(chunk)},
        })

    # 2) Optional AdGuard & EasyList merge (enabled automatically in GitHub Actions build)
    if args.fetch_adguard:
        ext_domain_rules: list[dict] = []
        ext_global_css: list[str] = []
        ext_scoped_css: dict[str, list[str]] = {}
        max_ext_domains = MAX_TOTAL_RULES - len(rules) - 1500

        for label, url, is_popup_list in ADGUARD_FILTER_URLS:
            content = fetch_text(url)
            if not content:
                continue
            d_cnt, c_cnt = parse_adguard_list(
                content,
                is_popup_list=is_popup_list,
                seen_domains=seen_domains,
                seen_global_css=seen_global_css,
                domain_rules_out=ext_domain_rules,
                global_css_out=ext_global_css,
                scoped_css_out=ext_scoped_css,
                max_domains=max_ext_domains,
            )
            print(f"Merged {label}: +{d_cnt} domain rules, +{c_cnt} cosmetic selectors")

        for r in ext_domain_rules:
            try:
                validate_rule(r, len(rules))
                rules.append(r)
            except ValueError:
                continue

        for i in range(0, len(ext_global_css), MAX_CSS_SELECTORS_PER_RULE):
            chunk = ext_global_css[i : i + MAX_CSS_SELECTORS_PER_RULE]
            cand = {
                "trigger": {"url-filter": ".*"},
                "action": {"type": "css-display-none", "selector": ", ".join(chunk)},
            }
            try:
                validate_rule(cand, len(rules))
                rules.append(cand)
            except ValueError:
                continue

        for dom, selectors in ext_scoped_css.items():
            if len(rules) >= MAX_TOTAL_RULES:
                break
            cand = {
                "trigger": {"url-filter": ".*", "if-domain": [f"*{dom}"]},
                "action": {"type": "css-display-none", "selector": ", ".join(selectors)},
            }
            try:
                validate_rule(cand, len(rules))
                rules.append(cand)
            except ValueError:
                continue

    # Final hard cap for fast WebKit DFA compilation
    if len(rules) > MAX_TOTAL_RULES:
        rules = rules[:MAX_TOTAL_RULES]

    for i, rule in enumerate(rules):
        validate_rule(rule, i)

    OUTPUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    # Compact JSON keeps the IPA small and speeds up WebKit loading on iPad
    OUTPUT_JSON.write_text(json.dumps(rules, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"Generated and validated {len(rules)} WebKit Content Blocker rules -> {OUTPUT_JSON}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
