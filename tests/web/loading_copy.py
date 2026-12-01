"""Verify the saved-progress note rendered into the public loading page."""
import json
from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import web_build


class LoadingCopy(unittest.TestCase):
    def message(self, variant, deployment):
        copy = json.loads((ROOT / "web/copy.json").read_text(encoding="utf8"))
        template = (ROOT / "web/shell.html").read_text(encoding="utf8")
        self.assertRegex(template, r'<p id="storage">')
        page = web_build.render_loading_shell(template, copy, variant, deployment)
        return re.search(r'<p id="storage">([^<]+)</p>', page).group(1)

    def test_github_preview_explains_save_isolation(self):
        self.assertEqual(
            self.message("preview", "github"),
            "进度保存在当前浏览器；预览与正式版的存档分别保存。",
        )

    def test_modelscope_preview_preserves_its_channel_but_uses_local_notice(self):
        self.assertEqual(self.message("preview", "modelscope"), "进度保存在当前浏览器。")

    def test_github_main_uses_local_notice(self):
        self.assertEqual(self.message("main", "github"), "进度保存在当前浏览器。")


if __name__ == "__main__":
    unittest.main()
