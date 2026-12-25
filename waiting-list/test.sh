#!/usr/bin/env bash
# Self-check of waiting.sh against a stub herdr and a stub herdr-cards. Run as: bash test.sh [<waiting.sh>]
set -euo pipefail
W=${1:-$(cd "$(dirname "$0")" && pwd)/waiting.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HERDR_BIN_PATH=$T/herdr HERDR_CARDS_BIN=$T/herdr-cards STUB_LOG=$T/log
cat > "$HERDR_BIN_PATH" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB_LOG"
case "$1 $2" in
  "workspace list") echo '{"result":{"workspaces":[{"workspace_id":"w0","label":"★ waiting"}]}}' ;;
  "api snapshot") echo '{"result":{"snapshot":{
    "workspaces":[{"workspace_id":"w1","label":"alpha"},{"workspace_id":"w2","label":"beta"}],
    "tabs":[{"tab_id":"w1:t1","label":"lead"},{"tab_id":"w2:t1","label":"build"}],
    "panes":[{"pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1"},{"pane_id":"w2:p1","tab_id":"w2:t1","workspace_id":"w2"},{"pane_id":"w2:p2","tab_id":"w2:t1","workspace_id":"w2"}],
    "agents":[{"pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent_status":"working","tokens":{"fleet_mgr":"★ mgr"}},
      {"pane_id":"w2:p1","tab_id":"w2:t1","workspace_id":"w2","agent_status":"done"},{"pane_id":"w2:p2","tab_id":"w2:t1","workspace_id":"w2","agent_status":"blocked"}]}}}' ;;
esac
EOF
# The cards of four chats: two questions of one card and a card of a manager wait, a card of a closed chat waits,
# and the card of the blocked agent is answered.
cat > "$HERDR_CARDS_BIN" <<'EOF'
#!/usr/bin/env bash
printf '%s\t%s\t%s\t%s\t%s\n' 412.2 waiting 50m w2:p1 "412 · topic · 2" 7 waiting 20m w1:p1 "7 · topic" 412.3 waiting 5m w2:p1 "412 · topic · 3" \
  9 waiting 1m w9:p9 "9 · its chat is closed" 500 answered 3m w2:p2 "500 · topic"
EOF
chmod +x "$HERDR_BIN_PATH" "$HERDR_CARDS_BIN"
fail() { echo "FAIL: $*"; exit 1; }

got=$(bash "$W" waiting | tr '\037' '|')
want=$'w2:p1|2× beta · build\nw1:p1|1× ★ alpha · lead'
[ "$got" = "$want" ] || fail "only the chats with unanswered cards are listed, the longest wait first: $got"
echo "ok   only the chats with unanswered cards are listed, the longest wait first"

bash "$W" update
grep -q -- "workspace report-metadata w0 --source waiting-list --seq [0-9]* --token w1=2× beta · build --token w2=1× ★ alpha · lead --clear-token w3 --clear-token w4 --clear-token w5" "$STUB_LOG" \
  || fail "the rows go to the space as tokens: $(grep report-metadata "$STUB_LOG")"
echo "ok   the rows go to the space as tokens"

: > "$STUB_LOG"
out=$(sleep 6 | perl -e 'alarm 5; exec @ARGV' bash "$W" watch 2>/dev/null || true)
[[ $out == *$'\033[H'*'1  2× beta · build'* && $out != *$'\033[2J'* ]] || fail "the pane is drawn over its last frame, never cleared first"
[ "$(grep -c report-metadata "$STUB_LOG")" = 1 ] || fail "a list that has not changed is sent to the space once: $(grep -c report-metadata "$STUB_LOG") times"
echo "ok   the pane is redrawn in place, and an unchanged list is sent once"

printf '#!/usr/bin/env bash\nexit 1\n' > "$HERDR_CARDS_BIN"
[ -z "$(bash "$W" waiting)" ] || fail "without the cards plugin the list is empty"
echo "ok   without the cards plugin the list is empty"
