#!/usr/bin/env bash
# Claude Code PreToolUse guard for the PCs (installed by setup-claude.sh). Turns two rules of
# the shared CLAUDE.md (~/MEGASync/Claude) into checks:
#   git      git commit / git push, unless the user's latest message says commit / push
#   secrets  printing .env, keys, credentials (Bash readers or the Read tool; grep -q/-c is fine)
# Strict on purpose: it never asks, it denies, so unattended runs don't stall on a prompt.
# Each reason names the allowed way. Same rules as the phone's rules-guard (termux-kits): change
# both together. Catches accidents, not a determined bypass. After changing it run:
#   bash ~/.config/scripts/test-guard-claude.sh

decide() { # decision reason
    jq -cn --arg d "$1" --arg r "rules guard: $2" \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
    exit 0
}
command -v jq >/dev/null || {
    echo '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"rules guard: jq is missing (pacman -S jq)"}}'
    exit 0
}

input=$(cat)
tool=$(jq -r '.tool_name // ""' <<<"$input" 2>/dev/null) || decide deny "could not read this request"

# Secret files: .env (not .env.example etc.), SSH keys, .netrc, credentials/secrets files, .pem/.key.
SECRET='(^|[/[:space:]"'"'"'=])(\.env(\.[[:alnum:]_-]+)?|id_(rsa|dsa|ecdsa|ed25519)|\.netrc|\.git-credentials|[[:alnum:]_.-]*credentials[[:alnum:]_.-]*\.json|secrets?\.(json|ya?ml|toml|env)|[[:alnum:]_.-]+\.(pem|key))([[:space:];|&)"'"'"']|$)'
NOT_SECRET='\.env\.(example|sample|template|dist)'
is_secret() { sed -E "s/$NOT_SECRET//g" <<<"$1" | grep -qE "$SECRET"; }

# Did the user's latest typed message (not tool results, not /command output) mention $1?
user_asked() {
    local tp msg
    tp=$(jq -r '.transcript_path // ""' <<<"$input" 2>/dev/null)
    [ -f "$tp" ] || return 1
    msg=$(tail -n 400 "$tp" | jq -rR 'fromjson? | select(.type == "user" and (.isMeta | not))
        | .message.content | if type == "string" then . else ([.[]? | select(.type == "text") | .text] | join(" ")) end
        | select(length > 0 and (startswith("<") | not)) | gsub("\n"; " ")' 2>/dev/null | tail -n 1)
    grep -qiE "(^|[^[:alnum:]])$1" <<<"$msg"
}

case "$tool" in
    Read)
        path=$(jq -r '.tool_input.file_path // ""' <<<"$input" 2>/dev/null)
        is_secret " $path" && decide deny "reading $path would show a secret file (CLAUDE.md: never print them)"
        ;;
    Bash)
        cmd=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || decide deny "could not read this Bash request"
        B='(^|[^[:alnum:]_.-])'      # word start
        E='([[:space:];|&)"'"'"']|$)'  # word end

        # git: commit/push need the user's go-ahead: their latest message says "commit"
        # (for git commit) / "push" (for git push).
        for verb in commit push; do
            # git as a whole word (not github.com/... in some text) then the verb as a word.
            grep -qE "${B}git[[:space:]]([^|;&]*[[:space:]])?$verb$E" <<<"$cmd" || continue
            user_asked "$verb" ||
                decide deny "git $verb: only after the user tried the change and asked for it (their latest message doesn't say \"$verb\")"
        done

        # secrets: commands that print a secret file. `grep -q` / `grep -c` print no contents,
        # so they stay allowed: that's how to check a key is set (grep -q '^API_KEY=.' .env).
        READERS='cat|tac|nl|head|tail|less|more|bat|grep|egrep|fgrep|rg|sed|awk|cut|sort|uniq|diff|strings|xxd|od|hexdump|base64|jq|yq|python[0-9.]*|perl|ruby|node|curl'
        quiet=$(sed -E "s/${B}grep[[:space:]]+-[[:alpha:]]*[qc][[:alpha:]]*([[:space:]]|$)/\1QUIETGREP\2/g" <<<"$cmd")
        # Per command piece (split at ; & and newlines): a reader and a secret name must meet
        # in the same piece, so a secret's name in text (a README row) or next to grep -q passes.
        while IFS= read -r seg; do
            grep -qE "${B}($READERS)$E" <<<"$seg" && is_secret "$seg" &&
                decide deny "this may print a secret file (CLAUDE.md: never print .env, keys, credentials). To check a key is set: grep -q '^NAME=.' file && echo set"
        done < <(tr ';&' '\n\n' <<<"$quiet")
        ;;
esac
exit 0
