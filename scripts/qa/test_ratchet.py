import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ratchet.py")
CONFIG = r"""only_rules:
  - force_try
  - force_cast
  - custom_rules
force_try:
  severity: error
custom_rules:
  optional_try:
    regex: '\btry\?'
    match_kinds: keyword
    message: "try? drops the error"
    severity: error
"""
APP = "let first = try! load()\nlet second = try? load()\nlet third = 1\n"
BASELINE = "qa/baseline-swift.json"


def git(root, *args):
    cmd = ["git", "-c", "user.name=t", "-c", "user.email=t@localhost", *args]
    return subprocess.run(cmd, cwd=root, capture_output=True, text=True, check=True).stdout.strip()


def write(root, path, text):
    full = os.path.join(root, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w", encoding="utf-8") as handle:
        handle.write(text)


def read(root, path):
    with open(os.path.join(root, path), encoding="utf-8") as handle:
        return handle.read()


def ratchet(root, action, base):
    env = {**os.environ, "PREQA_MERGE_BASE": base}
    cmd = [sys.executable, "-B", "scripts/qa/ratchet.py", action, "swift"]
    done = subprocess.run(cmd, cwd=root, env=env, capture_output=True, text=True)
    return done.returncode, done.stdout + done.stderr


class SwiftLintConfigGuard(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.template = tempfile.mkdtemp(prefix="ratchet-template-")
        git(cls.template, "init", "-q")
        os.makedirs(os.path.join(cls.template, "scripts/qa"))
        shutil.copy(SCRIPT, os.path.join(cls.template, "scripts/qa/ratchet.py"))
        write(cls.template, ".swiftlint.yml", CONFIG)
        write(cls.template, "App/Legacy.swift", APP)
        write(cls.template, "Clean/Model.swift", "let value = 2\n")
        git(cls.template, "add", "-A")
        git(cls.template, "commit", "-qm", "sources")
        code, out = ratchet(cls.template, "update", git(cls.template, "rev-parse", "HEAD"))
        assert code == 0, out
        git(cls.template, "add", "-A")
        git(cls.template, "commit", "-qm", "baseline")
        cls.base = git(cls.template, "rev-parse", "HEAD")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.template, ignore_errors=True)

    def setUp(self):
        self.work = tempfile.mkdtemp(prefix="ratchet-case-")
        self.addCleanup(shutil.rmtree, self.work, True)
        self.root = os.path.join(self.work, "repo")
        shutil.copytree(self.template, self.root)

    def config(self, old, new):
        self.assertIn(old, CONFIG)
        write(self.root, ".swiftlint.yml", CONFIG.replace(old, new, 1))

    def append(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "a", encoding="utf-8") as handle:
            handle.write(text)

    def assert_passes(self):
        code, out = ratchet(self.root, "check", self.base)
        self.assertEqual(code, 0, out)

    def assert_fails(self, *expected):
        code, out = ratchet(self.root, "check", self.base)
        self.assertEqual(code, 1, out)
        for text in expected:
            self.assertIn(text, out)

    def assert_refused(self, *expected):
        before = read(self.root, BASELINE)
        code, out = ratchet(self.root, "update", self.base)
        self.assertEqual(code, 1, out)
        self.assertEqual(read(self.root, BASELINE), before, out)
        self.assert_fails(*expected)

    def test_unchanged_config_passes(self):
        self.assert_passes()

    def test_blank_line_edit_passes(self):
        self.config("force_try:\n", "\nforce_try:\n")
        self.assert_passes()

    def test_removed_rule_with_findings_is_refused(self):
        self.config("  - force_try\n", "")
        self.assert_refused("REMOVED .swiftlint.yml rule: force_try", "LOST App/Legacy.swift:1: force_try", "person must approve")

    def test_removed_rule_fails_with_a_hand_edited_baseline(self):
        self.config("  - force_try\n", "")
        rows = [row for row in json.loads(read(self.root, BASELINE)) if row[0] != "force_try"]
        write(self.root, BASELINE, json.dumps(rows))
        self.assert_fails("REMOVED .swiftlint.yml rule: force_try")

    def test_removed_rule_with_no_findings_is_refused(self):
        self.config("  - force_cast\n", "")
        self.assert_refused("REMOVED .swiftlint.yml rule: force_cast")

    def test_narrower_regex_that_loses_a_finding_is_refused(self):
        self.config(r"regex: '\btry\?'", r"regex: '\btry\?\s+fetch'")
        self.assert_refused("LOST App/Legacy.swift:2: optional_try")

    def test_narrower_regex_that_keeps_every_finding_is_refused(self):
        self.config(r"regex: '\btry\?'", r"regex: '\btry\?\s+load'")
        self.assert_refused("CHANGED .swiftlint.yml setting: custom_rules: optional_try: regex:")

    def test_excluded_folder_with_findings_is_refused(self):
        self.config("only_rules:\n", "excluded:\n  - App\nonly_rules:\n")
        self.assert_refused("LOST App/Legacy.swift:1: force_try", "CHANGED .swiftlint.yml setting: excluded:")

    def test_excluded_folder_with_no_findings_is_refused(self):
        self.config("only_rules:\n", "excluded:\n  - Clean\nonly_rules:\n")
        self.assert_refused("CHANGED .swiftlint.yml setting: excluded:")

    def test_smaller_included_is_refused(self):
        self.config("only_rules:\n", "included:\n  - App\nonly_rules:\n")
        self.assert_refused("CHANGED .swiftlint.yml setting: included:")

    def test_excluded_path_inside_one_rule_is_refused(self):
        self.config("    match_kinds: keyword\n", "    match_kinds: keyword\n    excluded: 'Clean/.*'\n")
        self.assert_refused("CHANGED .swiftlint.yml setting: custom_rules: optional_try: excluded:")

    def test_new_violation_behind_an_excluded_folder_fails(self):
        self.config("only_rules:\n", "excluded:\n  - Clean\nonly_rules:\n")
        self.append("Clean/Model.swift", "let other = try! load()\n")
        self.assert_refused("NEW under the merge-base .swiftlint.yml: force_try")

    def test_nested_config_has_no_effect(self):
        write(self.root, "App/.swiftlint.yml", "only_rules:\n  - force_cast\n")
        self.assert_passes()
        self.append("App/Legacy.swift", "let fourth = try! save()\n")
        self.assert_fails("NEW App/Legacy.swift:4: force_try")

    def test_stricter_config_with_nothing_to_fix_passes(self):
        added = CONFIG.replace("  - custom_rules\n", "  - custom_rules\n  - force_unwrapping\n", 1)
        added += "  fatal:\n    regex: 'fatalError'\n    severity: error\n"
        write(self.root, ".swiftlint.yml", added)
        code, out = ratchet(self.root, "update", self.base)
        self.assertEqual(code, 0, out)
        self.assert_passes()

    def test_stricter_config_cannot_grow_the_baseline(self):
        write(self.root, ".swiftlint.yml", CONFIG + "  third:\n    regex: 'third'\n    severity: error\n")
        self.assert_refused("NEW App/Legacy.swift:3: third")
        rows = json.loads(read(self.root, BASELINE)) + [["third", "App/Legacy.swift", "let third = 1", 1]]
        write(self.root, BASELINE, json.dumps(rows))
        self.assert_fails("RAISED qa/baseline-swift.json: third")

    def test_stricter_config_passes_once_its_findings_are_fixed(self):
        write(self.root, ".swiftlint.yml", CONFIG + "  third:\n    regex: 'third'\n    severity: error\n")
        write(self.root, "App/Legacy.swift", APP.replace("third", "last"))
        self.assert_passes()


if __name__ == "__main__":
    result = unittest.main(exit=False).result
    passed = result.wasSuccessful() and result.testsRun > 0
    sys.stderr.flush()
    print(f"ratchet tests: {'PASS' if passed else 'FAIL'}, {result.testsRun} run", flush=True)
    sys.exit(0 if passed else 1)
