#!/usr/bin/env bash
# scripts/ci/check-hygiene.sh: single owner for repository hygiene checks shared by
# scripts/githooks/pre-push and .github/workflows/ci.yml.
#
# Checks:
#   1. Zero tracked private paths (.claude/, CLAUDE.md, AGENTS.md, docs/internal/,
#      .mcp.json, .codex/, .codex-out/).
#   2. Zero AI attribution trailers (Co-Authored-By: AI or Generated with Claude Code)
#      across the full resolved commit range.
#   3. Zero literal U+2014 (em dash) or U+2013 (en dash) in README.md, SECURITY.md,
#      THIRD_PARTY_NOTICES.md, docs/**, and .github/**.
#
# Usage:
#   check-hygiene.sh --base <sha> --head <sha> [--tree <dir>]
#   check-hygiene.sh --range <spec> [--tree <dir>]
#   check-hygiene.sh --files <path>... [--tree <dir>]
#   check-hygiene.sh --self-test
set -euo pipefail

for tool in git python3; do
  command -v "$tool" > /dev/null 2>&1 || {
    echo "check-hygiene: missing required tool: $tool" >&2
    exit 2
  }
done

if [ "${1:-}" = "--self-test" ]; then
  if [ "$#" -ne 1 ]; then
    echo "check-hygiene: --self-test takes no extra arguments" >&2
    exit 2
  fi
  SELF_SCRIPT="$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")"
  raw_tmp="$(mktemp -d)" || { echo "self-test: cannot create temporary directory" >&2; exit 2; }
  tmp="$(cd -- "$raw_tmp" && pwd -P)" || { rm -rf "$raw_tmp" 2>/dev/null || true; echo "self-test: cannot resolve temporary directory" >&2; exit 2; }
  trap 'rm -rf "$tmp"' EXIT
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

  fails=0
  cases=0
  ok() {
    cases=$((cases + 1))
    if [ "$2" = "$3" ]; then
      echo "ok    $1"
    else
      echo "FAIL  $1: got [$2] want [$3]"
      fails=$((fails + 1))
    fi
  }

  init_repo() {
    local dir="$1"
    rm -rf "$dir"
    mkdir -p "$dir/.github/workflows" "$dir/docs" "$dir/App/Sources"
    git init --quiet -b main "$dir"
    git -C "$dir" config user.email "self-test@example.invalid"
    git -C "$dir" config user.name "self-test"
    printf '# Clean README\n' > "$dir/README.md"
    printf '# Security\n' > "$dir/SECURITY.md"
    printf 'Notices\n' > "$dir/THIRD_PARTY_NOTICES.md"
    printf '# Docs\n' > "$dir/docs/guide.md"
    printf 'name: CI\n' > "$dir/.github/workflows/ci.yml"
    printf 'let ok = 1\n' > "$dir/App/Sources/Ok.swift"
    git -C "$dir" add -A
    git -C "$dir" commit --quiet -m "Initial clean commit"
  }

  set +e
  repo="$tmp/repo"

  # 1. Clean --base/--head passes
  init_repo "$repo"
  base="$(git -C "$repo" rev-parse HEAD)"
  printf 'More docs\n' >> "$repo/README.md"
  git -C "$repo" commit --quiet -am "Update README cleanly"
  head="$(git -C "$repo" rev-parse HEAD)"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$head" > "$tmp/out" 2>&1
  ok "clean base..head passes" "$?" "0"

  # 2. Attribution violation in FIRST commit of a two-commit range fails
  git -C "$repo" checkout --quiet -b two-commit "$base"
  printf 'first\n' > "$repo/docs/first.md"
  git -C "$repo" add docs/first.md
  git -C "$repo" commit --quiet -m "First commit" -m "Co-Authored-By: Claude Sonnet 4 <noreply@anthropic.com>"
  printf 'second\n' > "$repo/docs/second.md"
  git -C "$repo" add docs/second.md
  git -C "$repo" commit --quiet -m "Second clean commit"
  head2="$(git -C "$repo" rev-parse HEAD)"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$head2" > "$tmp/out" 2>&1
  ok "first commit AI trailer in 2-commit range fails" "$?|$(grep -c 'Co-Authored-By: Claude' "$tmp/out")" "1|1"

  # 3. Generated with Claude Code and other AI trailers fail; human Co-Authored-By passes
  git -C "$repo" checkout --quiet -b gen-with "$base"
  printf 'gen\n' > "$repo/docs/gen.md"
  git -C "$repo" add docs/gen.md
  git -C "$repo" commit --quiet -m "Feature" -m "Generated with Claude Code"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
  ok "Generated with Claude Code fails" "$?" "1"

  git -C "$repo" checkout --quiet -b codex-trailer "$base"
  printf 'codex\n' > "$repo/docs/codex.md"
  git -C "$repo" add docs/codex.md
  git -C "$repo" commit --quiet -m "Feature" -m "Co-authored-by: Codex <noreply@openai.com>"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
  ok "Codex Co-authored-by trailer fails" "$?" "1"

  git -C "$repo" checkout --quiet -b human-coauthor "$base"
  printf 'human\n' > "$repo/docs/human.md"
  git -C "$repo" add docs/human.md
  git -C "$repo" commit --quiet -m "Feature" -m "Co-Authored-By: Jane Doe <jane@example.com>"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
  ok "human Co-Authored-By passes" "$?" "0"

  git -C "$repo" checkout --quiet -b claude-human "$base"
  printf 'claude-martin\n' > "$repo/docs/claude-martin.md"
  git -C "$repo" add docs/claude-martin.md
  git -C "$repo" commit --quiet -m "Feature" -m "Co-Authored-By: Claude Martin <claude.martin@example.com>"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
  ok "human co-author named Claude Martin passes" "$?" "0"

  # 4. Tracked private paths fail (including private path added then removed in 2-commit range)
  git -C "$repo" checkout --quiet -B "priv-history" "$base"
  mkdir -p "$repo/docs/internal"
  printf 'secret\n' > "$repo/docs/internal/notes.md"
  git -C "$repo" add -f docs/internal/notes.md
  git -C "$repo" commit --quiet -m "Accidentally add private doc"
  git -C "$repo" rm --quiet docs/internal/notes.md
  git -C "$repo" commit --quiet -m "Remove private doc in follow-up"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
  ok "private path committed then deleted in 2-commit range fails" "$?|$(grep -c 'tracked private path: docs/internal/notes.md' "$tmp/out")" "1|1"

  for ppath in .claude/settings.json CLAUDE.md AGENTS.md docs/internal/secret.md .mcp.json .codex/config.toml .codex-out/log.txt; do
    git -C "$repo" checkout --quiet -B "priv" "$base"
    mkdir -p "$repo/$(dirname "$ppath")"
    printf 'private\n' > "$repo/$ppath"
    git -C "$repo" add -f "$ppath"
    git -C "$repo" commit --quiet -m "Add private path"
    "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
    ok "tracked private path fails: $ppath" "$?" "1"
  done

  # 5. Literal U+2014 and U+2013 in public/GitHub surfaces fail; working-tree dirty dash does not skew
  for dpath in README.md SECURITY.md THIRD_PARTY_NOTICES.md docs/nested/note.md .github/pull_request_template.md .github/workflows/ci.yml; do
    git -C "$repo" checkout --quiet -B "dash" "$base"
    mkdir -p "$repo/$(dirname "$dpath")"
    python3 -c "import pathlib; pathlib.Path(r'$repo/$dpath').write_text('bad \u2014 dash\n', encoding='utf-8')"
    git -C "$repo" add "$dpath"
    git -C "$repo" commit --quiet -m "Add em dash"
    "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
    ok "em dash fails in $dpath" "$?" "1"
  done

  git -C "$repo" checkout --quiet -B "endash" "$base"
  python3 -c "import pathlib; pathlib.Path(r'$repo/docs/guide.md').write_text('range 1\u20132\n', encoding='utf-8')"
  git -C "$repo" add docs/guide.md
  git -C "$repo" commit --quiet -m "Add en dash"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
  ok "en dash fails in docs/guide.md" "$?" "1"

  # Dirty uncommitted em-dash must not skew clean committed HEAD
  git -C "$repo" checkout --quiet -B "clean-head" "$head"
  python3 -c "import pathlib; pathlib.Path(r'$repo/README.md').write_text('dirty \u2014 dash\n', encoding='utf-8')"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$head" > "$tmp/out" 2>&1
  ok "dirty uncommitted dash does not skew committed base..head" "$?" "0"
  git -C "$repo" checkout --quiet -- README.md

  # 6. Initial all-zero base handled cleanly; fails if any reachable commit has AI trailer
  zero="0000000000000000000000000000000000000000"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$zero" --head "$head" > "$tmp/out" 2>&1
  ok "all-zero base with clean history passes" "$?" "0"
  git -C "$repo" checkout --quiet -B "zero-bad" "$base"
  printf 'x\n' > "$repo/docs/x.md"
  git -C "$repo" add docs/x.md
  git -C "$repo" commit --quiet -m "First bad" -m "Co-Authored-By: Claude <noreply@anthropic.com>"
  printf 'y\n' > "$repo/docs/y.md"
  git -C "$repo" add docs/y.md
  git -C "$repo" commit --quiet -m "Second clean"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$zero" --head "$(git -C "$repo" rev-parse HEAD)" > "$tmp/out" 2>&1
  ok "all-zero base catches AI trailer in ancestor" "$?" "1"

  # 7. Fail-closed on unresolved/missing/zero head endpoints
  check_nonzero() {
    local label="$1"
    shift
    "$@" > "$tmp/out" 2>&1
    local rc=$?
    ok "$label" "$([ "$rc" -ne 0 ] && echo nonzero || echo zero)" "nonzero"
  }
  check_nonzero "unresolved head fails closed" "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
  check_nonzero "unresolved base fails closed" "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef" --head "$head"
  check_nonzero "all-zero head fails closed" "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base" --head "$zero"
  check_nonzero "empty base fails closed" "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "" --head "$head"
  check_nonzero "base without head fails closed" "$BASH" "$SELF_SCRIPT" --tree "$repo" --base "$base"
  check_nonzero "no mode fails closed" "$BASH" "$SELF_SCRIPT" --tree "$repo"

  # 8. --range mode
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --range "$base..$head" > "$tmp/out" 2>&1
  ok "--range two-dot clean passes" "$?" "0"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --range "$base...$head2" > "$tmp/out" 2>&1
  ok "--range three-dot catches bad commit" "$?" "1"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --range "$head" > "$tmp/out" 2>&1
  ok "--range single commit clean passes" "$?" "0"
  check_nonzero "--range unresolved fails closed" "$BASH" "$SELF_SCRIPT" --tree "$repo" --range "missing..$head"

  # 9. --files mode
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --files README.md docs/guide.md > "$tmp/out" 2>&1
  ok "--files clean passes" "$?" "0"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --files .claude/settings.json > "$tmp/out" 2>&1
  ok "--files private path fails" "$?" "1"
  python3 -c "import pathlib; pathlib.Path(r'$repo/README.md').write_text('file \u2014 dash\n', encoding='utf-8')"
  "$BASH" "$SELF_SCRIPT" --tree "$repo" --files README.md > "$tmp/out" 2>&1
  ok "--files dash fails" "$?" "1"
  check_nonzero "--files without paths fails closed" "$BASH" "$SELF_SCRIPT" --tree "$repo" --files

  echo "self-test: $cases cases, $fails failure(s)"
  [ "$fails" -eq 0 ]
  exit $?
fi

exec python3 - "$@" << 'PY'
import pathlib
import re
import subprocess
import sys

ZERO_SHA = "0" * 40

PRIVATE_PATH_RE = re.compile(
    r"(^|/)(?:\.claude|\.codex|\.codex-out)(?:/|$)"
    r"|(^|/)(?:CLAUDE\.md|AGENTS\.md|\.mcp\.json)$"
    r"|^(?:CLAUDE|AGENTS|\.mcp)(?:/|$)"
    r"|^docs/internal(?:/|$)"
)

DASH_TARGET_RE = re.compile(
    r"^(?:README\.md|SECURITY\.md|THIRD_PARTY_NOTICES\.md|docs/.*|\.github/.*)$"
)

AI_TRAILER_RES = [
    re.compile(
        r"^\s*Co-Authored-By:\s*(?:(?:Claude(?:\s+(?:Code|(?:Opus|Sonnet|Haiku)(?:\s+[0-9.]+)?))?|"
        r"Anthropic|Codex|OpenAI|ChatGPT|Gemini|Antigravity|(?:GitHub\s+)?Copilot|Cursor|"
        r"Windsurf|Devin|Cline|Aider|DeepMind|Google\s+AI)(?:\s*<[^<>]+>)?|"
        r"[^<>]*<(?:noreply@anthropic\.com|noreply@openai\.com)>)\s*$",
        re.IGNORECASE,
    ),
    re.compile(
        r"^\s*(?:\U0001F916\s*)?Generated\s+(?:with|by)\s+(?:\[?\s*)?"
        r"(?:Claude(?:\s+Code)?|Codex|Gemini|Antigravity|Copilot|Cursor|Windsurf|Devin|AI)\b",
        re.IGNORECASE,
    ),
]


def usage_error(msg: str) -> int:
    print(f"check-hygiene: {msg}", file=sys.stderr)
    return 2


def parse_args(argv):
    base = None
    head = None
    commit_range = None
    tree = None
    files_mode = False
    files = []
    i = 0
    while i < len(argv):
        arg = argv[i]
        if files_mode:
            if arg in ("--tree", "--repo"):
                if i + 1 >= len(argv) or not argv[i + 1]:
                    raise ValueError(f"missing value for {arg}")
                tree = argv[i + 1]
                i += 2
                continue
            files.append(arg)
            i += 1
            continue
        if arg in ("--base", "--head", "--range", "--tree", "--repo"):
            if i + 1 >= len(argv):
                raise ValueError(f"missing value for {arg}")
            val = argv[i + 1]
            if arg == "--base":
                base = val
            elif arg == "--head":
                head = val
            elif arg == "--range":
                commit_range = val
            else:
                tree = val
            i += 2
        elif arg == "--files":
            files_mode = True
            i += 1
        elif arg in ("-h", "--help"):
            print(
                "usage: check-hygiene.sh (--base <sha> --head <sha> | --range <spec> | --files <path>... | --self-test) [--tree <dir>]"
            )
            sys.exit(0)
        else:
            raise ValueError(f"unknown argument: {arg}")
    return base, head, commit_range, tree, files_mode, files


def run_git(repo: pathlib.Path, args: list[str], *, input_bytes: bytes | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["git", "-C", str(repo), *args],
        input=input_bytes,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )


def resolve_commit(repo: pathlib.Path, ref: str, label: str) -> str:
    if not ref:
        raise RuntimeError(f"cannot resolve empty {label} commit")
    if ref == ZERO_SHA:
        raise RuntimeError(f"{label} cannot be all-zero SHA")
    proc = run_git(repo, ["rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}"])
    sha = proc.stdout.decode("utf-8", errors="replace").strip()
    if proc.returncode != 0 or len(sha) != 40:
        raise RuntimeError(f"cannot resolve {label} commit '{ref}'")
    return sha


def resolve_repo_dir(tree_arg: str | None) -> pathlib.Path:
    if tree_arg is not None:
        p = pathlib.Path(tree_arg)
        if not p.is_dir():
            raise RuntimeError(f"--tree directory does not exist: {tree_arg}")
        return p.resolve()
    proc = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if proc.returncode == 0:
        top = proc.stdout.decode("utf-8", errors="replace").strip()
        if top:
            return pathlib.Path(top).resolve()
    return pathlib.Path(__file__).resolve().parents[2]


def normalize_relpath(raw: str, repo: pathlib.Path) -> str:
    s = raw.replace("\\", "/")
    p = pathlib.Path(raw)
    if p.is_absolute():
        try:
            s = p.resolve().relative_to(repo.resolve()).as_posix()
        except ValueError:
            s = p.as_posix()
    while s.startswith("./"):
        s = s[2:]
    return s


def is_private_path(relpath: str) -> bool:
    return bool(PRIVATE_PATH_RE.search(relpath))


def is_dash_target(relpath: str) -> bool:
    return bool(DASH_TARGET_RE.match(relpath))


def scan_dashes(relpath: str, raw: bytes) -> list[str]:
    if b"\x00" in raw:
        return []
    text = raw.decode("utf-8", errors="replace")
    errors = []
    for idx, line in enumerate(text.splitlines(), start=1):
        found = []
        if "\u2014" in line:
            found.append("U+2014")
        if "\u2013" in line:
            found.append("U+2013")
        if found:
            errors.append(f"{relpath}:{idx}: contains literal {'/'.join(found)}")
    return errors


def check_private_history(repo: pathlib.Path, rev_args: list[str], head_sha: str) -> list[str]:
    commits = run_git(repo, ["rev-list", *rev_args])
    if commits.returncode != 0:
        err = commits.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"git rev-list failed while checking private paths: {err}")
    errors = []
    for sha in commits.stdout.decode("ascii", errors="replace").splitlines():
        if not sha or sha == head_sha:
            continue
        tree = run_git(repo, ["ls-tree", "-r", "--name-only", "-z", sha])
        if tree.returncode != 0:
            err = tree.stderr.decode("utf-8", errors="replace").strip()
            raise RuntimeError(f"git ls-tree failed for {sha}: {err}")
        for path in tree.stdout.decode("utf-8", errors="replace").split("\x00"):
            if path and is_private_path(path):
                errors.append(f"{sha[:12]}: tracked private path: {path}")
    return errors


def check_commit_messages(repo: pathlib.Path, rev_args: list[str]) -> list[str]:
    proc = run_git(repo, ["log", "-z", "--format=%H%x1f%B", *rev_args])
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"git log failed for {rev_args}: {err}")
    errors = []
    records = proc.stdout.split(b"\x00")
    for rec in records:
        if not rec:
            continue
        if b"\x1f" not in rec:
            continue
        sha_b, msg_b = rec.split(b"\x1f", 1)
        sha = sha_b.decode("utf-8", errors="replace").strip()
        msg = msg_b.decode("utf-8", errors="replace")
        for line in msg.splitlines():
            for pattern in AI_TRAILER_RES:
                if pattern.search(line):
                    errors.append(f"commit {sha[:12]}: disallowed AI trailer line: {line.strip()}")
                    break
    return errors


def check_tree_and_dashes(repo: pathlib.Path, head_sha: str) -> list[str]:
    proc = run_git(repo, ["ls-tree", "-r", "-z", head_sha])
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"git ls-tree failed for {head_sha}: {err}")
    errors = []
    dash_blobs: list[tuple[str, str]] = []
    for entry in proc.stdout.split(b"\x00"):
        if not entry:
            continue
        meta_b, _, path_b = entry.partition(b"\t")
        if not path_b:
            continue
        meta_parts = meta_b.decode("utf-8", errors="replace").split()
        if len(meta_parts) < 3:
            continue
        mode, obj_type, blob_sha = meta_parts[0], meta_parts[1], meta_parts[2]
        relpath = path_b.decode("utf-8", errors="replace")
        if is_private_path(relpath):
            errors.append(f"tracked private path: {relpath}")
        if obj_type == "blob" and mode != "120000" and is_dash_target(relpath):
            dash_blobs.append((blob_sha, relpath))

    if dash_blobs:
        batch_in = "".join(f"{blob_sha}\n" for blob_sha, _ in dash_blobs).encode("utf-8")
        cat = run_git(repo, ["cat-file", "--batch"], input_bytes=batch_in)
        if cat.returncode != 0:
            err = cat.stderr.decode("utf-8", errors="replace").strip()
            raise RuntimeError(f"git cat-file --batch failed: {err}")
        buf = cat.stdout
        pos = 0
        for blob_sha, relpath in dash_blobs:
            nl = buf.find(b"\n", pos)
            if nl == -1:
                raise RuntimeError(f"unexpected EOF reading git cat-file header for {relpath}")
            header = buf[pos:nl].decode("utf-8", errors="replace").split()
            pos = nl + 1
            if len(header) < 3 or header[1] != "blob":
                raise RuntimeError(f"cannot read blob {blob_sha} for {relpath}")
            size = int(header[2])
            data = buf[pos : pos + size]
            pos += size
            if pos < len(buf) and buf[pos : pos + 1] == b"\n":
                pos += 1
            errors.extend(scan_dashes(relpath, data))
    return errors


def check_files_mode(repo: pathlib.Path, files: list[str]) -> list[str]:
    errors = []
    if files == ["-"]:
        raw = sys.stdin.read()
        files = [line for line in raw.splitlines() if line]
    if not files:
        raise ValueError("--files requires at least one path")
    for raw_path in files:
        relpath = normalize_relpath(raw_path, repo)
        if is_private_path(relpath):
            errors.append(f"private path: {relpath}")
        if is_dash_target(relpath):
            p = pathlib.Path(raw_path)
            if not p.is_absolute():
                p = repo / relpath
            if p.is_file() and not p.is_symlink():
                errors.extend(scan_dashes(relpath, p.read_bytes()))
    return errors


def main() -> int:
    try:
        base, head, commit_range, tree_arg, files_mode, files = parse_args(sys.argv[1:])
    except ValueError as exc:
        return usage_error(str(exc))

    mode_count = int(base is not None or head is not None) + int(commit_range is not None) + int(files_mode)
    if mode_count != 1:
        return usage_error("specify exactly one of --base/--head, --range, --files, or --self-test")

    try:
        repo = resolve_repo_dir(tree_arg)
    except RuntimeError as exc:
        print(f"check-hygiene: FAIL ({exc})", file=sys.stderr)
        return 1

    if files_mode:
        try:
            errors = check_files_mode(repo, files)
        except ValueError as exc:
            return usage_error(str(exc))
        if errors:
            for e in errors:
                print(f"check-hygiene: FAIL: {e}", file=sys.stderr)
            return 1
        print(f"check-hygiene: PASS ({len(files)} path(s) checked)")
        return 0

    try:
        if base is not None or head is not None:
            if base is None or head is None:
                return usage_error("both --base and --head are required together")
            head_sha = resolve_commit(repo, head, "--head")
            if base == ZERO_SHA:
                rev_args = [head_sha]
            else:
                base_sha = resolve_commit(repo, base, "--base")
                rev_args = [f"{base_sha}..{head_sha}"]
        else:
            spec = commit_range or ""
            if "..." in spec:
                parts = spec.split("...")
                if len(parts) != 2 or not parts[0] or not parts[1]:
                    return usage_error(f"invalid --range '{spec}'")
                base_sha = resolve_commit(repo, parts[0], "--range base")
                head_sha = resolve_commit(repo, parts[1], "--range head")
                mb = run_git(repo, ["merge-base", base_sha, head_sha])
                if mb.returncode != 0:
                    raise RuntimeError(f"no merge-base between {base_sha[:12]} and {head_sha[:12]}")
                rev_args = [f"{base_sha}..{head_sha}"]
            elif ".." in spec:
                parts = spec.split("..")
                if len(parts) != 2 or not parts[0] or not parts[1]:
                    return usage_error(f"invalid --range '{spec}'")
                head_sha = resolve_commit(repo, parts[1], "--range head")
                if parts[0] == ZERO_SHA:
                    rev_args = [head_sha]
                else:
                    base_sha = resolve_commit(repo, parts[0], "--range base")
                    rev_args = [f"{base_sha}..{head_sha}"]
            else:
                head_sha = resolve_commit(repo, spec, "--range commit")
                rev_args = ["-n", "1", head_sha]

        errors = (
            check_tree_and_dashes(repo, head_sha)
            + check_private_history(repo, rev_args, head_sha)
            + check_commit_messages(repo, rev_args)
        )
    except RuntimeError as exc:
        print(f"check-hygiene: FAIL ({exc})", file=sys.stderr)
        return 1

    if errors:
        for e in errors:
            print(f"check-hygiene: FAIL: {e}", file=sys.stderr)
        return 1

    print(f"check-hygiene: PASS ({head_sha[:12]})")
    return 0


sys.exit(main())
PY
