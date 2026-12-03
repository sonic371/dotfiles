#!/usr/bin/env bash
# Link each shared skill (~/MEGASync/Claude/skills/<name>) into ~/.claude/skills, so a skill
# made on another device shows up here. Only adds missing links: never moves or deletes.
# Run by Claude's SessionStart hook (set up by setup-claude.sh); stays silent, since a
# SessionStart hook's output goes into Claude's context. New skills load from the next session.
KNOW="$HOME/MEGASync/Claude/skills"
DEST="$HOME/.claude/skills"
[ -d "$KNOW" ] || exit 0
mkdir -p "$DEST"
for d in "$KNOW"/*/; do
    [ -d "$d" ] || continue
    n=$(basename "$d")
    [ -e "$DEST/$n" ] || [ -L "$DEST/$n" ] || ln -s "${d%/}" "$DEST/$n"
done
exit 0
