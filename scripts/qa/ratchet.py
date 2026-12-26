#!/usr/bin/env python3
import collections
import json
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SWIFT_CONFIG = ".swiftlint.yml"
DISABLE_DIRECTIVE = "swiftlint:" + "disable"
APPROVAL = (
    f"{SWIFT_CONFIG} may only become stricter: add a rule and fix what it reports in the same change. "
    "A relaxation needs a person to approve it; this check cannot pass one."
)
COSMETIC_KEYS = ("message:", "name:", "severity:")
SCOPE_KEYS = {
    "excluded", "included", "disabled_rules", "opt_in_rules", "only_rules",
    "analyzer_rules", "parent_config", "child_config",
}
SHOWN_PER_KIND = 8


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


def swift_findings(config=SWIFT_CONFIG):
    files = source_files("*.swift")
    if not files:
        raise RatchetError("no Swift file found")
    out = run(
        ["swiftlint", "lint", "--quiet", "--no-cache", "--config", config, "--reporter", "json", "--", *files],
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


def keyed(findings):
    cache = {}
    keys = collections.defaultdict(list)
    for path, line, rule in findings:
        if path not in cache:
            cache[path] = read_lines(path)
        keys[(rule, path, cache[path][line - 1].strip())].append(line)
    return keys


def collect(language):
    return keyed(PRODUCERS[language]())


def counts(found):
    return collections.Counter({key: len(lines) for key, lines in found.items()})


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


def base_file(path):
    base = merge_base()
    if not run(["git", "ls-tree", "--name-only", base, "--", path]).strip():
        return None
    return run(["git", "show", f"{base}:{path}"])


def base_baseline(language):
    text = base_file(baseline_path(language))
    return None if text is None else parse_baseline(text)


def merge_base_lint():
    before = base_file(SWIFT_CONFIG)
    after = "\n".join(read_lines(SWIFT_CONFIG))
    if before is None or before == after:
        return None
    with tempfile.NamedTemporaryFile("w", dir=ROOT, prefix=".swiftlint-base-", suffix=".yml", encoding="utf-8") as handle:
        handle.write(before)
        handle.flush()
        return before, after, keyed(swift_findings(handle.name))


def opens_list(line):
    return line.endswith(":") and not line.startswith("- ")


def config_settings(text):
    settings = collections.Counter()
    stack = []
    for raw in text.split("\n"):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        depth = len(raw) - len(raw.lstrip())
        item = line.startswith("- ")
        while stack and (stack[-1][0] > depth or stack[-1][0] == depth and not (item and opens_list(stack[-1][1]))):
            stack.pop()
        stack.append((depth, line))
        settings[tuple(entry for _, entry in stack)] += 1
    return settings


def rule_names(settings):
    names = set()
    for path in settings:
        if len(path) == 2 and path[0] == "only_rules:":
            names.add(path[1].removeprefix("- ").strip("'\""))
        if len(path) == 2 and path[0] == "custom_rules:":
            names.add(path[1].rstrip(":"))
    return names


def removed_rules(old, new):
    return sorted(rule_names(old) - rule_names(new))


def located(found):
    return collections.Counter((path, line, rule) for (rule, path, _), lines in found.items() for line in lines)


def lost_findings(old_found, new_found):
    return sorted((located(old_found) - located(new_found)).elements())


def adds_a_rule(path, old, new):
    if path[0] == "only_rules:" and len(path) == 2:
        return path[1].startswith("- ")
    if path[0] == "custom_rules:" and len(path) > 1:
        block = path[:2]
        return block not in old and any(p[:2] == block and len(p) == 3 and p[2].startswith("regex:") for p in new)
    name = path[0].rstrip(":")
    return path[:1] not in old and name not in SCOPE_KEYS and name in rule_names(new) - rule_names(old)


def changed_settings(old, new):
    dropped = sorted((old - new).elements())
    added = sorted(p for p in (new - old).elements() if not adds_a_rule(p, old, new))
    return [p for p in dropped + added if not p[-1].startswith(COSMETIC_KEYS)]


def relaxations(before, after, old_found, new_found):
    old, new = config_settings(before), config_settings(after)
    kinds = (
        [f"REMOVED {SWIFT_CONFIG} rule: {name}" for name in removed_rules(old, new)],
        [f"LOST {path}:{line}: {rule}" for path, line, rule in lost_findings(old_found, new_found)],
        [f"CHANGED {SWIFT_CONFIG} setting: {' '.join(path)}" for path in changed_settings(old, new)],
    )
    shown = []
    for rows in kinds:
        shown.extend(rows[:SHOWN_PER_KIND])
        if len(rows) > SHOWN_PER_KIND:
            shown.append(f"and {len(rows) - SHOWN_PER_KIND} more like: {rows[0].split(':')[0]}")
    return shown


def by_content(counter):
    total = collections.Counter()
    for (rule, _, line), count in counter.items():
        total[(rule, line)] += count
    return total


def grown(now, before):
    return sorted((by_content(now) - by_content(before)).items())


def check(language):
    found = collect(language)
    current = counts(found)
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
    lint = merge_base_lint() if language == "swift" else None
    hidden = 0
    relaxed = []
    if lint is not None:
        old_config, new_config, old_found = lint
        for (rule, text), extra in grown(counts(old_found), allowed if before is None else before):
            places = ", ".join(
                f"{p}:{n}" for (r, p, t), lines in old_found.items() if (r, t) == (rule, text) for n in lines
            )
            failures.append(f"NEW under the merge-base {SWIFT_CONFIG}: {rule} +{extra}: {text} ({places})")
            hidden += extra
        relaxed = relaxations(old_config, new_config, old_found, found)
    if failures or relaxed:
        for failure in failures + relaxed:
            print(failure)
        if relaxed:
            print(APPROVAL)
        elif stale and not new:
            print(f"Run: python3 -B scripts/qa/ratchet.py update {language}")
        extra = f", {hidden} new under the merge-base config" if hidden else ""
        extra += f", {SWIFT_CONFIG} relaxed: a person must approve" if relaxed else ""
        print(f"ratchet {language}: FAIL, {len(new)} new, {len(stale)} stale{extra}")
        return 1
    totals = collections.Counter()
    also = "" if lint is None else ", also clean under the merge-base config"
    for (rule, _, _), count in current.items():
        totals[rule] += count
    summary = ", ".join(f"{rule}={totals[rule]}" for rule in sorted(totals))
    print(f"ratchet {language}: PASS, baselined {sum(totals.values())} ({summary}){also}")
    return 0


def update(language):
    found = collect(language)
    current = counts(found)
    lint = merge_base_lint() if language == "swift" else None
    relaxed = relaxations(lint[0], lint[1], lint[2], found) if lint else []
    if relaxed:
        for row in relaxed:
            print(row)
        print(APPROVAL)
        print(f"ratchet {language}: refused, {SWIFT_CONFIG} relaxed: a person must approve")
        return 1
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
