#!/usr/bin/env bash
# Claude Code on this PC: CLAUDE.md, memory and skills from the shared copy in MEGA
# (~/MEGASync/Claude, the same one the phone uses), the rules guard (guard-claude.sh) and the
# rm guard (guard-rm.py), and a SessionStart hook that links skills added later on another device.
# Safe to re-run; run by setup.sh. Needs jq. Claude Code itself installs with:
#   curl -fsSL https://claude.ai/install.sh | bash
set -euo pipefail

KNOW="$HOME/MEGASync/Claude"
GUARD="$HOME/.config/scripts/guard-claude.sh"
RMGUARD="$HOME/.config/scripts/guard-rm.py"   # deletes go to trash-put
LINKS="$HOME/.config/scripts/link-claude-skills.sh"   # new shared skills, at session start
C="$HOME/.claude"
S="$C/settings.json"
mkdir -p "$C"

# A real file/folder in the way is moved aside, not deleted.
link() {
    if [ -e "$2" ] && [ ! -L "$2" ]; then
        mv "$2" "$2.bak-$(date +%Y%m%d-%H%M%S)"
        echo "  moved old $2 aside (.bak-<time>)"
    fi
    ln -sfn "$1" "$2"
}

# Not synced yet (fresh install)? Skip and warn: never create an empty folder MEGA could sync
# over the real one.
MEM=
if [ -f "$KNOW/CLAUDE.md" ]; then
    echo "==> Linking CLAUDE.md and skills to $KNOW"
    MEM="$KNOW/memory"
    link "$KNOW/CLAUDE.md" "$C/CLAUDE.md"
    mkdir -p "$C/skills"
    for d in "$KNOW"/skills/*/; do
        [ -d "$d" ] && link "${d%/}" "$C/skills/$(basename "$d")"
    done
else
    echo "WARNING: $KNOW/CLAUDE.md not found: Claude starts without your rules and memory."
    echo "  Log in to MEGA, wait for ~/MEGASync to sync, then rerun: bash $0"
fi

echo "==> Guard hook and shared memory in $S"
# Merged into existing settings (never replaced); re-running doesn't duplicate anything.
[ -f "$S" ] || echo '{}' > "$S"
cp -p "$S" "$S.bak-setup"
jq --arg mem "$MEM" --arg cmd "bash $GUARD" --arg rmcmd "python3 -I $RMGUARD" --arg lncmd "bash $LINKS" '
    # Drop any earlier copy of our hooks (also the old ~/.claude/hooks/guard-rm.py entry),
    # so there is always exactly one of each.
    .hooks.PreToolUse = ([(.hooks.PreToolUse // [])[]
        | select(any(.hooks[]?; (.command // "") | test("/guard-claude\\.sh$|/guard-rm\\.py$")) | not)]
        + [{matcher: "Bash|Read",
            hooks: [{type: "command", command: $cmd, timeout: 10, statusMessage: "Checking rules guard"}]},
           {matcher: "Bash",
            hooks: [{type: "command", command: $rmcmd, timeout: 10, statusMessage: "Checking rm guard"}]}])
    # Link skills made on another device (the loop above runs only when setup does).
    | .hooks.SessionStart = ([(.hooks.SessionStart // [])[]
        | select(any(.hooks[]?; (.command // "") | test("/link-claude-skills\\.sh$")) | not)]
        + [{hooks: [{type: "command", command: $lncmd, timeout: 10}]}])
    # One memory for every folder and device (in MEGA), once it has synced.
    | if $mem != "" then .autoMemoryDirectory = $mem else . end
' "$S" > "$S.tmp"
jq -e . "$S.tmp" >/dev/null && mv "$S.tmp" "$S"
echo "Claude setup done. Test the guards: bash $(dirname "$GUARD")/test-guard-claude.sh; bash $(dirname "$GUARD")/test-guard-rm.sh"
