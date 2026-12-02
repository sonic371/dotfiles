#!/usr/bin/env bash
# Tests for guard-rm.py: feeds sample Bash requests to the guard and compares the decision
# with what's expected. Run after any change: bash ~/.config/scripts/test-guard-rm.sh
# Needs python3 and jq. Changes nothing: it only feeds text to the guard.
H="$(cd "$(dirname "$0")" && pwd)/guard-rm.py"
command -v jq >/dev/null || { echo "needs jq"; exit 1; }
# Syntax check without writing __pycache__ (this folder is the dotfiles repo).
python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$H" || { echo "SYNTAX ERROR in $H"; exit 1; }
fail=0
t() { # expect command [cwd]
    local want=$1 val=$2 cwd=${3:-/home/wade} got
    got=$(jq -cn --arg v "$val" --arg c "$cwd" '{tool_name:"Bash",cwd:$c,tool_input:{command:$v}}' |
        python3 -I "$H" | jq -r '.hookSpecificOutput.permissionDecision')
    [ -n "$got" ] || got=pass
    if [ "$got" = "$want" ]; then printf 'ok    %-5s %s  [%s]\n' "$got" "$val" "$cwd"
    else printf 'WRONG %-5s (want %s) %s  [%s]\n' "$got" "$want" "$val" "$cwd"; fail=1; fi
}
echo "== rm outside /tmp: denied (use trash-put)"
t deny 'rm notes.txt'
t deny 'rm -rf ~/old'
t deny 'sudo rm /etc/foo'
t deny 'cd x && rm a.txt'
t deny 'unlink link'
t deny 'find . -name "*.bak" -delete'
t deny 'find ~/x -exec rm {} \;'
t deny 'timeout 5 rm a'
t deny 'echo $(rm a)'
t deny 'rm "$DIR/x"'
t deny '/usr/bin/rm a'
t deny 'rm /tmp/a /home/wade/b'
t deny 'rm a.txt' /tmp/../home/wade
echo "== rm inside /tmp: allowed"
t pass 'rm /tmp/a.txt'
t pass 'rm -rf /tmp/claude-1000/scratch'
t pass 'rm a.txt' /tmp/work
t pass 'find /tmp/x -delete'
echo "== mega-rm: asks (cloud deletes are permanent)"
t ask  'mega-rm /MEGASync/x'
t ask  'mega-rm -rf /old </dev/null'
echo "== other commands: untouched"
t pass 'trash-put notes.txt'
t pass 'trash-restore'
t pass 'git rm --cached x'
t pass 'ls -la'
t pass 'grep -r delete src/'
t pass 'echo "rm is blocked"'
[ $fail = 0 ] && echo "ALL OK" || { echo "FAILURES"; exit 1; }
