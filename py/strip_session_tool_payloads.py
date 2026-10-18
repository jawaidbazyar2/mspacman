#!/usr/bin/env python3
"""Clean exported Cursor session Markdown for readability.

1. Keeps each ``*Tool: `name`*`` line; strips adjacent argument/result fences
   from ``export_cursor_chats.py`` tool blocks.
2. Removes leftover `` ```json `` / plain-JSON fences, one-line MCP JSON blobs,
   orphan ``Result:`` headers, and background-task ``<system_notification>``
   wrappers (keeps ``<user_query>`` text when present).

Usage:
    py/strip_session_tool_payloads.py sessions/*.md
    py/strip_session_tool_payloads.py --dry-run sessions/
"""
from __future__ import annotations

import argparse
import os
import re
import sys
from pathlib import Path

# *Tool: `read_file_v2`* or *Tool: `edit_file_v2`* (error)
TOOL_LINE = re.compile(r"^\*Tool: `[^`]+`(?: \([^)]+\))?\*\s*$", re.MULTILINE)

# Opening fence through matching closing fence (3+ backticks, same length).
FENCED_BLOCK = re.compile(
    r"^(`{3,})\w*\n.*?\n\1\s*\n",
    re.MULTILINE | re.DOTALL,
)


def strip_tool_payloads(text: str) -> tuple[str, int]:
    """Return (new_text, number_of_tool_blocks_stripped)."""
    out: list[str] = []
    i = 0
    stripped = 0
    n = len(text)

    while i < n:
        m = TOOL_LINE.search(text, i)
        if not m:
            out.append(text[i:])
            break

        out.append(text[i : m.start()])
        tool_end = m.end()
        j = tool_end
        while j < n and text[j] in "\n\r":
            j += 1

        # Argument fence (json/bash/plain).
        fm = FENCED_BLOCK.match(text, j)
        if fm:
            j = fm.end()

        # Optional Result: + fence.
        rest = text[j:]
        if rest.startswith("Result:"):
            j += len("Result:")
            while j < n and text[j] in "\n\r \t":
                j += 1
            rm = FENCED_BLOCK.match(text, j)
            if rm:
                j = rm.end()

        out.append(text[m.start() : tool_end])
        out.append("\n")
        stripped += 1
        i = j

    result = "".join(out)
    result = re.sub(r"\n{4,}", "\n\n\n", result)
    return result, stripped


# `` ```json `` or four-backtick variants from export_cursor_chats fence().
FENCE_JSON = re.compile(
    r"^(`{3,})json\n.*?\n\1\s*\n",
    re.MULTILINE | re.DOTALL,
)

# Fenced block whose body starts with ``{`` (MCP / tool metadata), not code cites.
FENCE_PLAIN_OBJECT = re.compile(
    r"^(`{3,})\n\s*\{.*?\n\1\s*\n",
    re.MULTILINE | re.DOTALL,
)

# Fenced bash blocks (terminal command args missed by the tool-line pass).
FENCE_BASH = re.compile(
    r"^(`{3,})bash\n.*?\n\1\s*\n",
    re.MULTILINE | re.DOTALL,
)

# Single-line JSON from MCP / edit_file / terminal tool metadata.
JSON_LINE = re.compile(
    r"^\{"
    r'"(?:content|error|relativeWorkspacePath|command|socket|'
    r"structuredContent|requestedSandboxPolicy|parsingResult|"
    r'executableCommands|options|cwd|params|result|toolCallId|status)"'
    r".*\}\s*$",
    re.MULTILINE,
)

ORPHAN_RESULT = re.compile(r"^Result:\s*\n+", re.MULTILINE)

SYSNOTIF = re.compile(
    r"<timestamp>[^<]*</timestamp>\s*"
    r"<system_notification>.*?</system_notification>\s*",
    re.DOTALL,
)

USER_QUERY = re.compile(r"<user_query>\s*(.*?)\s*</user_query>", re.DOTALL)


def strip_loose_artifacts(text: str) -> tuple[str, dict[str, int]]:
    counts: dict[str, int] = {}

    def subn(pattern: re.Pattern[str], key: str, s: str) -> str:
        s, n = pattern.subn("", s)
        if n:
            counts[key] = counts.get(key, 0) + n
        return s

    text = subn(FENCE_JSON, "json_fence", text)
    text = subn(FENCE_BASH, "bash_fence", text)
    text = subn(FENCE_PLAIN_OBJECT, "object_fence", text)
    text = subn(JSON_LINE, "json_line", text)
    text = subn(ORPHAN_RESULT, "orphan_result", text)

    def unwrap_user_query(m: re.Match[str]) -> str:
        body = m.group(1).strip()
        return body + "\n\n" if body else ""

    n = 0
    text, n1 = SYSNOTIF.subn("", text)
    counts["sys_notification"] = n1
    text, n2 = USER_QUERY.subn(unwrap_user_query, text)
    counts["user_query_unwrap"] = n2

    text = re.sub(r"\n{4,}", "\n\n\n", text)
    return text, counts


def clean_session_markdown(text: str) -> tuple[str, dict[str, int]]:
    text, tool_n = strip_tool_payloads(text)
    text, loose = strip_loose_artifacts(text)
    stats = {"tool_blocks": tool_n, **loose}
    return text, stats


def process_file(path: Path, dry_run: bool) -> dict[str, int]:
    original = path.read_text(encoding="utf-8")
    new_text, stats = clean_session_markdown(original)
    if new_text == original:
        print(f"{path.name}: unchanged")
        return {}
    if dry_run:
        print(f"{path.name}: would clean {stats}, "
              f"{len(original)} -> {len(new_text)} bytes")
        return stats
    st = path.stat()
    path.write_text(new_text, encoding="utf-8")
    os.utime(path, (st.st_atime, st.st_mtime))
    print(f"{path.name}: cleaned {stats}, "
          f"{len(original)} -> {len(new_text)} bytes")
    return stats


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="+", help="session .md files or directories")
    ap.add_argument("--dry-run", action="store_true", help="report only, do not write")
    args = ap.parse_args(argv)

    files: list[Path] = []
    for p in args.paths:
        path = Path(p)
        if path.is_dir():
            files.extend(sorted(path.glob("*.md")))
        elif path.is_file():
            files.append(path)
        else:
            print(f"skip missing: {path}", file=sys.stderr)

    if not files:
        print("no files", file=sys.stderr)
        return 1

    totals: dict[str, int] = {}
    for f in files:
        stats = process_file(f, args.dry_run)
        for k, v in stats.items():
            totals[k] = totals.get(k, 0) + v
    summary = ", ".join(f"{k}={v}" for k, v in sorted(totals.items())) or "no changes"
    print(f"done: {len(files)} file(s); {summary}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
