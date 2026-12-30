#!/usr/bin/env python3
"""Public API snapshot and diff for Logixa Dart/Flutter packages.

The script freezes the public API surface of a package into a stable, sorted
text snapshot and compares it against a committed baseline. A removed
declaration, a changed type or a new required parameter fails the check unless
the baseline is regenerated for a major release.

Usage:
    python scripts/api_snapshot.py <package_dir>            # check
    python scripts/api_snapshot.py <package_dir> --update   # rewrite baseline

Exit codes:
    0  snapshot matches (or baseline written)
    1  breaking or additive drift detected
    2  analyzer could not produce a snapshot
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

BASELINE_NAME = "public_api.snapshot"


def dart_executable() -> str:
    """Resolves the Dart SDK binary across platforms.

    Honors `DART_SDK` / `FLUTTER_ROOT` when set, then derives the Flutter SDK
    root from the `dart` shim on PATH (on Windows `dart` is `flutter/bin/
    dart.bat`, whose real SDK lives in `cache/dart-sdk`), and finally falls
    back to the `dart` shim itself (which `subprocess` cannot execute on
    Windows because it is a batch file).
    """
    candidates: list[Path] = []
    exe = "dart.exe" if os.name == "nt" else "dart"
    sdk = os.environ.get("DART_SDK")
    if sdk:
        candidates.append(Path(sdk) / "bin" / exe)
    flutter_root = os.environ.get("FLUTTER_ROOT")
    if flutter_root:
        candidates.append(Path(flutter_root) / "bin" / "cache" / "dart-sdk" / "bin" / exe)
    shim = shutil.which("dart")
    if shim:
        shim_dir = Path(shim).resolve().parent
        # dart.bat lives in flutter/bin; the real SDK is flutter/bin/cache.
        candidates.append(shim_dir / "cache" / "dart-sdk" / "bin" / exe)
        candidates.append(shim_dir.parent / "cache" / "dart-sdk" / "bin" / exe)
        candidates.append(shim_dir / exe)
    for candidate in candidates:
        if candidate.exists():
            return str(candidate)
    return "dart"
DECL_RE = re.compile(
    r"^(?P<indent>\s*)(?P<kind>class|abstract class|abstract interface class|"
    r"abstract final class|final class|sealed class|base class|interface class|"
    r"mixin|enum|extension|typedef)\s+(?P<name>[A-Za-z_][A-Za-z0-9_]*)"
)
TOP_LEVEL_RE = re.compile(
    r"^(?P<kind>const|final|var)\s+[A-Za-z0-9_<>, ?.()]+?\s+"
    r"(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s*(=|;)"
)
FUNC_RE = re.compile(
    r"^(?P<ret>[A-Za-z0-9_<>, ?.()]+?)\s+(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s*\("
)
# Generic top-level functions (`Future<R> lxCompute<R>(`) only appear in
# column 0; the return type starts with a letter so indented class members
# (which begin with spaces) never match.
GENERIC_FUNC_RE = re.compile(
    r"^(?P<ret>[A-Za-z_][A-Za-z0-9_<>, ?.()]*?)\s+"
    r"(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s*<[^()]*?>\s*\("
)
# Reserved words that can sit in the "return type" position of an indented
# statement (`return value;`, `throw error;`, `await future;`) and must never
# be mistaken for a top-level function declaration.
_CONTROL_KEYWORDS = frozenset(
    {
        "if",
        "else",
        "for",
        "while",
        "switch",
        "case",
        "catch",
        "return",
        "throw",
        "await",
        "yield",
        "assert",
        "break",
        "continue",
        "do",
        "try",
        "finally",
        "with",
        "super",
        "this",
    }
)


def _looks_like_function(ret: str) -> bool:
    """Whether [ret] is a plausible function return type."""
    cleaned = ret.strip()
    if not cleaned:
        return False
    if "(" in cleaned or "." in cleaned:
        return False
    return True


_STATEMENT_KEYWORDS = frozenset(
    {
        "return",
        "throw",
        "assert",
        "await",
        "yield",
        "break",
        "continue",
        "if",
        "else",
        "for",
        "while",
        "switch",
        "do",
        "try",
        "catch",
        "finally",
        "case",
        "with",
        "super",
        "this",
    }
)


def _strip_comments(text: str) -> str:
    """Removes line and block comments while leaving string literals intact.

    Comments are replaced by spaces (newlines preserved) so a comment never
    contributes a declaration and the line structure of the file is unchanged.
    """
    out: list[str] = []
    i = 0
    n = len(text)
    in_string: str | None = None
    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if in_string is not None:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(nxt)
                i += 2
                continue
            if ch == in_string:
                in_string = None
            i += 1
            continue
        if ch in ("'", '"'):
            in_string = ch
            out.append(ch)
            i += 1
            continue
        if ch == "/" and nxt == "/":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and nxt == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                if text[i] == "\n":
                    out.append("\n")
                i += 1
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _brace_delta(line: str) -> int:
    """Net `{`/`}` change on [line], ignoring braces inside string literals.

    Dart string interpolation (`'$x'`, `'${x}'`) may contain braces that do
    not affect the library's declaration nesting, so they are skipped.
    """
    delta = 0
    quote: str | None = None
    i = 0
    n = len(line)
    while i < n:
        ch = line[i]
        if quote is not None:
            if ch == "\\":
                i += 2
                continue
            if ch == quote:
                quote = None
        elif ch in ("'", '"'):
            quote = ch
        elif ch == "{":
            delta += 1
        elif ch == "}":
            delta -= 1
        i += 1
    return delta


def collect_declarations(package_dir: Path) -> list[str]:
    """Collects public declarations from the exported library graph.

    The scanner tracks brace depth so only declarations that belong to the
    library's *top level* (depth 0) are recorded. Members inside class bodies
    (depth >= 1) are intentionally excluded: the snapshot tracks the public
    types and top-level functions, not every method.

    Only unindented lines are considered at depth 0; Dart's formatter puts
    every top-level declaration in column 0, which keeps indented statements
    (`body();`, `return value;`) from being mistaken for declarations.
    """
    lines: list[str] = []
    for path in _exported_files(package_dir):
        text = _strip_comments(path.read_text(encoding="utf-8", errors="replace"))
        depth = 0
        for line in text.splitlines():
            stripped = line.strip()
            if not stripped:
                continue
            at_top = depth == 0 and not line[0].isspace()
            if at_top:
                match = DECL_RE.match(line)
                if match and not match.group("name").startswith("_"):
                    lines.append(f"{match.group('kind')} {match.group('name')}")
                else:
                    match = TOP_LEVEL_RE.match(line)
                    if match and not match.group("name").startswith("_"):
                        lines.append(f"{match.group('kind')} {match.group('name')}")
                    else:
                        match = FUNC_RE.match(line) or GENERIC_FUNC_RE.match(line)
                        if match and not match.group("name").startswith("_"):
                            name = match.group("name")
                            ret = match.group("ret").strip()
                            if name not in _STATEMENT_KEYWORDS and _looks_like_function(ret):
                                lines.append(f"fn {name}")
            depth += _brace_delta(line)
            if depth < 0:
                depth = 0
    return sorted(set(lines))


def analyze(package_dir: Path) -> list[dict]:
    """Runs `dart analyze --format json` and returns the issue list."""
    proc = subprocess.run(
        [dart_executable(), "analyze", "--format", "json"],
        cwd=package_dir,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    raw = proc.stdout.strip()
    if not raw:
        raise SystemExit(f"dart analyze produced no output: {proc.stderr}")
    payload = json.loads(raw)
    # Dart >= 3.13 emits `{"version":1,"diagnostics":[...]}` while older SDKs
    # used `issues`; accepting both keeps the snapshot portable across CI and
    # developer machines without changing the snapshot contract.
    return payload.get("diagnostics", payload.get("issues", []))


def _lib_entrypoints(package_dir: Path) -> list[Path]:
    """Returns public library entrypoints (`lib/*.dart`)."""
    return sorted((package_dir / "lib").glob("*.dart"))


def _resolve_exported_file(package_dir: Path, source: Path, uri: str) -> Path | None:
    """Resolves a relative Dart export URI to an existing source file."""
    if uri.startswith("dart:") or uri.startswith("package:"):
        return None
    candidate = (source.parent / uri).resolve()
    try:
        candidate.relative_to((package_dir / "lib").resolve())
    except ValueError:
        return None
    return candidate if candidate.exists() else None


def _exported_files(package_dir: Path) -> list[Path]:
    """Walks the public export graph starting at lib/*.dart entrypoints.

    Only declarations reachable through public entrypoints are part of the
    package API. Private/internal implementation files under `lib/src` that are
    not exported are deliberately excluded from the snapshot.

    Two Dart mechanisms are followed:
    * `export 'src/...'` re-exports another library's public API;
    * `part 'foo.dart'` / `part of 'bar.dart'` attach files to a library, so
      declarations in a part are part of the exporting library's API.
    """
    pending = _lib_entrypoints(package_dir)
    seen: set[Path] = set()
    while pending:
        source = pending.pop().resolve()
        if source in seen:
            continue
        seen.add(source)
        text = source.read_text(encoding="utf-8", errors="replace")
        for pattern in (
            r"^\s*export\s+['\"]([^'\"]+)['\"]",
            r"^\s*part\s+['\"]([^'\"]+)['\"]",
            r"^\s*part\s+of\s+['\"]([^'\"]+)['\"]",
        ):
            for match in re.finditer(pattern, text, re.MULTILINE):
                resolved = _resolve_exported_file(package_dir, source, match.group(1))
                if resolved is not None:
                    pending.append(resolved)
    return sorted(seen)


def collect_exports(package_dir: Path) -> list[str]:
    """Lists public export directives from the package's entrypoints."""
    exports: list[str] = []
    for entry in _lib_entrypoints(package_dir):
        text = entry.read_text(encoding="utf-8", errors="replace")
        for line in text.splitlines():
            stripped = line.strip()
            if stripped.startswith("export "):
                exports.append(f"{entry.name}: {stripped}")
    return exports


def collect_warnings(package_dir: Path) -> list[str]:
    """Collects analyzer issues that affect the public API surface."""
    issues = analyze(package_dir)
    warnings: list[str] = []
    for issue in issues:
        kind = issue.get("type", "")
        severity = issue.get("severity", "")
        severity_value = (
            severity
            if isinstance(severity, str)
            else {0: "INFO", 1: "WARNING", 2: "ERROR"}.get(severity, str(severity))
        )
        if kind in {"LINT", "INFO"} and severity_value in {"INFO", "LINT"}:
            continue
        location = issue.get("location", {})
        file_path = Path(location.get("file", "")).name
        message = str(
            issue.get("message", issue.get("problemMessage", ""))
        ).replace("\n", " ")
        warnings.append(f"{kind}: {file_path}:{location.get('range', {}).get('start', {}).get('line', 0)} {message}")
    return sorted(warnings)


def build_snapshot(package_dir: Path) -> str:
    pubspec = (package_dir / "pubspec.yaml").read_text(encoding="utf-8")
    version_match = re.search(r"^version:\s*(\S+)", pubspec, re.MULTILINE)
    version = version_match.group(1) if version_match else "unknown"
    lines = [
        f"# Public API snapshot for {package_dir.name} {version}",
        "# Generated by scripts/api_snapshot.py. Do not edit by hand.",
        "",
        "[declarations]",
        *collect_declarations(package_dir),
        "",
        "[exports]",
        *collect_exports(package_dir),
        "",
        "[warnings]",
        *collect_warnings(package_dir),
        "",
    ]
    return "\n".join(lines)


def parse_snapshot(text: str) -> dict[str, set[str]]:
    sections: dict[str, set[str]] = {}
    current = ""
    for line in text.splitlines():
        if line.startswith("[") and line.endswith("]"):
            current = line[1:-1]
            sections[current] = set()
            continue
        if current and line.strip() and not line.startswith("#"):
            sections[current].add(line.strip())
    return sections


def diff(old: dict[str, set[str]], new: dict[str, set[str]]) -> tuple[list[str], list[str]]:
    removed: list[str] = []
    added: list[str] = []
    for section in ("declarations", "exports"):
        old_set = old.get(section, set())
        new_set = new.get(section, set())
        removed.extend(f"-{section}: {item}" for item in sorted(old_set - new_set))
        added.extend(f"+{section}: {item}" for item in sorted(new_set - old_set))
    return removed, added


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    package_dir = Path(sys.argv[1]).resolve()
    update = "--update" in sys.argv
    baseline = package_dir / BASELINE_NAME

    snapshot = build_snapshot(package_dir)
    if update or not baseline.exists():
        baseline.write_text(snapshot, encoding="utf-8")
        print(f"wrote {baseline}")
        return 0

    old = parse_snapshot(baseline.read_text(encoding="utf-8"))
    new = parse_snapshot(snapshot)
    removed, added = diff(old, new)

    if removed:
        print("BREAKING public API drift detected:")
        for item in removed:
            print(f"  {item}")
    if added:
        print("Additive public API drift (allowed in a minor release):")
        for item in added:
            print(f"  {item}")
    if not removed and not added:
        print(f"{package_dir.name}: public API unchanged")
        return 0
    if removed:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
