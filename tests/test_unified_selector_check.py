"""Tests for docs/unified_selector_check.py."""
import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "docs"))

import unified_selector_check  # noqa: E402

DUMP = """@class TFNItemsDataViewController : TFNDataViewController
  - setSections:restoreScrollPosition: v@:@B
  - dataViewDidDisplay v@:
@class TFNDataViewController : NSObject
  prop stream T@
  ivar _timeline @
@class NSObject
"""

HOOKS = """%hook TFNItemsDataViewController
- (void)setSections:(NSArray*)sections restoreScrollPosition:(BOOL)r {
    id x = Getter(self, @"stream");
    Ivar v = class_getInstanceVariable(c, "_timeline");
    Class gone = objc_getClass("GoneClass");
}
%new
- (void)nfbOwn {
}
- (void)removedMethod:(id)a {
}
%end
%hook MissingClass
- (void)whatever {
}
%end
"""


class UnifiedSelectorCheckTests(unittest.TestCase):
    def run_check(self, strict=False):
        with tempfile.TemporaryDirectory() as tmp:
            dump = Path(tmp) / "dump.txt"
            hooks = Path(tmp) / "Unified.x"
            dump.write_text(DUMP, encoding="utf-8")
            hooks.write_text(HOOKS, encoding="utf-8")
            out = io.StringIO()
            args = [str(dump), "--sources", str(hooks)] + (["--strict"] if strict else [])
            with redirect_stdout(out):
                code = unified_selector_check.main(args)
            return code, out.getvalue()

    def test_reports_what_is_gone(self):
        code, out = self.run_check()
        self.assertEqual(code, 0)
        self.assertIn("hooked method missing: -[TFNItemsDataViewController removedMethod:]", out)
        self.assertIn("hooked class missing: MissingClass", out)
        self.assertIn("class missing: GoneClass", out)
        self.assertNotIn("nfbOwn", out)
        self.assertNotIn("setSections", out)
        self.assertNotIn("_timeline", out)
        self.assertNotIn(": stream", out)

    def test_strict_fails(self):
        code, _ = self.run_check(strict=True)
        self.assertEqual(code, 1)


if __name__ == "__main__":
    unittest.main()
