#!/usr/bin/env bash
# The "★ waiting" space lists the chats that hold question cards you have not answered (the cards plugin) as $w1..$w5
# sidebar tokens, the chat whose card has waited longest first.
# Its own pane runs `watch`: the same list with numbers, a digit focuses that chat, and a tick on which the list has
# changed refreshes the tokens.
set -uo pipefail
h=${HERDR_BIN_PATH:-$HOME/.local/bin/herdr}
c=${HERDR_CARDS_BIN:-$(command -v herdr-cards || echo "$HOME/.local/bin/herdr-cards")}
label="★ waiting"
max=5

widget() { "$h" workspace list | jq -r --arg l "$label" '[.result.workspaces[] | select(.label == $l)][0].workspace_id // empty'; }

# One line per chat: its pane, then the number of its unanswered cards ("2×"), "★" for a manager, the space and the tab.
# `herdr-cards ls --all` lists the cards of every chat, the waiting ones oldest first. A card whose pane is gone has no
# chat to show.
waiting() {
  local cards
  cards=$("$c" ls --all 2>/dev/null \
    | awk -F'\t' '$2 == "waiting" { if (!($4 in n)) chat[++k] = $4; n[$4]++ } END { for (i = 1; i <= k; i++) print chat[i] "\t" n[chat[i]] }' \
    | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {pane: .[0], n: .[1]})')
  "$h" api snapshot | jq -r --argjson cards "${cards:-[]}" '
    (.result.snapshot // .result) as $s
    | ($s.workspaces | map({(.workspace_id): .label}) | add) as $ws
    | ($s.tabs | map({(.tab_id): .label}) | add) as $tabs
    | $cards[] as $c
    | ($s.panes[] | select(.pane_id == $c.pane)) as $p
    | ([$s.agents[] | select(.pane_id == $c.pane and .tokens.fleet_mgr)] | length > 0) as $mgr
    | [$c.pane, $c.n + "×" + (if $mgr then " ★ " else " " end) + $ws[$p.workspace_id] + " · " + $tabs[$p.tab_id]]
    | join("\u001f")'
}

# update [<space> [<rows of waiting>]]
update() {
  local ws=${1:-$(widget)} args=() i=0 pane text
  [ -n "$ws" ] || return 0
  while IFS=$'\x1f' read -r pane text; do
    [ -n "$pane" ] || continue
    i=$((i + 1))
    [ "$i" -le "$max" ] && args+=(--token "w$i=$text")
  done <<<"${2-$(waiting)}"
  [ "$i" -gt "$max" ] && args[2 * max - 1]="w$max=+$((i - max + 1)) more"
  for ((j = i + 1; j <= max; j++)); do args+=(--clear-token "w$j"); done
  "$h" workspace report-metadata "$ws" --source waiting-list \
    --seq "$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000')" "${args[@]}" >/dev/null
}

watch() {
  local i panes key pane text rows last=- frame el=$'\033[K'
  while :; do
    rows=$(waiting)
    [ "$rows" = "$last" ] || { update "$(widget)" "$rows" && last=$rows; }
    frame="$label  ($(date +%H:%M:%S))  press a number to jump"
    i=0; panes=()
    while IFS=$'\x1f' read -r pane text; do
      [ -n "$pane" ] || continue
      i=$((i + 1)); panes[i]=$pane
      frame+="$el"$'\n'"$i  $text"
    done <<<"$rows"
    [ "$i" -gt 0 ] || frame+="$el"$'\n'"   nobody"
    # Drawn over the last frame in one write: a screen cleared first stays empty while the list is read, and blinks.
    printf '\033[H%s\033[K\033[J' "$frame"
    if read -r -s -n 1 -t 2 key && [[ $key =~ ^[1-9]$ ]] && [ -n "${panes[key]:-}" ]; then
      "$h" agent focus "${panes[key]}" >/dev/null 2>&1
    fi
  done
}

ensure() {
  local ws pane sock=${HERDR_SOCKET_PATH:-$HOME/.config/herdr/herdr.sock}
  ws=$(widget)
  [ -n "$ws" ] || ws=$("$h" workspace create --cwd "$HOME" --label "$label" --no-focus | jq -r .result.workspace.workspace_id)
  printf '{"id":"waiting","method":"workspace.move","params":{"workspace_id":"%s","insert_index":0}}\n' "$ws" \
    | perl -e 'alarm 3; exec @ARGV' nc -U "$sock" >/dev/null
  pane=$("$h" pane list --workspace "$ws" | jq -r '.result.panes[0].pane_id')
  "$h" pane process-info --pane "$pane" | grep -q 'waiting.sh' || "$h" pane run "$pane" "bash $(cd "$(dirname "$0")" && pwd)/waiting.sh watch" >/dev/null
  update "$ws"
}

"${1:-update}"
