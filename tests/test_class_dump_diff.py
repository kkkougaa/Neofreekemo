"""Tests for docs/class_dump_diff.py."""
import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
FIXTURES = Path(__file__).resolve().parent / "fixtures"

sys.path.insert(0, str(DOCS))

import class_dump_diff  # noqa: E402


def load_fixture(name):
    return (FIXTURES / name).read_text(encoding="utf-8")


class ParseDumpTests(unittest.TestCase):
    def test_parse_class(self):
        parsed = class_dump_diff.parse_dump(load_fixture("class_dump_old.txt"))
        self.assertIn("Alpha", parsed["classes"])
        alpha = parsed["classes"]["Alpha"]
        self.assertEqual(alpha["superclass"], "NSObject")
        self.assertEqual(alpha["ivars"]["name"], '@"NSString"')
        self.assertEqual(alpha["ivars"]["count"], "i")
        self.assertEqual(alpha["properties"]["title"], "(nonatomic,strong)")
        self.assertEqual(alpha["methods"]["+sharedInstance"], "@")
        self.assertEqual(alpha["methods"]["-greet:"], "@")

    def test_parse_category_distinct_from_class(self):
        parsed = class_dump_diff.parse_dump(load_fixture("class_dump_old.txt"))
        self.assertIn("Alpha(Helpers)", parsed["categories"])
        cat = parsed["categories"]["Alpha(Helpers)"]
        self.assertEqual(cat["class"], "Alpha")
        self.assertEqual(cat["category"], "Helpers")
        self.assertEqual(cat["methods"]["-helperCommon"], "@")
        # Category methods must not leak into the class body.
        self.assertNotIn("-helperCommon", parsed["classes"]["Alpha"]["methods"])

    def test_parser_tolerant(self):
        text = "\n\n@class Solo : NSObject\n\n  nonsense line here\n  ivar x i\n  unknownMember foo\nrandom top-level junk\n"
        parsed = class_dump_diff.parse_dump(text)
        self.assertEqual(parsed["classes"]["Solo"]["ivars"], {"x": "i"})
        self.assertEqual(parsed["classes"]["Solo"]["superclass"], "NSObject")

    def test_parse_empty(self):
        parsed = class_dump_diff.parse_dump("")
        self.assertEqual(parsed, {"classes": {}, "categories": {}})


class DiffDumpsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.diff = class_dump_diff.diff_dumps(
            class_dump_diff.parse_dump(load_fixture("class_dump_old.txt")),
            class_dump_diff.parse_dump(load_fixture("class_dump_new.txt")),
        )

    def test_added_and_removed_classes(self):
        self.assertEqual(self.diff["added_classes"], ["AddedClass"])
        self.assertEqual(self.diff["removed_classes"], ["RemovedClass"])

    def test_superclass_change(self):
        sc = self.diff["changed_classes"]["Alpha"]["superclass_change"]
        self.assertEqual(sc, {"old": "NSObject", "new": "UIResponder"})

    def test_ivar_changes(self):
        alpha = self.diff["changed_classes"]["Alpha"]
        self.assertEqual(alpha["added_ivars"], {"fresh": "B"})
        self.assertEqual(alpha["removed_ivars"], {"legacy": "d"})
        self.assertEqual(alpha["changed_ivars"], {"count": {"old": "i", "new": "q"}})

    def test_property_changes(self):
        alpha = self.diff["changed_classes"]["Alpha"]
        self.assertEqual(alpha["added_properties"], {"newProp": "(nonatomic,weak)"})
        self.assertEqual(alpha["removed_properties"], {"legacyProp": "(nonatomic,assign)"})
        self.assertEqual(
            alpha["changed_properties"],
            {"subtitle": {"old": "(nonatomic,copy)", "new": "(nonatomic,strong)"}},
        )

    def test_method_changes_distinguish_class_and_instance(self):
        alpha = self.diff["changed_classes"]["Alpha"]
        self.assertEqual(alpha["added_methods"]["+newFactory"], "@")
        self.assertEqual(alpha["added_methods"]["-brandNew"], "v")
        self.assertEqual(alpha["removed_methods"]["+deprecatedFactory"], "@")
        self.assertEqual(alpha["removed_methods"]["-oldMethod"], "v")
        self.assertEqual(
            alpha["changed_methods"], {"-greet:": {"old": "@", "new": "v"}}
        )

    def test_category_changes(self):
        self.assertEqual(self.diff["added_categories"], ["AddedClass(Fun)"])
        self.assertEqual(self.diff["removed_categories"], [])
        cat = self.diff["changed_categories"]["Alpha(Helpers)"]
        self.assertEqual(cat["added_methods"], {"-helperNew": "v"})
        self.assertEqual(cat["removed_methods"], {"-helperOld": "v"})
        self.assertEqual(
            cat["changed_methods"], {"+helperClassOld": {"old": "@", "new": "v"}}
        )
        self.assertIsNone(cat["superclass_change"])

    def test_unchanged_not_reported(self):
        self.assertNotIn("Beta", self.diff["changed_classes"])
        self.assertNotIn("Beta(Extras)", self.diff["changed_categories"])

    def test_summary_and_has_changes(self):
        self.assertTrue(self.diff["has_changes"])
        s = self.diff["summary"]
        self.assertEqual(s["added_classes"], 1)
        self.assertEqual(s["removed_classes"], 1)
        self.assertEqual(s["changed_classes"], 1)
        self.assertEqual(s["added_categories"], 1)
        self.assertEqual(s["changed_categories"], 1)
        self.assertGreater(s["total_changes"], 0)

    def test_no_diff(self):
        text = load_fixture("class_dump_old.txt")
        parsed = class_dump_diff.parse_dump(text)
        diff = class_dump_diff.diff_dumps(parsed, parsed)
        self.assertFalse(diff["has_changes"])
        self.assertEqual(diff["summary"]["total_changes"], 0)

    def test_diff_is_json_serialisable(self):
        json.dumps(self.diff)


class CliTests(unittest.TestCase):
    def run_cli(self, *args):
        return subprocess.run(
            [sys.executable, str(DOCS / "class_dump_diff.py"), *args],
            capture_output=True, text=True,
        )

    def test_cli_text(self):
        r = self.run_cli(str(FIXTURES / "class_dump_old.txt"), str(FIXTURES / "class_dump_new.txt"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Added Classes:", r.stdout)
        self.assertIn("AddedClass", r.stdout)
        self.assertIn("RemovedClass", r.stdout)
        self.assertIn("Summary:", r.stdout)

    def test_cli_json(self):
        r = self.run_cli(str(FIXTURES / "class_dump_old.txt"), str(FIXTURES / "class_dump_new.txt"), "--json")
        self.assertEqual(r.returncode, 0, r.stderr)
        data = json.loads(r.stdout)
        self.assertEqual(data["added_classes"], ["AddedClass"])
        self.assertTrue(data["has_changes"])

    def test_cli_strict_with_diff_exits_1(self):
        r = self.run_cli(str(FIXTURES / "class_dump_old.txt"), str(FIXTURES / "class_dump_new.txt"), "--strict")
        self.assertEqual(r.returncode, 1)

    def test_cli_strict_no_diff_exits_0(self):
        p = str(FIXTURES / "class_dump_old.txt")
        r = self.run_cli(p, p, "--strict")
        self.assertEqual(r.returncode, 0)

    def test_cli_non_strict_with_diff_exits_0(self):
        r = self.run_cli(str(FIXTURES / "class_dump_old.txt"), str(FIXTURES / "class_dump_new.txt"))
        self.assertEqual(r.returncode, 0)

    def test_cli_missing_file_exits_2(self):
        r = self.run_cli("/nonexistent/old.txt", str(FIXTURES / "class_dump_new.txt"))
        self.assertEqual(r.returncode, 2)

    def test_cli_bad_args_exits_2(self):
        r = self.run_cli()  # missing required args -> argparse exits 2
        self.assertEqual(r.returncode, 2)


if __name__ == "__main__":
    unittest.main()
