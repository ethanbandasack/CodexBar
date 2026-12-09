#!/usr/bin/env python3
"""Key-based 3-way git merge driver for Apple .strings localization files.

Git invokes this driver as:
    merge_strings_driver.py %O %A %B

Where:
    %O = ancestor (base) file
    %A = current (ours / HEAD; upstream during rebase) file — merged output is written here
    %B = other (theirs; replayed commit during rebase) file

Preserves current's comments, blank lines, and ordering. Automatically merges:
- Keys added by either side (inserted near their neighbor key when possible)
- Keys modified by only one side
- Keys deleted by only one side (when unchanged on the other)

Only reports a conflict (exit 1 with conflict markers) when both sides modify
or delete/modify the exact same key incompatibly. Falls back to `git merge-file`
if any input contains multi-line entries or unparseable syntax.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ENTRY_RE = re.compile(
    r'^(?P<indent>[ \t]*)"(?P<key>(?:\\.|[^"\\])*)"[ \t]*=[ \t]*"(?P<val>(?:\\.|[^"\\])*)"[ \t]*;[ \t]*(?P<trail>//.*|/\*.*\*/)?$'
)


def is_ignorable_line(line: str) -> bool:
    stripped = line.strip()
    return (
        stripped == ""
        or stripped.startswith("//")
        or (stripped.startswith("/*") and stripped.endswith("*/"))
    )


def parse_strings_file(text: str) -> tuple[list[tuple[str | None, str]], dict[str, tuple[str, str]]] | None:
    """Return (lines_with_keys, key_to_(value, raw_line)) or None if syntax is unsupported."""
    lines_with_keys: list[tuple[str | None, str]] = []
    entries: dict[str, tuple[str, str]] = {}
    in_block_comment = False

    for raw_line in text.splitlines():
        if in_block_comment:
            lines_with_keys.append((None, raw_line))
            if "*/" in raw_line:
                in_block_comment = False
            continue

        stripped = raw_line.strip()
        if stripped.startswith("/*") and "*/" not in stripped:
            in_block_comment = True
            lines_with_keys.append((None, raw_line))
            continue

        if is_ignorable_line(raw_line):
            lines_with_keys.append((None, raw_line))
            continue

        match = ENTRY_RE.match(raw_line)
        if not match:
            return None

        key = match.group("key")
        val = match.group("val")
        if key in entries:
            return None
        entries[key] = (val, raw_line)
        lines_with_keys.append((key, raw_line))

    return lines_with_keys, entries


def fallback_git_merge_file(base_path: str, curr_path: str, other_path: str) -> int:
    result = subprocess.run(
        ["git", "merge-file", curr_path, base_path, other_path],
        check=False,
    )
    return result.returncode


def merge_strings(base_text: str, curr_text: str, other_text: str) -> tuple[str, bool] | None:
    parsed_base = parse_strings_file(base_text)
    parsed_curr = parse_strings_file(curr_text)
    parsed_other = parse_strings_file(other_text)
    if parsed_base is None or parsed_curr is None or parsed_other is None:
        return None

    _, base_map = parsed_base
    curr_lines, curr_map = parsed_curr
    other_lines, other_map = parsed_other

    # Collect keys added solely by `other` and map each to its nearest preceding anchor key in `curr`.
    other_added_after: dict[str | None, list[str]] = {}
    last_anchor: str | None = None
    for key, raw_line in other_lines:
        if key is None:
            continue
        if key in curr_map:
            last_anchor = key
        elif key not in base_map:
            other_added_after.setdefault(last_anchor, []).append(raw_line)

    out_lines: list[str] = []
    has_conflict = False

    # Prepend keys added before the first shared anchor (only if any)
    # Place them at the end instead if last_anchor is None so file header comments stay on top.
    trailing_additions = other_added_after.pop(None, [])

    for key, raw_line in curr_lines:
        if key is None:
            out_lines.append(raw_line)
            continue

        b_entry = base_map.get(key)
        c_entry = curr_map[key]
        o_entry = other_map.get(key)

        b_val = b_entry[0] if b_entry else None
        c_val = c_entry[0]
        o_val = o_entry[0] if o_entry else None

        if o_val == b_val:
            # Other did not touch this key; keep current.
            out_lines.append(raw_line)
        elif c_val == b_val:
            # Current did not touch this key; take other's edit or deletion.
            if o_entry is not None:
                out_lines.append(o_entry[1])
        elif c_val == o_val:
            # Both sides converged on the same value.
            out_lines.append(raw_line)
        else:
            # True conflict on the same key.
            has_conflict = True
            out_lines.append("<<<<<<< HEAD")
            out_lines.append(raw_line)
            out_lines.append("=======")
            if o_entry is not None:
                out_lines.append(o_entry[1])
            out_lines.append(">>>>>>> other")

        if key in other_added_after:
            out_lines.extend(other_added_after.pop(key))

    for remaining in other_added_after.values():
        out_lines.extend(remaining)
    out_lines.extend(trailing_additions)

    trailing_newline = "\n" if (curr_text.endswith("\n") or other_text.endswith("\n")) else ""
    return "\n".join(out_lines) + trailing_newline, has_conflict


def main(argv: list[str]) -> int:
    if len(argv) < 4:
        print(f"Usage: {argv[0]} <base> <current> <other>", file=sys.stderr)
        return 2

    base_path, curr_path, other_path = argv[1], argv[2], argv[3]
    try:
        base_text = Path(base_path).read_text(encoding="utf-8")
        curr_text = Path(curr_path).read_text(encoding="utf-8")
        other_text = Path(other_path).read_text(encoding="utf-8")
    except UnicodeDecodeError:
        return fallback_git_merge_file(base_path, curr_path, other_path)

    merged = merge_strings(base_text, curr_text, other_text)
    if merged is None:
        return fallback_git_merge_file(base_path, curr_path, other_path)

    merged_text, has_conflict = merged
    Path(curr_path).write_text(merged_text, encoding="utf-8")
    return 1 if has_conflict else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
