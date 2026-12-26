#!/usr/bin/env python3
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

from ratchet import ROOT, RatchetError, merge_base, run

BACKEND = "backend/"
PROJECT = "DS Video clone/DSM Video.xcodeproj"
IOS_SCHEME = "DSM Video"
TVOS_SCHEME = "DS Video clone tvOS"
TEST_TARGET = "DSM VideoTests"
APP_SOURCES = "DS Video clone/DSM Video/"
TEST_SOURCES = "DS Video clone/DS Video cloneTests/"
SOURCE_SCAN_MARK = "#filePath"
TYPE_DECLARATION = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|internal|private|fileprivate|final|nonisolated|indirect)\s+)*"
    r"(?:struct|class|enum|actor|protocol|extension)\s+(\w+)",
    re.MULTILINE,
)


def changed_files():
    tracked = run(["git", "diff", "-z", "--name-only", "--no-renames", merge_base()])
    untracked = run(["git", "ls-files", "-z", "--others", "--exclude-standard"])
    return sorted({p for p in (tracked + untracked).split("\0") if p})


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8", errors="replace") as handle:
        return handle.read()


def go_packages():
    out = run(["go", "list", "-json=ImportPath,Dir,Deps,TestImports,XTestImports", "./..."], cwd=os.path.join(ROOT, BACKEND))
    decoder = json.JSONDecoder()
    packages = []
    position = 0
    while position < len(out.rstrip()):
        package, position = decoder.raw_decode(out, position)
        packages.append(package)
        while position < len(out) and out[position].isspace():
            position += 1
    return packages


def affected_go_packages(changed):
    packages = go_packages()
    if any(p in (BACKEND + "go.mod", BACKEND + "go.sum") for p in changed):
        return sorted(p["ImportPath"] for p in packages)
    by_dir = {os.path.relpath(os.path.realpath(p["Dir"]), os.path.realpath(ROOT)): p for p in packages}
    deps = {p["ImportPath"]: set(p.get("Deps", [])) | {p["ImportPath"]} for p in packages}
    touched = set()
    for path in changed:
        if path.startswith(BACKEND):
            folder = os.path.dirname(path)
            while folder and folder not in by_dir:
                folder = os.path.dirname(folder)
            if folder:
                touched.add(by_dir[folder]["ImportPath"])
            continue
        name = os.path.basename(path)
        for folder, package in by_dir.items():
            tests = [f for f in os.listdir(os.path.join(ROOT, folder)) if f.endswith("_test.go")]
            if any(name in read(os.path.join(folder, f)) for f in tests):
                touched.add(package["ImportPath"])
    selected = []
    for package in packages:
        reach = set(deps[package["ImportPath"]])
        for imported in package.get("TestImports", []) + package.get("XTestImports", []):
            reach |= deps.get(imported, set())
        if reach & touched:
            selected.append(package["ImportPath"])
    return sorted(selected)


def go_tests():
    selected = affected_go_packages(changed_files())
    if not selected:
        print("go tests: no affected package")
        return 0
    print(f"go tests: {len(selected)} affected package(s)", flush=True)
    code = subprocess.run(["go", "test", *selected], cwd=os.path.join(ROOT, BACKEND)).returncode
    print(f"go tests: {'PASS' if code == 0 else 'FAIL'}, {len(selected)} package(s)")
    return code


def affected_swift_suites(changed):
    swift = [p for p in changed if p.endswith(".swift")]
    sources = [p for p in swift if p.startswith(APP_SOURCES)]
    edited_tests = [p for p in swift if p.startswith(TEST_SOURCES)]
    test_files = {
        os.path.join(TEST_SOURCES, f): read(os.path.join(TEST_SOURCES, f))
        for f in sorted(os.listdir(os.path.join(ROOT, TEST_SOURCES)))
        if f.endswith(".swift")
    }
    symbols = set()
    for path in sources + [p for p in edited_tests if "@Test" not in test_files.get(p, "@Test")]:
        symbols.add(os.path.basename(path).split(".")[0].split("+")[0])
        if os.path.isfile(os.path.join(ROOT, path)):
            symbols.update(TYPE_DECLARATION.findall(read(path)))
    mentions = re.compile(r"\b(?:" + "|".join(map(re.escape, sorted(symbols))) + r")\b") if symbols else None
    selected = set()
    for path, text in test_files.items():
        suites = suite_blocks(text)
        if path in edited_tests or (sources and SOURCE_SCAN_MARK in text):
            selected.update(suites)
        elif mentions and mentions.search(text):
            named = [name for name, block in suites.items() if mentions.search(block)]
            selected.update(named or suites)
    return sorted(selected)


def suite_blocks(text):
    declarations = list(TYPE_DECLARATION.finditer(text))
    ends = [found.start() for found in declarations[1:]] + [len(text)]
    blocks = {}
    for found, end in zip(declarations, ends):
        block = text[found.start():end]
        if "@Test" in block:
            blocks[found.group(1)] = blocks.get(found.group(1), "") + block
    return blocks


def derived_data(platform):
    base = os.environ.get("SF_DERIVED_DATA") or os.path.join(ROOT, "build", "preqa-dd")
    return os.path.join(base, platform)


def xcodebuild(action, scheme, destination, platform, extra=()):
    cmd = [
        "xcodebuild", action, "-project", PROJECT, "-scheme", scheme, "-destination", destination,
        "-derivedDataPath", derived_data(platform), "-quiet", "ARCHS=arm64", *extra,
    ]
    return subprocess.run(cmd, cwd=ROOT).returncode


def swift_build():
    for action, scheme, platform, destination in (
        ("build-for-testing", IOS_SCHEME, "ios", "generic/platform=iOS Simulator"),
        ("build", TVOS_SCHEME, "tvos", "generic/platform=tvOS Simulator"),
    ):
        code = xcodebuild(action, scheme, destination, platform)
        if code != 0:
            print(f"swift build: FAIL {platform}")
            return code
    print("swift build: PASS ios and tvos")
    return 0


def take_simulator():
    given = os.environ.get("SF_UDID")
    if given:
        return given, None
    scripts = os.path.expanduser("~/.claude/scripts")
    cap = json.loads(run([sys.executable, os.path.join(scripts, "simcap.py"), "status"]))["cap"]
    locks = os.path.expanduser("~/.claude/state/qa/simpool")
    os.makedirs(locks, exist_ok=True)
    version = os.environ.get("QA_JOB_SIM_IOS", "27.0")
    pool = os.path.join(scripts, "qa-pool-sim")
    udid = run([sys.executable, pool, "take", locks, str(os.getpid()), str(max(1, int(cap))), version]).strip()
    return udid, os.path.join(locks, udid)


def swift_tests():
    suites = affected_swift_suites(changed_files())
    if not suites:
        print("swift tests: no affected suite")
        return 0
    print(f"swift tests: {len(suites)} affected suite(s)", flush=True)
    udid, lock = take_simulator()
    work = tempfile.mkdtemp(prefix="dsv-preqa-")
    bundle = os.path.join(work, "tests.xcresult")
    try:
        only = [f"-only-testing:{TEST_TARGET}/{suite}" for suite in suites]
        extra = ["-resultBundlePath", bundle, "-parallel-testing-enabled", "NO", *only]
        code = xcodebuild("test", IOS_SCHEME, f"platform=iOS Simulator,id={udid}", "ios", extra)
        if not os.path.isdir(bundle):
            print(f"swift tests: FAIL, no result bundle (xcodebuild exit {code})")
            return code or 1
        summary = json.loads(run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle]))
        for failure in summary.get("testFailures", []):
            print(f"{failure.get('testIdentifierString')}: {failure.get('failureText')}")
        total = summary.get("totalTestCount", 0)
        failed = summary.get("failedTests", 0)
        passed = code == 0 and total > 0 and failed == 0
        print(f"swift tests: {'PASS' if passed else 'FAIL'}, {total} run, {failed} failed, {len(suites)} suite(s)")
        return 0 if passed else code or 1
    finally:
        shutil.rmtree(work, ignore_errors=True)
        if lock:
            shutil.rmtree(lock, ignore_errors=True)


def main(argv):
    actions = {"go-tests": go_tests, "swift-build": swift_build, "swift-tests": swift_tests}
    if len(argv) != 1 or argv[0] not in actions:
        print("usage: affected.py go-tests|swift-build|swift-tests", file=sys.stderr)
        return 2
    try:
        return actions[argv[0]]()
    except (RatchetError, OSError, ValueError, KeyError) as exc:
        print(f"affected {argv[0]}: ERROR {exc}")
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
