#!/usr/bin/env python3
import collections
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SWIFT_CONFIG = ".swiftlint.yml"
DISABLE_DIRECTIVE = "swiftlint:" + "disable"


class RatchetError(Exception):
    pass


def run(cmd, cwd=ROOT, ok=(0,)):
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if proc.returncode not in ok:
        raise RatchetError(f"{' '.join(cmd[:4])} exit {proc.returncode}: {proc.stderr.strip()[-600:]}")
    return proc.stdout


def source_files(pattern):
    out = run(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", pattern])
    return sorted(p for p in out.split("\0") if p and os.path.isfile(os.path.join(ROOT, p)))


def read_lines(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
        return handle.read().split("\n")


def swift_findings():
    files = source_files("*.swift")
    if not files:
        raise RatchetError("no Swift file found")
    out = run(
        ["swiftlint", "lint", "--quiet", "--no-cache", "--config", ".swiftlint.yml", "--reporter", "json", "--", *files],
        ok=(0, 2),
    )
    found = [
        (os.path.relpath(os.path.realpath(v["file"]), os.path.realpath(ROOT)), v["line"], v["rule_id"])
        for v in json.loads(out)
    ]
    for path in files:
        for number, text in enumerate(read_lines(path), 1):
            if DISABLE_DIRECTIVE in text:
                found.append((path, number, "swiftlint_disable"))
    return found


def go_findings():
    out = run(["go", "run", "../scripts/qa/goignored.go"], cwd=os.path.join(ROOT, "backend"))
    found = []
    for row in out.splitlines():
        path, line, _, rule = row.split("\t")
        found.append((f"backend/{path}", int(line), rule))
    return found


PRODUCERS = {"swift": swift_findings, "go": go_findings}


def collect(language):
    cache = {}
    keys = collections.defaultdict(list)
    for path, line, rule in PRODUCERS[language]():
        if path not in cache:
            cache[path] = read_lines(path)
        keys[(rule, path, cache[path][line - 1].strip())].append(line)
    return keys


def baseline_path(language):
    return f"qa/baseline-{language}.json"


def parse_baseline(text):
    return collections.Counter({(rule, path, line): count for rule, path, line, count in json.loads(text)})


def local_baseline(language):
    full = os.path.join(ROOT, baseline_path(language))
    if not os.path.isfile(full):
        return None
    with open(full, encoding="utf-8") as handle:
        return parse_baseline(handle.read())


def merge_base():
    given = os.environ.get("PREQA_MERGE_BASE")
    if given:
        return given
    return run(["git", "merge-base", os.environ.get("PREQA_BASE", "origin/main"), "HEAD"]).strip()


def base_baseline(language):
    base = merge_base()
    path = baseline_path(language)
    if not run(["git", "ls-tree", "--name-only", base, "--", path]).strip():
        return None
    return parse_baseline(run(["git", "show", f"{base}:{path}"]))


def config_names(text):
    return set(re.findall(r"^  (?:- )?([\w./-]+):?$", text, re.M))


def removed_rules():
    base = merge_base()
    if not run(["git", "ls-tree", "--name-only", base, "--", SWIFT_CONFIG]).strip():
        return []
    now = config_names("\n".join(read_lines(SWIFT_CONFIG)))
    return sorted(config_names(run(["git", "show", f"{base}:{SWIFT_CONFIG}"])) - now)


def by_content(counter):
    total = collections.Counter()
    for (rule, _, line), count in counter.items():
        total[(rule, line)] += count
    return total


def grown(now, before):
    return sorted((by_content(now) - by_content(before)).items())


def check(language):
    found = collect(language)
    current = collections.Counter({key: len(lines) for key, lines in found.items()})
    allowed = local_baseline(language)
    if allowed is None:
        raise RatchetError(f"{baseline_path(language)} is missing")
    failures = []
    new = sorted(current - allowed)
    for rule, path, text in new:
        key = (rule, path, text)
        note = f" ({allowed[key]} of {current[key]} are baselined)" if allowed[key] else ""
        failures.extend(f"NEW {path}:{line}: {rule}: {text}{note}" for line in found[key])
    stale = sorted(allowed - current)
    failures.extend(f"STALE {path}: {rule}: {text}" for rule, path, text in stale)
    before = base_baseline(language)
    if before is not None:
        for (rule, text), extra in grown(allowed, before):
            failures.append(f"RAISED {baseline_path(language)}: {rule} +{extra}: {text}")
    if language == "swift":
        failures.extend(f"REMOVED {SWIFT_CONFIG}: {name}" for name in removed_rules())
    if failures:
        for failure in failures:
            print(failure)
        if stale and not new:
            print(f"Run: python3 -B scripts/qa/ratchet.py update {language}")
        print(f"ratchet {language}: FAIL, {len(new)} new, {len(stale)} stale")
        return 1
    totals = collections.Counter()
    for (rule, _, _), count in current.items():
        totals[rule] += count
    summary = ", ".join(f"{rule}={totals[rule]}" for rule in sorted(totals))
    print(f"ratchet {language}: PASS, baselined {sum(totals.values())} ({summary})")
    return 0


def update(language):
    current = collections.Counter({key: len(lines) for key, lines in collect(language).items()})
    before = local_baseline(language)
    if before is None:
        before = base_baseline(language)
    if before is not None:
        extra = grown(current, before)
        if extra:
            for (rule, text), count in extra:
                print(f"refused: {rule} +{count}: {text}")
            print(f"ratchet {language}: baseline can only go down; fix the new violations")
            return 1
    rows = [json.dumps([rule, path, text, current[(rule, path, text)]]) for rule, path, text in sorted(current)]
    os.makedirs(os.path.join(ROOT, "qa"), exist_ok=True)
    with open(os.path.join(ROOT, baseline_path(language)), "w", encoding="utf-8") as handle:
        handle.write("[\n" + ",\n".join(rows) + "\n]\n")
    print(f"ratchet {language}: wrote {sum(current.values())} to {baseline_path(language)}")
    return 0


def main(argv):
    actions = {"check": check, "update": update}
    if len(argv) != 2 or argv[0] not in actions or argv[1] not in PRODUCERS:
        print("usage: ratchet.py check|update swift|go", file=sys.stderr)
        return 2
    try:
        return actions[argv[0]](argv[1])
    except (RatchetError, OSError, ValueError) as exc:
        print(f"ratchet {argv[1]}: ERROR {exc}")
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
