#!/usr/bin/env bash
# Tests for guard-claude.sh: feeds sample requests to the guard and compares the decision with
# what's expected. Run after any change: bash ~/.config/scripts/test-guard-claude.sh
# Needs jq. Changes nothing (the fake chat log goes to mktemp, removed after).
H="$(cd "$(dirname "$0")" && pwd)/guard-claude.sh"
command -v jq >/dev/null || { echo "needs jq"; exit 1; }
bash -n "$H" || { echo "SYNTAX ERROR in $H"; exit 1; }
fail=0
TP=$(mktemp); trap 'rm -f "$TP"' EXIT   # fake chat log for the git tests
said() { # write a chat log whose latest user message is $1 (plus tool results after it)
    jq -cn --arg m "$1" '{type:"user",message:{role:"user",content:$m}}' > "$TP"
    jq -cn '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:"ok, I will commit and push"}]}}' >> "$TP"
    jq -cn '{type:"user",message:{role:"user",content:[{type:"tool_result",content:"push commit"}]}}' >> "$TP"
}
t() { # expect tool value
    local want=$1 tool=$2 val=$3 key=command got
    [ "$tool" = Bash ] || key=file_path
    got=$(jq -cn --arg t "$tool" --arg k "$key" --arg v "$val" --arg tp "$TP" '{tool_name:$t,transcript_path:$tp,tool_input:{($k):$v}}' |
        bash "$H" | jq -r '.hookSpecificOutput.permissionDecision // "pass"')
    [ -n "$got" ] || got=pass
    if [ "$got" = "$want" ]; then printf 'ok    %-5s %s\n' "$got" "$val"
    else printf 'WRONG %-5s (want %s) %s\n' "$got" "$want" "$val"; fail=1; fi
}
said 'looks good'
echo "== git"
t deny Bash 'git commit -m "x"'
t deny Bash 'cd ~/repos/stocktools && git add -A && git commit -m x'
t deny Bash 'git -C ~/dotfiles push'
t pass Bash 'git status --short && git diff --stat'
t pass Bash 'git log --oneline -5'
t deny Bash '/usr/bin/git -C ~/x commit -m y'
t deny Bash "tmux send-keys -t 0:3 'git push' Enter"
t pass Bash 'echo "copied from github.com/mattpocock/skills at commit f72828b" > SOURCE.md'
t pass Bash 'gh api repos/x/y/commits/main'
echo "== git when the user asked"
said 'Works now, commit it please'
t pass Bash 'git add -A && git commit -m x'
t deny Bash 'git commit -m x && git push'
said 'commit and push'
t pass Bash 'git commit -m x && git push'
said 'Push it'
t pass Bash 'git push'
t deny Bash 'git commit -m x'
said 'yes'
t deny Bash 'git push'
said 'looks good'
echo "== secrets"
t deny Bash 'cat .env'
t deny Bash 'cat ~/repos/stocktools/.env'
t deny Bash 'grep API_KEY .env'
t deny Bash 'head -3 ~/.ssh/id_ed25519'
t deny Bash 'cat ~/.netrc'
t deny Bash 'jq . credentials.json'
t deny Read /home/wade/repos/stocktools/.env
t deny Read /home/wade/.ssh/id_rsa
t deny Read /x/server.pem
t pass Bash 'cat .env.example'
t pass Bash 'cp .env.example .env'
t pass Bash 'test -f .env && echo yes'
t pass Bash "grep -q '^API_KEY=.' .env && echo set"
t pass Bash 'grep -c . .env'
t deny Bash 'grep -q x .env; cat .env'
t pass Bash 'cat .gitignore'
t pass Bash 'cat environment.yml'
t pass Read /home/wade/repos/stocktools/.env.example
t pass Read /x/keyboard.md
t pass Bash "python3 - <<'EOF'
row='Client: makes ~/.ssh/id_ed25519 (your passphrase)'
EOF
git diff README.md | head"
t pass Bash "grep -rn KEY src | head; grep -q '^KEY=.' .env && echo set"
t pass Bash 'cp .env /tmp/x/ 2>/dev/null; python3 -m pytest -q | tail -1'
t deny Bash "ls; grep -E '^A_(B|C)' .env | sed 's/=.*//'"
t deny Bash 'x=$(grep DATA .env | cut -d= -f2-)'
echo "== what the phone guard blocks but the PC allows"
t pass Bash 'make -j8'
t pass Bash 'uv pip install lxml'
t pass Bash 'sudo pacman -S --needed gcc'
[ $fail = 0 ] && echo "ALL OK" || { echo "FAILURES"; exit 1; }
