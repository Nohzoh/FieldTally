#!/usr/bin/env python3
"""Validates docs/registry/counters.json before any deployment (§3.1.4, §7.3).

This is the only thing standing between a malformed pull request and broken
categorisation for every user at once: the file is fetched at startup by every
install of the app.

Checks: valid JSON, well-formed counter keys, categories from the allowed list,
no duplicates (key or export header), strictly increasing badge thresholds, and
an `updated_at` that is a date or a UTC timestamp.

With `--against REV`, also checks that a file whose content differs from the
one at that git revision carries a strictly later `updated_at`. Installed apps
adopt a fetched registry only when it is newer than the one they hold, so a
change that keeps the date never reaches a device that already has it.

    python3 tool/validate_registry.py [path] [--against REV]
"""

import argparse
from datetime import datetime
import json
import re
import subprocess
import sys
from pathlib import Path

KEY_RE = re.compile(r"^[a-z0-9]+(_[a-z0-9]+)*$")
# A date, or a UTC timestamp for a second change on the same day. Both order
# correctly as plain strings, which is how the app compares them.
UPDATED_AT_RE = re.compile(r"^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}:\d{2}Z)?$")
REQUIRED = ("export_header", "category", "order", "label")


def validate(path: Path) -> list[str]:
    errors: list[str] = []

    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        return [f"unreadable or invalid JSON: {exc}"]

    if not isinstance(doc, dict):
        return ["the root must be a JSON object"]

    for field in ("schema_version", "updated_at", "categories", "counters"):
        if field not in doc:
            errors.append(f"missing root field: {field}")
    if errors:
        return errors

    updated_at = doc["updated_at"]
    if not isinstance(updated_at, str) or not UPDATED_AT_RE.match(updated_at):
        errors.append(
            f"'updated_at' ({updated_at!r}) must be YYYY-MM-DD or "
            "YYYY-MM-DDTHH:MM:SSZ"
        )
    else:
        try:
            datetime.fromisoformat(updated_at.replace("Z", "+00:00"))
        except ValueError:
            errors.append(f"'updated_at' ({updated_at!r}) is not a real date")
    if not isinstance(doc["schema_version"], int) or doc["schema_version"] < 1:
        errors.append("'schema_version' must be a positive integer")

    # --- Categories ---
    categories = doc["categories"]
    if not isinstance(categories, list) or not categories:
        return ["'categories' must be a non-empty list"]

    allowed: set[str] = set()
    seen_order: dict[int, str] = {}
    for i, cat in enumerate(categories):
        where = f"categories[{i}]"
        if not isinstance(cat, dict):
            errors.append(f"{where}: must be an object")
            continue
        key = cat.get("key")
        if not isinstance(key, str) or not KEY_RE.match(key):
            errors.append(f"{where}: malformed category key ({key!r})")
            continue
        if key in allowed:
            errors.append(f"{where}: duplicate category ({key!r})")
        allowed.add(key)
        order = cat.get("order")
        if not isinstance(order, int):
            errors.append(f"{where}: 'order' must be an integer")
        elif order in seen_order:
            errors.append(
                f"{where}: 'order' {order} already used by {seen_order[order]!r}"
            )
        else:
            seen_order[order] = key
        label = cat.get("label")
        if not isinstance(label, dict) or not label.get("en") or not label.get("fr"):
            errors.append(f"{where}: 'label' must carry non-empty 'en' and 'fr'")

    # --- Counters ---
    counters = doc["counters"]
    if not isinstance(counters, dict):
        return errors + ["'counters' must be an object"]

    headers: dict[str, str] = {}
    for key, entry in counters.items():
        where = f"counters.{key}"
        if not KEY_RE.match(key):
            errors.append(f"{where}: malformed key (snake_case expected)")
        if not isinstance(entry, dict):
            errors.append(f"{where}: must be an object")
            continue

        for field in REQUIRED:
            if field not in entry:
                errors.append(f"{where}: missing field '{field}'")

        header = entry.get("export_header")
        if not isinstance(header, str) or not header.strip():
            errors.append(f"{where}: 'export_header' must be a non-empty string")
        elif header in headers:
            errors.append(
                f"{where}: 'export_header' {header!r} already used by "
                f"{headers[header]!r} — one export header can only name "
                f"one counter"
            )
        else:
            headers[header] = key

        category = entry.get("category")
        if category not in allowed:
            errors.append(
                f"{where}: unknown category ({category!r}) — "
                f"allowed: {sorted(allowed)}"
            )

        if not isinstance(entry.get("order"), int):
            errors.append(f"{where}: 'order' must be an integer")

        label = entry.get("label")
        if not isinstance(label, dict) or not label.get("en") or not label.get("fr"):
            errors.append(f"{where}: 'label' must carry non-empty 'en' and 'fr'")

        if "periodized" in entry and not isinstance(entry["periodized"], bool):
            errors.append(f"{where}: 'periodized' must be a boolean")

        # When a ladder stops being earnable (#99): the date the medal can
        # last be claimed, not the day the column leaves the export.
        #
        # Required in UTC and spelled out, because a bare date is ambiguous by
        # up to a day and these windows close on the hour.
        ends_at = entry.get("ends_at")
        if ends_at is not None:
            if not isinstance(ends_at, str):
                errors.append(f"{where}: 'ends_at' must be a string")
            else:
                try:
                    parsed = datetime.fromisoformat(ends_at.replace("Z", "+00:00"))
                except ValueError:
                    errors.append(
                        f"{where}: 'ends_at' ({ends_at!r}) is not an ISO 8601 "
                        f"timestamp, e.g. '2026-09-16T18:00:00Z'"
                    )
                else:
                    if parsed.tzinfo is None:
                        errors.append(
                            f"{where}: 'ends_at' ({ends_at!r}) carries no time "
                            f"zone — end it with 'Z' for UTC"
                        )
            # An end date on a counter with no thresholds changes nothing the
            # app does, so it is a contribution mistake rather than a choice.
            if not entry.get("tiers"):
                errors.append(
                    f"{where}: 'ends_at' without 'tiers' does nothing — only a "
                    f"badge ladder has an end to respect"
                )

        # Badge thresholds (§3.6): optional, but strictly increasing. Those
        # reserved for agents who have recursed continue the same ladder.
        ladder: list[float] = []
        for field in ("tiers", "recursed_tiers"):
            tiers = entry.get(field)
            if tiers is None:
                continue
            if not isinstance(tiers, list) or not tiers:
                errors.append(f"{where}: '{field}' must be a non-empty list")
                continue
            if field == "recursed_tiers" and not entry.get("tiers"):
                errors.append(f"{where}: 'recursed_tiers' without 'tiers'")
            for j, tier in enumerate(tiers):
                if not isinstance(tier, dict):
                    errors.append(f"{where}.{field}[{j}]: must be an object")
                    continue
                name, value = tier.get("name"), tier.get("value")
                if not isinstance(name, str) or not name:
                    errors.append(f"{where}.{field}[{j}]: missing 'name'")
                if not isinstance(value, (int, float)) or isinstance(value, bool):
                    errors.append(f"{where}.{field}[{j}]: 'value' must be a number")
                else:
                    ladder.append(value)
        if ladder != sorted(set(ladder)):
            errors.append(
                f"{where}: badge thresholds must be strictly increasing "
                f"(got: {ladder})"
            )

    # Every declared category must be used, except the catch-all 'other',
    # which is the app-side fallback for counters not yet enriched.
    used = {e.get("category") for e in counters.values() if isinstance(e, dict)}
    for unused in sorted(allowed - used - {"other"}):
        errors.append(f"declared but unused category: {unused!r}")

    return errors


REGISTRY_IN_REPO = "docs/registry/counters.json"


def check_against(path: Path, rev: str) -> list[str]:
    """Requires a later `updated_at` when the content moved since [rev]."""
    shown = subprocess.run(
        ["git", "show", f"{rev}:{REGISTRY_IN_REPO}"],
        capture_output=True,
        text=True,
    )
    if shown.returncode != 0:
        # No registry at that revision, or a revision this clone does not
        # have: nothing to compare with.
        print(f"(no registry at {rev} to compare with)")
        return []

    try:
        before = json.loads(shown.stdout)
    except json.JSONDecodeError:
        return []
    after = json.loads(path.read_text(encoding="utf-8"))

    def content(doc: dict) -> dict:
        return {k: v for k, v in doc.items() if k != "updated_at"}

    if content(before) == content(after):
        return []

    old, new = str(before.get("updated_at", "")), str(after["updated_at"])
    if new > old:
        return []
    return [
        f"the registry changed since {rev[:12]} but 'updated_at' did not move "
        f"forward ({old!r} -> {new!r}); installed apps would ignore the change. "
        "Use today's date, or a UTC timestamp for a second change today."
    ]


def main() -> int:
    default = Path(__file__).resolve().parent.parent / REGISTRY_IN_REPO
    parser = argparse.ArgumentParser()
    parser.add_argument("path", nargs="?", type=Path, default=default)
    parser.add_argument("--against", metavar="REV")
    args = parser.parse_args()
    path = args.path

    errors = validate(path)
    if not errors and args.against:
        errors = check_against(path, args.against)
    if errors:
        print(f"❌ {path}: {len(errors)} error(s)", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    doc = json.loads(path.read_text(encoding="utf-8"))
    print(
        f"✅ {path} is valid — {len(doc['counters'])} counters, "
        f"{len(doc['categories'])} categories."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
