#!/usr/bin/env python3
"""PreToolUse hook for Bash: send deletions to the trash instead of rm.
Installed by setup-claude.sh (dotfiles). Tests: test-guard-rm.sh.

- rm / unlink / find -delete / find -exec rm  -> denied, unless every target is under /tmp
  (which also covers Claude's scratchpad, /tmp/claude-<uid>/...).
- mega-rm                                       -> ask the user (cloud deletes are permanent).
Unparseable commands that mention rm are denied too (fail closed).
"""
import json
import os
import re
import shlex
import sys

ALLOWED_ROOTS = ("/tmp/",)
WRAPPERS = {"sudo", "doas", "env", "command", "builtin", "exec", "nohup", "nice",
            "ionice", "time", "timeout", "xargs", "stdbuf", "chronic"}
OPERATORS = {";", "&", "&&", "|", "||", "(", ")", "\n", ";;", "|&"}

TRASH_MSG = (
    "Blocked by guard-rm.py (dotfiles): don't use rm outside /tmp. "
    "Use `trash-put <paths>` instead (restorable with trash-restore). "
    "For caches use the tool's own cleaner (uv cache clean, go clean -cache, ...). "
    "Run destructive steps as separate commands, not in a long ';' chain."
)


def decide(kind, reason):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": kind,
        "permissionDecisionReason": reason,
    }}))
    sys.exit(0)


def under_allowed(path, cwd):
    if not path or "$" in path or "`" in path or path.startswith("~"):
        return False  # unexpanded variable/home: can't tell, so treat as unsafe
    full = os.path.normpath(os.path.join(cwd, path))
    return any((full + "/").startswith(root) for root in ALLOWED_ROOTS)


def segments(tokens):
    seg = []
    for t in tokens:
        if t in OPERATORS:
            if seg:
                yield seg
            seg = []
        else:
            seg.append(t)
    if seg:
        yield seg


def strip_wrappers(seg):
    i = 0
    while i < len(seg):
        t = seg[i]
        base = os.path.basename(t.lstrip("\\"))
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", t):          # VAR=value prefix
            i += 1
        elif base in WRAPPERS:
            i += 1
            while i < len(seg) and seg[i].startswith("-"):    # wrapper flags
                i += 1
            if base == "timeout" and i < len(seg) and re.match(r"^\d", seg[i]):
                i += 1                                        # timeout DURATION
        else:
            break
    return seg[i:]


def check_rm_args(args, cwd, what):
    targets = [a for a in args if not a.startswith("-") or a == "-"]
    if not targets or not all(under_allowed(a, cwd) for a in targets):
        decide("deny", f"{TRASH_MSG} (found: {what} {' '.join(args)})")


def main():
    data = json.load(sys.stdin)
    cmd = data.get("tool_input", {}).get("command", "") or ""
    cwd = data.get("cwd") or os.getcwd()

    if not re.search(r"\b(rm|unlink|mega-rm|delete)\b", cmd):
        sys.exit(0)

    # Treat command substitutions and newlines as command separators.
    flat = re.sub(r"\$\(|`", " ; ", cmd).replace("\n", " ; ")
    try:
        lex = shlex.shlex(flat, posix=True, punctuation_chars=";&|()")
        lex.whitespace_split = True
        tokens = list(lex)
    except ValueError:
        if re.search(r"(^|[\s;&|(`])(sudo\s+)?\\?(/\S*/)?(rm|unlink)\s", cmd):
            decide("deny", TRASH_MSG + " (command could not be parsed)")
        sys.exit(0)

    ask = False
    for seg in segments(tokens):
        seg = strip_wrappers(seg)
        if not seg:
            continue
        name = os.path.basename(seg[0].lstrip("\\"))
        if name in ("rm", "unlink"):
            check_rm_args(seg[1:], cwd, name)
        elif name == "mega-rm":
            ask = True
        elif name == "find":
            paths = []
            for t in seg[1:]:
                if t.startswith("-") or t in ("!", "("):
                    break
                paths.append(t)
            paths = paths or ["."]
            for j, t in enumerate(seg):
                if t in ("-exec", "-execdir", "-ok", "-okdir") and j + 1 < len(seg) \
                        and os.path.basename(seg[j + 1]) in ("rm", "unlink"):
                    check_rm_args(paths, cwd, "find -exec rm on")
                if t == "-delete":
                    check_rm_args(paths, cwd, "find -delete on")

    if ask:
        decide("ask", "mega-rm deletes from the MEGA cloud permanently (no rubbish bin). Confirm the targets.")
    sys.exit(0)


if __name__ == "__main__":
    main()
