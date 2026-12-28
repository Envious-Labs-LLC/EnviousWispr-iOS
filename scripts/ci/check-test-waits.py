#!/usr/bin/env python3
"""Fails when a test can pass or fail by luck. Run by GitHub and by scripts/githooks/pre-push.

  check-test-waits.py [--tree <dir>]   checks every tracked Swift test file
  check-test-waits.py --self-test

Four things are refused in test code:

1. A wait on the clock (Task.sleep, asyncAfter, a run loop run until a time, ...) that does not say
   why. Wait for a signal instead: `await eventually { ... }`, an expectation, a callback. A wait
   that no signal can replace says so on its line or the line above:
       // settle: <why>               lets work that has no signal finish
       // deadline-fallback: <why>    bounds the wait for a real signal
       // test-fixture-timer: <why>   the test is about time itself
2. A blocking wait() without a timeout. If its signal never comes, the run hangs without naming a test.
3. A `while` loop that only yields. It starves what it waits for on a busy Mac.
4. In an async function, a lookup that crashes when the item is not there yet: `list[0]`,
   `list.first!`, `list.last!`. A crash ends the whole run without naming the test. Write
   `try #require(list.first)`, and wait for the item itself, not for something that happens before it.
   A list whose length cannot depend on timing says so: `// counted: <why>`.

Pictures/ takes the App Store pictures. Nothing passes or fails by its pauses, so it is not checked.
"""

import pathlib
import re
import subprocess
import sys
import tempfile

TEST_FILE = re.compile(r"^(?:(?:.*/)?Tests/|UITests/).*\.swift$")

CLOCK = [
    r"\bTask\s*(?:<[^>]*>)?\s*\.sleep\b",
    r"\bThread\.sleep\b",
    r"\b[un]?sleep\s*\(",
    r"\.sleep\s*\(\s*(?:for|until|nanoseconds)\s*:",
    r"\basyncAfter\b",
    r"\.wait\s*\(\s*(?:timeout|wallTimeout)\s*:",
    r"\.run\s*\(\s*(?:mode\s*:[^()]*,\s*before|until)\s*:",
]
CLOCK_RE = re.compile("|".join(CLOCK))
ENDLESS_RE = re.compile(r"\.wait\s*\(\s*\)")
YIELD_LOOP_RE = re.compile(r"\bwhile\b[^{}]*\{\s*await\s+Task\.yield\s*\(\s*\)\s*\}")
LOOKUP_RE = re.compile(r"(?<=[\w)\]])\[\s*\d[\d_]*\s*\](?!\?)|\.(?:first|last)!")
TIME_MARK = re.compile(r"\b(?:settle|deadline-fallback|test-fixture-timer)\s*:\s*\S+")
COUNT_MARK = re.compile(r"\bcounted\s*:\s*\S+")


def end_of_string(text, start):
    """The index after the string literal that begins at start (at its quote or its first #)."""
    i = start
    while text[i] == "#":
        i += 1
    hashes = "#" * (i - start)
    quote = '"""' if text.startswith('"""', i) else '"'
    i += len(quote)
    close, escape = quote + hashes, "\\" + hashes
    while i < len(text):
        if text.startswith(escape + "(", i):
            i += len(escape) + 1
            depth = 1
            while i < len(text) and depth:
                if text[i] == '"':
                    i = end_of_string(text, i)
                    continue
                depth += {"(": 1, ")": -1}.get(text[i], 0)
                i += 1
        elif text.startswith(escape, i):
            i += len(escape) + 1
        elif text.startswith(close, i):
            return i + len(close)
        elif quote == '"' and text[i] == "\n":
            return i
        else:
            i += 1
    return len(text)


def split(text):
    """The code with strings and comments blanked, and the comments with all else blanked."""
    code, notes = list(text), [c if c == "\n" else " " for c in text]
    i = 0
    while i < len(text):
        if text.startswith("//", i):
            end = text.find("\n", i)
            end = len(text) if end < 0 else end
            note = True
        elif text.startswith("/*", i):
            end, depth = i + 2, 1
            while end < len(text) and depth:
                if text.startswith("/*", end):
                    depth, end = depth + 1, end + 2
                elif text.startswith("*/", end):
                    depth, end = depth - 1, end + 2
                else:
                    end += 1
            note = True
        elif text[i] == '"' or re.match(r'#+"', text[i : i + 8]):
            end, note = end_of_string(text, i), False
        else:
            i += 1
            continue
        for j in range(i, end):
            if text[j] != "\n":
                code[j] = " "
                if note:
                    notes[j] = text[j]
        i = end
    return "".join(code), "".join(notes)


def matching(code, start):
    """The index of the bracket that closes the one at start."""
    pairs = {"(": ")", "{": "}"}
    opening, closing, depth = code[start], pairs[code[start]], 0
    for i in range(start, len(code)):
        depth += (code[i] == opening) - (code[i] == closing)
        if depth == 0:
            return i
    return len(code)


def async_bodies(code):
    for found in re.finditer(r"\bfunc\b", code):
        parameters = code.find("(", found.end())
        if parameters < 0:
            continue
        signature = matching(code, parameters) + 1
        body = code.find("{", signature)
        if body < 0:
            continue
        rest = code[signature:body]
        # A requirement of a protocol has no body: the brace belongs to something later.
        if re.search(r"\b(?:func|var|let|init|class|struct|enum|extension|protocol)\b|\}", rest):
            continue
        if re.search(r"\basync\b", rest):
            yield body, matching(code, body)


def problems(text):
    code, notes = split(text)
    remarks = notes.split("\n")

    def line_of(index):
        return code.count("\n", 0, index)

    def says(mark, line):
        return bool(mark.search(remarks[line]) or (line and mark.search(remarks[line - 1])))

    found = set()
    for hit in CLOCK_RE.finditer(code):
        line = line_of(hit.start())
        if not says(TIME_MARK, line):
            found.add((line + 1, "waits on the clock and does not say why"))
    for hit in ENDLESS_RE.finditer(code):
        found.add((line_of(hit.start()) + 1, "blocks without a timeout"))
    for hit in YIELD_LOOP_RE.finditer(code):
        found.add((line_of(hit.start()) + 1, "polls by yielding"))
    for start, end in async_bodies(code):
        for hit in LOOKUP_RE.finditer(code, start, end):
            line = line_of(hit.start())
            if not says(COUNT_MARK, line):
                found.add((line + 1, "crashes the whole run if the item is not there yet"))
    return sorted(found)


def check(tree, expects_tests=False):
    listed = subprocess.run(
        ["git", "-C", str(tree), "ls-files", "-z", "*.swift"], capture_output=True, check=True)
    files = [f for f in listed.stdout.decode().split("\0") if TEST_FILE.match(f)]
    if expects_tests and not files:
        print("check-test-waits: found no tests, so TEST_FILE is out of date", file=sys.stderr)
        return 1
    count = 0
    for name in files:
        path = tree / name
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        for line, why in problems(text):
            count += 1
            print(f"{name}:{line}: {why}: {text.splitlines()[line - 1].strip()}", file=sys.stderr)
    if count:
        print(f"check-test-waits: FAIL ({count}). What to write instead: scripts/ci/check-test-waits.py",
              file=sys.stderr)
        return 1
    print(f"check-test-waits: PASS ({len(files)} test files)")
    return 0


def self_test():
    cases = [
        # The crash of 2026-12-28: the phase is set before the polisher has been asked.
        ("the crash", "@Test func a() async throws {\n  #expect(await eventually { s.phase == .polishing })\n"
         "  p.fail(.timedOut, keeping: p.texts[0])\n}", [3]),
        ("first! in async", "func a() async {\n  use(list.first!)\n}", [2]),
        ("last! in async", "func a() async {\n  use(list.last!)\n}", [2]),
        ("lookup in a closure of an async test", "func a() async {\n  run { x in x[1] }\n}", [2]),
        ("lookup after a default closure", "func a(b: C = { d }) async {\n  e[0]\n}", [2]),
        ("counted", "func a() async {\n  // counted: made above\n  list[0]\n}", []),
        ("counted without a reason", "func a() async {\n  list[0]  // counted:\n}", [2]),
        ("a time mark does not excuse a lookup", "func a() async {\n  list[0]  // settle: x\n}", [2]),
        ("lookup in a synchronous test", "func a() throws {\n  list[0]\n}", []),
        ("synchronous after async", "func a() async {\n}\nfunc b() {\n  list[0]\n}", []),
        ("requirement without a body", "func a() async\nvar b: Int { list[0] }", []),
        ("dictionary", "func a() async {\n  touches[2]?.key\n}", []),
        ("array literal", "func a() async {\n  use([0])\n}", []),
        ("lookup in a string", 'func a() async {\n  js("tracks[0].stop()")\n}', []),
        ("require", "func a() async throws {\n  let b = try #require(list.first)\n}", []),
        ("sleep", "func a() async {\n  try await Task.sleep(for: .seconds(1))\n}", [2]),
        ("sleep of a clock", "func a() async {\n  try await clock.sleep(for: .seconds(1))\n}", [2]),
        ("sleep in a synchronous test", "func a() {\n  Thread.sleep(forTimeInterval: 1)\n}", [2]),
        ("usleep", "func a() {\n  usleep(5)\n}", [2]),
        ("asyncAfter", "func a() {\n  q.asyncAfter(deadline: x) {}\n}", [2]),
        ("run loop", "func a() {\n  RunLoop.main.run(until: x)\n}", [2]),
        ("says why on its line", "func a() async {\n  await Task.sleep(for: x)  // settle: no signal\n}", []),
        ("says why above", "func a() {\n  // deadline-fallback: bounds it\n  g.wait(timeout: x)\n}", []),
        ("says why too far above", "func a() {\n  // settle: x\n\n  usleep(5)\n}", [4]),
        ("mark without a reason", "func a() {\n  usleep(5)  // settle:\n}", [2]),
        ("mark in a string", 'func a() {\n  usleep(5); print("// settle: x")\n}', [2]),
        ("sleep in a comment", "// Task.sleep is not used\n/* usleep(5) /* nested */ usleep(6) */", []),
        ("sleep in a string", 'let a = "usleep(5)"\nlet b = #"x " usleep(5)"#\nlet c = """\n usleep(5)\n """', []),
        ("after a string with a string in it", 'let a = "\\(b["c"])"; usleep(5)', [1]),
        ("endless wait", "func a() {\n  gate.wait()  // settle: x\n}", [2]),
        ("signal wait with a deadline", "func a() async {\n  await signal.wait(timeoutSeconds: 30)\n}", []),
        ("XCTest wait", "func a() {\n  wait(for: [x], timeout: 5)\n}", []),
        ("yield loop", "func a() async {\n  while !b {\n    await Task.yield()\n  }\n}", [2]),
        ("yields", "func a() async {\n  for _ in 0..<20 { await Task.yield() }\n}", []),
    ]
    fails = 0
    folders = [
        ("a package's test fails", "Packages/P/Tests/PTests/A.swift", 1),
        ("a test of a package elsewhere fails", "Tester/P/Tests/PTests/A.swift", 1),
        ("a UI test fails", "UITests/A.swift", 1),
        ("the app's code is not checked", "App/Sources/A.swift", 0),
        ("the store pictures are not checked", "Pictures/UITests/A.swift", 0),
    ]
    for name, text, want in cases:
        got = [line for line, _ in problems(text)]
        if got != want:
            fails += 1
        print(f"{'ok  ' if got == want else 'FAIL'}  {name}" + ("" if got == want else f": {got}, not {want}"))
    bad = "func a() async {\n  list[0]\n}\n"
    for name, path, want in folders:
        with tempfile.TemporaryDirectory() as folder:
            tree = pathlib.Path(folder)
            (tree / path).parent.mkdir(parents=True)
            (tree / path).write_text(bad)
            subprocess.run(["git", "init", "-q", folder], check=True)
            subprocess.run(["git", "-C", folder, "add", "-A"], check=True)
            got = check(tree)
        fails += got != want
        print(f"{'ok  ' if got == want else 'FAIL'}  {name}")
    print(f"self-test: {len(cases) + len(folders)} cases, {fails} failure(s)")
    return 1 if fails else 0


def main(arguments):
    if arguments == ["--self-test"]:
        return self_test()
    if not arguments:
        return check(pathlib.Path(__file__).resolve().parents[2], expects_tests=True)
    if len(arguments) == 2 and arguments[0] == "--tree" and pathlib.Path(arguments[1]).is_dir():
        return check(pathlib.Path(arguments[1]))
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
