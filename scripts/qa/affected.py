#!/usr/bin/env python3
import json
import os
import shutil
import subprocess
import sys
import tempfile

from ratchet import ROOT, RatchetError, merge_base, run

BACKEND = "backend/"
APPLE = "DS Video clone/"
PROJECT = APPLE + "DSM Video.xcodeproj"
IOS_SCHEME = "DSM Video"
TVOS_SCHEME = "DS Video clone tvOS"
TEST_TARGET = "DSM VideoTests"


def changed_files():
    tracked = run(["git", "diff", "-z", "--name-only", "--no-renames", merge_base()])
    untracked = run(["git", "ls-files", "-z", "--others", "--exclude-standard"])
    return sorted({p for p in (tracked + untracked).split("\0") if p})


def affecting(changed, other_tree):
    return [
        path for path in changed
        if not path.startswith(other_tree)
        and not (path.endswith(".md") and not path.startswith((BACKEND, APPLE)))
    ]


def why(paths):
    extra = f" (+{len(paths) - 1} more)" if len(paths) > 1 else ""
    return f"because {paths[0]} changed{extra}"


def run_go_test():
    process = subprocess.Popen(
        ["go", "test", "-count=1", "-json", "./..."],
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
    paths = affecting(changed_files(), APPLE)
    if not paths:
        print("go tests: not run, only app files or documentation changed")
        return 0
    print(f"go tests: running every package, {why(paths)}", flush=True)
    code, executed = run_go_test()
    verdict = "FAIL" if code else "PASS" if executed else "NO TEST RAN"
    print(f"go tests: {verdict}, {executed} test(s) run, all packages, {why(paths)}")
    return code or (0 if executed else 1)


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
    paths = affecting(changed_files(), BACKEND)
    if not paths:
        print("swift tests: not run, only backend files or documentation changed")
        return 0
    print(f"swift tests: running the full {TEST_TARGET} target, {why(paths)}", flush=True)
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
        failed = summary.get("failedTests", 0)
        executed = summary.get("passedTests", 0) + summary.get("expectedFailures", 0) + failed
        verdict = "FAIL" if code or failed else "PASS" if executed else "NO TEST RAN"
        print(f"swift tests: {verdict}, {executed} test(s) run, {failed} failed, full target, {why(paths)}")
        return 0 if verdict == "PASS" else code or 1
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
