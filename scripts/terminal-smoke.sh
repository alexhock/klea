#!/usr/bin/env bash
# Run in the disposable Ubuntu container as its regular user.
set -euo pipefail
export LC_ALL=C.UTF-8
cd "$(mktemp -d)"
session=klea-test
tmux new-session -d -s "$session" -x 150 -y 44
trap 'tmux kill-session -t "$session" 2>/dev/null || true' EXIT
tmux set-option -t "$session" remain-on-exit on
tmux respawn-pane -k -t "$session" ' "$HOME/.local/share/klea-linux/klea" tui --user-id terminal-smoke; status=$?; echo "$status" > exit-code; exit "$status"'

wait_for() {
    local deadline=$((SECONDS + $1))
    while (( SECONDS < deadline )); do
        screen=$(tmux capture-pane -p -t "$session")
        if cut -c 1-90 <<< "$screen" | grep -Eq "$2"; then return 0; fi
        if [[ $(tmux display-message -p -t "$session" '#{pane_dead}') == 1 ]]; then break; fi
        sleep 0.5
    done
    echo "Terminal did not display $2" >&2
    printf '%s\n' "$screen" | tee "$HOME/terminal.txt" >&2
    exit 1
}

wait_for 90 'Type a query'
prompt='What is six plus six? Reply with just the number.'
tmux send-keys -t "$session" -l "$prompt"
wait_for 15 'Reply with just the number'
tmux send-keys -t "$session" Enter
# The 150-column layout puts the inspector to the right of the transcript.
wait_for 60 '^[[:space:]]*(12|[Tt]welve)[.!]?[[:space:]]*$'
grep -Fq "$prompt" <<< "$screen"
printf '%s\n' "$screen" > "$HOME/terminal.txt"
echo "Terminal displayed the question and the correct reply"
tmux send-keys -t "$session" C-q
wait_for 15 'Exit Klea'
tmux send-keys -t "$session" Tab Enter
for _ in {1..60}; do
    if [[ $(tmux display-message -p -t "$session" '#{pane_dead}') == 1 ]]; then
        if [[ ! -f exit-code || $(cat exit-code) != 0 ]]; then
            echo "Terminal failed: $(cat exit-code || echo 'missing exit code')" >&2
            tmux capture-pane -p -S -100 -t "$session" >&2
            exit 1
        fi
        echo "Terminal exited cleanly"
        exit 0
    fi
    sleep 0.5
done
echo "Terminal did not exit" >&2
tmux capture-pane -p -t "$session"
exit 1
