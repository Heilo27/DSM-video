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
APPLE = "DS Video clone/"
FASTLANE = APPLE + "fastlane/"
PROJECT = APPLE + "DSM Video.xcodeproj"
IOS_SCHEME = "DSM Video"
TVOS_SCHEME = "DS Video clone tvOS"
TEST_TARGET = "DSM VideoTests"
TEST_SOURCES = APPLE + "DS Video cloneTests/"
TEST_TOOLING = ("scripts/qa/", "qa.toml")
MODULE_FILES = (BACKEND + "go.mod", BACKEND + "go.sum")
SHARED_INPUTS = ("docs/test-vectors/",)
GO_INPUTS = ("scripts/sprint-convert.sh", "tools/convert-library.sh", *SHARED_INPUTS)
SWIFT_INPUTS = ("spk/DSVideoServer/INFO", "scripts/check-tvos-focus.sh", *SHARED_INPUTS)
NOT_TEST_INPUTS = re.compile(
    r"(?:docs|designs|tvos|spk|tools|scripts|qa|\.github|DS Video clone/fastlane)/"
    r"|[^/]+\.(?:md|sh)$"
    r"|(?:Brewfile|\.gitignore|\.mcp\.json|\.swiftlint\.yml)$"
)
REASONS_SHOWN = 20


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


def go_selection(changed):
    packages = go_packages()
    everything = sorted(p["ImportPath"] for p in packages)
    by_dir = {os.path.relpath(os.path.realpath(p["Dir"]), os.path.realpath(ROOT)): p for p in packages}
    test_text = {
        package["ImportPath"]: "".join(
            read(os.path.join(folder, f)) for f in os.listdir(os.path.join(ROOT, folder)) if f.endswith("_test.go")
        )
        for folder, package in by_dir.items()
    }
    touched = {}
    full = {}
    for path in changed:
        name = os.path.basename(path)
        holders = [] if path.endswith(".go") else [p for p, text in test_text.items() if name in text]
        if path.startswith(TEST_TOOLING):
            full[path] = "test tooling changed, all packages"
        elif path in MODULE_FILES:
            full[path] = "module file changed, all packages"
        elif path.startswith(BACKEND):
            folder = os.path.dirname(path)
            while folder and folder not in by_dir:
                folder = os.path.dirname(folder)
            if not folder:
                full[path] = "backend file outside every package, all packages"
                continue
            for package in [by_dir[folder]["ImportPath"], *holders]:
                touched.setdefault(package, path)
        elif holders:
            for package in holders:
                touched.setdefault(package, path)
        elif path.startswith(GO_INPUTS):
            full[path] = "Go test input, all packages"
        elif not path.startswith(APPLE) and not NOT_TEST_INPUTS.match(path):
            full[path] = "unknown file, all packages"
    reasons = [f"{path}: {why}" for path, why in full.items()]
    if full:
        return everything, reasons
    deps = {p["ImportPath"]: set(p.get("Deps", [])) | {p["ImportPath"]} for p in packages}
    selected = []
    for package in packages:
        reach = set(deps[package["ImportPath"]])
        for imported in package.get("TestImports", []) + package.get("XTestImports", []):
            reach |= deps.get(imported, set())
        hits = sorted(reach & set(touched))
        if hits:
            selected.append(package["ImportPath"])
            reasons.append(f"{package['ImportPath']}: reaches {touched[hits[0]]}")
    return sorted(selected), reasons


def report(label, reasons):
    for reason in reasons[:REASONS_SHOWN]:
        print(f"{label}: {reason}")
    if len(reasons) > REASONS_SHOWN:
        print(f"{label}: and {len(reasons) - REASONS_SHOWN} more reason(s)")
    sys.stdout.flush()


def why(reasons):
    extra = f" (+{len(reasons) - 1} more)" if len(reasons) > 1 else ""
    return f"{reasons[0]}{extra}"


def run_go_test(packages):
    process = subprocess.Popen(
        ["go", "test", "-count=1", "-json", *packages],
        cwd=os.path.join(ROOT, BACKEND), stdout=subprocess.PIPE, text=True, errors="replace",
    )
    held = {}
    executed = 0
    for line in process.stdout:
        try:
            event = json.loads(line)
        except ValueError:
            print(line, end="")
            continue
        action = event.get("Action")
        package = event.get("Package", "")
        test = event.get("Test")
        if action in ("output", "build-output"):
            if test:
                held.setdefault((package, test), []).append(event.get("Output", ""))
            else:
                print(event.get("Output", ""), end="")
        elif test and action in ("pass", "fail", "skip"):
            executed += action != "skip"
            lines = held.pop((package, test), [])
            if action == "fail":
                print("".join(lines), end="")
        elif action == "fail":
            for key in [k for k in held if k[0] == package]:
                print("".join(held.pop(key)), end="")
    return process.wait(), executed


def go_tests():
    selected, reasons = go_selection(changed_files())
    if not selected:
        print("go tests: not run, no changed file is a Go test input")
        return 0
    report("go tests", reasons)
    print(f"go tests: running {len(selected)} package(s): {' '.join(selected)}", flush=True)
    code, executed = run_go_test(selected)
    verdict = "FAIL" if code else "PASS" if executed else "NO TEST RAN"
    print(f"go tests: {verdict}, {executed} test(s) in {len(selected)} package(s), {why(reasons)}")
    return code or (0 if executed else 1)


def swift_selection(changed):
    test_text = "".join(
        read(os.path.relpath(os.path.join(folder, f), ROOT))
        for folder, _, files in os.walk(os.path.join(ROOT, TEST_SOURCES))
        for f in files
        if f.endswith(".swift")
    )
    reasons = []
    for path in changed:
        if path.startswith(TEST_TOOLING):
            reason = "test tooling changed"
        elif path.startswith(APPLE) and not path.startswith(FASTLANE):
            reason = "app or test file"
        elif os.path.basename(path) in test_text:
            reason = "named in a Swift test"
        elif path.startswith(SWIFT_INPUTS):
            reason = "Swift test input"
        elif path.startswith(BACKEND) or NOT_TEST_INPUTS.match(path):
            continue
        else:
            reason = "unknown file"
        reasons.append(f"{path}: {reason}")
    return reasons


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
    reasons = swift_selection(changed_files())
    if not reasons:
        print("swift tests: not run, no changed file is a Swift test input")
        return 0
    report("swift tests", reasons)
    print(f"swift tests: running the full {TEST_TARGET} target", flush=True)
    udid, lock = take_simulator()
    work = tempfile.mkdtemp(prefix="dsv-preqa-")
    bundle = os.path.join(work, "tests.xcresult")
    try:
        extra = ["-resultBundlePath", bundle, "-parallel-testing-enabled", "NO", f"-only-testing:{TEST_TARGET}"]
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
        print(f"swift tests: {'PASS' if passed else 'FAIL'}, {total} run, {failed} failed, full target, {why(reasons)}")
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
