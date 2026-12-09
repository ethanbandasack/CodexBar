#!/usr/bin/env python3
"""Unit tests for Scripts/merge_strings_driver.py."""

from __future__ import annotations

import unittest
from pathlib import Path

from merge_strings_driver import merge_strings, parse_strings_file


class MergeStringsDriverTests(unittest.TestCase):
    def test_auto_merges_adjacent_upstream_insertion_and_local_rewording(self) -> None:
        base = (
            '/* header */\n'
            '"%d more accounts ready" = "%d plus de comptes prêts";\n'
            '"%d percent" = "%d pourcentage";\n'
        )
        upstream = (
            '/* header */\n'
            '"%d more accounts ready" = "%d plus de comptes prêts";\n'
            '"Show fewer accounts" = "Afficher moins de comptes";\n'
            '"%d percent" = "%d pourcentage";\n'
        )
        fork = (
            '/* header */\n'
            '"%d more accounts ready" = "%d comptes supplémentaires prêts";\n'
            '"%d percent" = "%d pour cent";\n'
            '"Custom fork key" = "Clé fork";\n'
        )

        result = merge_strings(base, upstream, fork)
        self.assertIsNotNone(result)
        merged, has_conflict = result
        self.assertFalse(has_conflict)
        self.assertEqual(
            merged,
            (
                '/* header */\n'
                '"%d more accounts ready" = "%d comptes supplémentaires prêts";\n'
                '"Show fewer accounts" = "Afficher moins de comptes";\n'
                '"%d percent" = "%d pour cent";\n'
                '"Custom fork key" = "Clé fork";\n'
            ),
        )

    def test_reports_conflict_when_both_sides_edit_same_key(self) -> None:
        base = '"A" = "old";\n'
        upstream = '"A" = "upstream";\n'
        fork = '"A" = "fork";\n'

        result = merge_strings(base, upstream, fork)
        self.assertIsNotNone(result)
        merged, has_conflict = result
        self.assertTrue(has_conflict)
        self.assertIn("<<<<<<< HEAD", merged)
        self.assertIn('"A" = "upstream";', merged)
        self.assertIn('"A" = "fork";', merged)

    def test_parses_repo_fr_localizable_strings(self) -> None:
        repo_root = Path(__file__).resolve().parent.parent
        fr_strings = repo_root / "Sources/CodexBar/Resources/fr.lproj/Localizable.strings"
        parsed = parse_strings_file(fr_strings.read_text(encoding="utf-8"))
        self.assertIsNotNone(parsed)


if __name__ == "__main__":
    unittest.main()
