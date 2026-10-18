#!/usr/bin/env python3
"""Export every Cursor agent chat for this workspace to Markdown.

Cursor keeps the full chat content (user prompts, assistant text, thinking,
tool calls and their results) in its global SQLite store,
``~/Library/Application Support/Cursor/User/globalStorage/state.vscdb``:

* ``composerData:<composerId>`` -- one row per chat: name, timestamps, the
  workspace it belongs to, and the ordered list of bubble ids.
* ``bubbleId:<composerId>:<bubbleId>`` -- one row per message bubble.

This is the same data the chat menu's "Export chat" item renders, so the
output follows that layout (``**User**`` / ``**Cursor**`` sections split by
``---``).  Each exported file's mtime (and atime) is set to the chat's
``lastUpdatedAt`` so the folder sorts chronologically.

Usage:
    py/export_cursor_chats.py [--out sessions] [--workspace PATH]
                              [--db PATH] [--survey] [--no-thinking]
                              [--no-tools] [--since-mtime]

``--workspace`` defaults to the repo root (parent of ``py/``).  ``--survey``
prints the bubble field / tool shapes found instead of writing files.
"""
from __future__ import annotations

import argparse
import collections
import datetime as dt
import json
import os
import re
import sqlite3
import sys
from pathlib import Path

DEFAULT_DB = Path.home() / "Library/Application Support/Cursor/User/globalStorage/state.vscdb"

USER_BUBBLE = 1
ASSISTANT_BUBBLE = 2


# ---------------------------------------------------------------- db access

def open_db(path: Path) -> sqlite3.Connection:
    # Read-only, and do not take locks that would bother the running IDE.
    uri = f"file:{path}?mode=ro&immutable=0"
    conn = sqlite3.connect(uri, uri=True)
    return conn


def iter_prefix(conn: sqlite3.Connection, prefix: str):
    """Yield (key, value) for keys with the prefix, using the PK index."""
    hi = prefix[:-1] + chr(ord(prefix[-1]) + 1)
    cur = conn.execute(
        "select key, value from cursorDiskKV where key >= ? and key < ?",
        (prefix, hi),
    )
    for key, value in cur:
        yield key, value


def load_json(value):
    if value is None:
        return None
    if isinstance(value, bytes):
        value = value.decode("utf-8", "replace")
    try:
        return json.loads(value)
    except json.JSONDecodeError:
        return None


def workspace_composers(conn, workspace_path: str):
    """All composerData rows whose workspaceIdentifier points at the folder."""
    want = os.path.realpath(workspace_path)
    out = []
    for key, value in iter_prefix(conn, "composerData:"):
        data = load_json(value)
        if not data:
            continue
        wid = data.get("workspaceIdentifier") or {}
        uri = wid.get("uri") or {}
        fs = uri.get("fsPath") or uri.get("path") or ""
        if fs and os.path.realpath(fs) == want:
            out.append(data)
    return out


def fetch_bubble(conn, composer_id: str, bubble_id: str):
    row = conn.execute(
        "select value from cursorDiskKV where key = ?",
        (f"bubbleId:{composer_id}:{bubble_id}",),
    ).fetchone()
    return load_json(row[0]) if row else None


def composer_bubbles(conn, composer):
    cid = composer["composerId"]
    headers = composer.get("fullConversationHeadersOnly") or []
    bubbles = []
    for h in headers:
        b = fetch_bubble(conn, cid, h["bubbleId"])
        if b is None:
            # Fall back to the inline conversation map, if any.
            b = (composer.get("conversationMap") or {}).get(h["bubbleId"])
        if b is None:
            b = {"type": h.get("type"), "bubbleId": h["bubbleId"], "_missing": True}
        bubbles.append(b)
    if not headers:
        # Older composers keep the whole conversation inline.
        for b in composer.get("conversation") or []:
            bubbles.append(b)
    return bubbles


# ---------------------------------------------------------------- survey

def survey(conn, composers):
    fields = collections.Counter()
    tool_names = collections.Counter()
    tool_fields = collections.Counter()
    samples = {}
    for c in composers:
        for b in composer_bubbles(conn, c):
            for k, v in b.items():
                if v in (None, "", [], {}, False, 0):
                    continue
                fields[(b.get("type"), k)] += 1
            tfd = b.get("toolFormerData")
            if tfd:
                name = tfd.get("name") or tfd.get("tool")
                tool_names[name] += 1
                for k in tfd:
                    tool_fields[k] += 1
                if name not in samples:
                    samples[name] = tfd
    print("== bubble fields (type, field): count")
    for (t, k), n in sorted(fields.items(), key=lambda x: (str(x[0][0]), x[0][1])):
        print(f"  {t} {k}: {n}")
    print("== toolFormerData fields")
    for k, n in tool_fields.most_common():
        print(f"  {k}: {n}")
    print("== tools")
    for k, n in tool_names.most_common():
        print(f"  {k}: {n}")
    print("== tool samples")
    for name, tfd in samples.items():
        s = {k: (v if not isinstance(v, str) or len(v) < 300 else v[:300] + "...") for k, v in tfd.items()}
        print(f"--- {name}\n{json.dumps(s, indent=1)[:2500]}")


# ---------------------------------------------------------------- markdown

def ts_to_local(ms_or_iso) -> dt.datetime | None:
    if ms_or_iso is None:
        return None
    if isinstance(ms_or_iso, (int, float)):
        return dt.datetime.fromtimestamp(ms_or_iso / 1000.0)
    try:
        d = dt.datetime.fromisoformat(str(ms_or_iso).replace("Z", "+00:00"))
        return d.astimezone()
    except ValueError:
        return None


def fence(text: str, lang: str = "") -> str:
    """Wrap text in a code fence longer than any run of backticks inside."""
    text = text if text.endswith("\n") else text + "\n"
    longest = max((len(m) for m in re.findall(r"`+", text)), default=0)
    ticks = "`" * max(3, longest + 1)
    return f"{ticks}{lang}\n{text}{ticks}\n"


def maybe_json(value):
    if isinstance(value, str):
        try:
            return json.loads(value)
        except (json.JSONDecodeError, TypeError):
            return value
    return value


def truncate(text: str, limit: int) -> str:
    if limit and len(text) > limit:
        return text[:limit] + f"\n... [{len(text) - limit} more characters]"
    return text


def tool_markdown(tfd: dict, opts) -> str:
    name = tfd.get("name") or tfd.get("tool") or "tool"
    params = maybe_json(tfd.get("rawArgs") or tfd.get("params"))
    result = maybe_json(tfd.get("result"))
    status = tfd.get("status")
    out = [f"*Tool: `{name}`*" + (f" ({status})" if status and status != "completed" else "") + "\n\n"]

    # Pull the most useful bits out of common tools.
    pretty_params = None
    if isinstance(params, dict):
        pretty_params = params
    elif params not in (None, ""):
        pretty_params = params
    if pretty_params is not None:
        if isinstance(pretty_params, dict) and set(pretty_params) <= {"command", "description", "working_directory", "block_until_ms", "required_permissions", "is_background", "explanation"} and "command" in pretty_params:
            cmd = pretty_params["command"]
            out.append(fence(cmd, "bash"))
        else:
            out.append(fence(json.dumps(pretty_params, indent=2, ensure_ascii=False), "json"))

    if opts.tool_results and result not in (None, ""):
        if isinstance(result, dict):
            # Common shapes: {"output": ...}, {"contents": ...}, {"content": ...}
            text = None
            for k in ("output", "contents", "content", "result", "text", "stdout"):
                v = result.get(k)
                if isinstance(v, str) and v.strip():
                    text = v
                    break
            if text is None:
                text = json.dumps(result, indent=2, ensure_ascii=False)
                lang = "json"
            else:
                lang = ""
        else:
            text = str(result)
            lang = ""
        out.append("Result:\n\n" + fence(truncate(text, opts.result_limit), lang))
    return "".join(out)


def bubble_markdown(b: dict, opts) -> str:
    parts = []
    btype = b.get("type")
    if btype == USER_BUBBLE:
        text = b.get("text") or ""
        parts.append(text.rstrip() + "\n")
        ctx = b.get("context") or {}
        files = [f.get("uri", {}).get("path") or f.get("uri", {}).get("fsPath") for f in ctx.get("fileSelections") or []]
        files = [f for f in files if f]
        if files:
            parts.append("\nAttached files:\n" + "".join(f"- `{f}`\n" for f in files))
        imgs = ctx.get("selectedImages") or []
        if imgs:
            parts.append(f"\n({len(imgs)} image attachment(s))\n")
        return "".join(parts)

    # Assistant side.
    th = b.get("thinking")
    if opts.thinking and isinstance(th, dict) and th.get("text", "").strip():
        t = th["text"].strip()
        quoted = "\n".join("> " + ln if ln else ">" for ln in t.splitlines())
        parts.append(f"<details><summary>Thinking</summary>\n\n{quoted}\n\n</details>\n")
    text = b.get("text") or ""
    if text.strip():
        parts.append(text.rstrip() + "\n")
    tfd = b.get("toolFormerData")
    if opts.tools and tfd:
        parts.append(tool_markdown(tfd, opts))
    if b.get("_missing"):
        parts.append("*(message content not found in store)*\n")
    return "".join(parts)


def composer_markdown(conn, composer, opts, cursor_version: str) -> str:
    name = composer.get("name") or "Untitled chat"
    created = ts_to_local(composer.get("createdAt"))
    updated = ts_to_local(composer.get("lastUpdatedAt"))
    model = ((composer.get("modelConfig") or {}).get("modelName")) or ""
    lines = [f"# {name}\n\n"]
    meta = []
    if created:
        meta.append(f"created {created.strftime('%Y-%m-%d %H:%M:%S %Z').strip()}")
    if updated:
        meta.append(f"last updated {updated.strftime('%Y-%m-%d %H:%M:%S %Z').strip()}")
    if model:
        meta.append(f"model {model}")
    meta.append(f"mode {composer.get('unifiedMode') or 'agent'}")
    meta.append(f"id {composer['composerId']}")
    lines.append("_Exported from Cursor" + (f" ({cursor_version})" if cursor_version else "") + "; " + ", ".join(meta) + "_\n\n")

    bubbles = composer_bubbles(conn, composer)
    role = None
    for b in bubbles:
        md = bubble_markdown(b, opts)
        if not md.strip():
            continue
        btype = b.get("type")
        new_role = "User" if btype == USER_BUBBLE else "Cursor"
        if new_role != role:
            lines.append("---\n\n")
            lines.append(f"**{new_role}**\n\n")
            role = new_role
        lines.append(md + "\n")

    # Subagents (Task tool runs) get appended so nothing is lost.
    for sid in composer.get("subagentComposerIds") or []:
        row = conn.execute("select value from cursorDiskKV where key = ?", (f"composerData:{sid}",)).fetchone()
        sub = load_json(row[0]) if row else None
        if not sub:
            continue
        lines.append("---\n\n")
        lines.append(f"## Subagent: {sub.get('name') or sid}\n\n")
        sub_role = None
        for b in composer_bubbles(conn, sub):
            md = bubble_markdown(b, opts)
            if not md.strip():
                continue
            new_role = "User" if b.get("type") == USER_BUBBLE else "Cursor"
            if new_role != sub_role:
                lines.append(f"**{new_role}**\n\n")
                sub_role = new_role
            lines.append(md + "\n")
    return "".join(lines)


def slugify(name: str) -> str:
    s = re.sub(r"[^\w\s-]", "", name, flags=re.UNICODE).strip()
    s = re.sub(r"[\s_-]+", "-", s)
    return s[:60].strip("-") or "chat"


def cursor_version() -> str:
    for p in ("/Applications/Cursor.app/Contents/Resources/app/package.json",
              str(Path.home() / "Applications/Cursor.app/Contents/Resources/app/package.json")):
        try:
            with open(p) as fh:
                return json.load(fh).get("version", "")
        except (OSError, json.JSONDecodeError):
            continue
    return ""


# ---------------------------------------------------------------- main

def main(argv=None):
    repo = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", default=str(repo / "sessions"), help="output folder (default: <repo>/sessions)")
    ap.add_argument("--workspace", default=str(repo), help="workspace folder whose chats to export")
    ap.add_argument("--db", default=str(DEFAULT_DB), help="Cursor global state.vscdb")
    ap.add_argument("--survey", action="store_true", help="print bubble/tool shapes, write nothing")
    ap.add_argument("--no-thinking", dest="thinking", action="store_false", help="omit thinking blocks")
    ap.add_argument("--no-tools", dest="tools", action="store_false", help="omit tool calls")
    ap.add_argument("--no-tool-results", dest="tool_results", action="store_false", help="omit tool results")
    ap.add_argument("--result-limit", type=int, default=20000, help="max characters per tool result (0 = unlimited)")
    ap.add_argument("--include-subagents", action="store_true",
                    help="also write subagent composers as their own files (they are always appended to their parent)")
    opts = ap.parse_args(argv)

    conn = open_db(Path(opts.db))
    composers = workspace_composers(conn, opts.workspace)
    if opts.survey:
        survey(conn, composers)
        return 0

    # Subagents live under their parent chat unless asked otherwise.
    sub_ids = set()
    for c in composers:
        sub_ids.update(c.get("subagentComposerIds") or [])

    out = Path(opts.out)
    out.mkdir(parents=True, exist_ok=True)
    version = cursor_version()
    written = 0
    used = set()
    for c in sorted(composers, key=lambda c: c.get("createdAt") or 0):
        if c["composerId"] in sub_ids and not opts.include_subagents:
            continue
        created = ts_to_local(c.get("createdAt")) or dt.datetime.now()
        base = f"{created.strftime('%Y-%m-%d_%H%M')}_{slugify(c.get('name') or 'untitled')}"
        fname = base + ".md"
        n = 2
        while fname in used:
            fname = f"{base}-{n}.md"
            n += 1
        used.add(fname)
        path = out / fname
        path.write_text(composer_markdown(conn, c, opts, version), encoding="utf-8")
        mtime = (c.get("lastUpdatedAt") or c.get("createdAt") or 0) / 1000.0
        if mtime:
            os.utime(path, (mtime, mtime))
        written += 1
        print(f"{path.name}  ({ts_to_local(c.get('lastUpdatedAt')) or ''})")
    print(f"wrote {written} chat(s) to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
