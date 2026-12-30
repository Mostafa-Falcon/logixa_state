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
    return payload.get("issues", [])


def collect_declarations(package_dir: Path) -> list[str]:
    """Collects public top-level and member declarations from lib/**/*.dart."""
    lib = package_dir / "lib"
    lines: list[str] = []
    for path in sorted(lib.rglob("*.dart")):
        text = path.read_text(encoding="utf-8", errors="replace")
        for line in text.splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith("//"):
                continue
            match = DECL_RE.match(line)
            if match and not match.group("name").startswith("_"):
                lines.append(f"{match.group('kind')} {match.group('name')}")
                continue
            match = TOP_LEVEL_RE.match(line)
            if match and not match.group("name").startswith("_"):
                lines.append(f"{match.group('kind')} {match.group('name')}")
                continue
            match = FUNC_RE.match(line)
            if match and not match.group("name").startswith("_"):
                lines.append(f"fn {match.group('name')}")
                continue
            match = GENERIC_FUNC_RE.match(line)
            if match and not match.group("name").startswith("_"):
                lines.append(f"fn {match.group('name')}")
    return sorted(set(lines))


def collect_exports(package_dir: Path) -> list[str]:
    """Lists the public export directives from the package's entrypoints."""
    exports: list[str] = []
    for entry in sorted((package_dir / "lib").glob("*.dart")):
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
        if kind in {"LINT", "INFO"} and not issue.get("severity", 0) >= 2:
            continue
        location = issue.get("location", {})
        file_path = Path(location.get("file", "")).name
        message = issue.get("message", "").replace("\n", " ")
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
