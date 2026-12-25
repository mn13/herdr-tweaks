#!/usr/bin/env zsh
# Question cards: an agent files what it needs to ask the human as one card per thread (a ticket, a worker).
# Cards belong to the chat that filed them, which is the agent's pane. A panel beside that chat shows them, the human
# answers there, and the answer reaches the agent as the prompt "[<id>] <answer>".
# A card stays until the agent closes it, so no question is left behind in the scrollback.
# A card taller than half the panel that ends in several numbered questions is filed as one card per question, so each
# is answered on its own, and it stays split when it is set again. The agent goes on using its own id: the answer to
# question 2 of card 412 arrives as "[412] 2 ...".
setopt extended_glob null_glob pipe_fail
zmodload zsh/datetime
zmodload -F zsh/stat b:zstat

self=${0:A}
h=${HERDR_BIN_PATH:-$HOME/.local/bin/herdr}
dir=${HERDR_CARDS_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/herdr-cards}
mkdir -p $dir
M='  '  # left margin of everything the panel draws
B=$'\e[1m' D=$'\e[2m' Y=$'\e[33m' G=$'\e[32m' R=$'\e[31m' Z=$'\e[0m' T=$'\t'
typeset -i editing=0 left=0 closing=0 nav=0 jumped=0
typeset ans= held=

# A card is named by its key "<owner pane>/<id>"; its files are $dir/<key>.md and the .ws .sent .queue .last beside it.
# The card of one question of card <id> is "<id>.<n>", and its .of file holds "<id> <n>".
die() { print -u2 -r -- "herdr-cards: $*"; exit 1 }
valid() { [[ $1 == [A-Za-z0-9_][A-Za-z0-9._-]# ]] || die "bad card id '$1': letters, digits, dot, dash and underscore only" }
need_own() {
  own=${HERDR_CARDS_OWNER:-${HERDR_PANE_ID:-}}
  [[ $own == [A-Za-z0-9:_-]## ]] || die "run it from the agent's herdr pane (HERDR_PANE_ID is not set)"
}
rd() { [[ -r $1 ]] && print -r -- "$(<$1)" }
title() { head -n 1 $dir/$1.md }
mtime() { zstat +mtime $1 }
age() { local s=$(( EPOCHSECONDS - $(mtime $1) )); (( s < 3600 )) && print "$(( s / 60 ))m" || print "$(( s / 3600 ))h$(( s % 3600 / 60 ))m" }
# The last column is the project the card was filed from, so that other tools can pick one project's events.
log() { print -r -- "$(date '+%F %T')$T$1$T$2$T${3//$'\n'/ }$T$(rd $dir/$1.dir)" >> $dir/log.tsv }
# The id the agent knows a card by, and the prompt an answer to it goes out as.
thread() { local of=$(rd $dir/$1.of); print -r -- ${${of% *}:-${1:t}} }
prompt_of() { local of=$(rd $dir/$1.of); if [[ -n $of ]]; then print -r -- "[${of% *}] ${of##* } $2"; else print -r -- "[${1:t}] $2"; fi }
# thread_cards <id>: this chat's cards of <id>, the card itself or the cards of its questions, into $ks
thread_cards() { local k; ks=(); for k in $dir/$own/*.md(Nn); do k=${${k:t}%.md}; [[ $k == $1 || $(thread $own/$k) == $1 ]] && ks+=($k); done }

# Every list takes an optional owner; without one it covers the cards of all chats.
keys() {
  local f; local -a fs
  if [[ -n ${1:-} ]]; then fs=($dir/$1/*.md(N.nOmon)); else fs=($dir/*/*.md(N.nOmon)); fi
  for f in $fs; do print -r -- ${${f#$dir/}%.md}; done
}
# A card waits for the human until they answer it, and again once the agent rewrites it.
waits() { [[ ! -e $dir/$1.sent || $dir/$1.md -nt $dir/$1.sent ]] }
# A card the agent rewrote after the human's answer: its reply, often to a question the human asked in that answer.
replied() { [[ -e $dir/$1.sent && $dir/$1.md -nt $dir/$1.sent ]] }
# front <key>...: the replied cards first, the earliest reply first, then the others in their order. The panel and the
# popup open cards in this order; ls and the sidebar keep the oldest first, which the waiting list reads.
front() { local k; local -a rest; for k; do if replied $k; then print -r -- $k; else rest+=($k); fi; done; (( ! $#rest )) || print -rl -- $rest }
waiting() { local k; for k in $(keys ${1:-}); do waits $k && print -r -- $k; done }
order() { local k; waiting ${1:-}; for k in $(keys ${1:-}); do waits $k || print -r -- $k; done }
count() { local -a a; a=($("$@")); print -r -- $#a }

# The sidebar row of each space lists its waiting cards as the workspace token $cards.
sync() {
  local -A by; local -a a all; local k ws text seq=${${EPOCHREALTIME/./}[1,13]}  # milliseconds
  for k in $(waiting); do ws=$(rd $dir/$k.ws); [[ -n $ws ]] && by[$ws]+=" $(thread $k)"; done
  all=(${(k)by} ${(f)"$(rd $dir/.spaces)"})
  for ws in ${(u)all}; do
    [[ -n $ws ]] || continue
    if [[ -n ${by[$ws]:-} ]]; then
      a=(${(u)=by[$ws]}); text="? ${a[1,3]}"; (( $#a > 3 )) && text+=" +$(( $#a - 3 ))"
      $h workspace report-metadata $ws --source cards --seq $seq --token "cards=$text" >/dev/null 2>&1
    else
      $h workspace report-metadata $ws --source cards --seq $seq --clear-token cards >/dev/null 2>&1
    fi
  done
  print -rl -- ${(k)by} > $dir/.spaces
}

# `agent prompt` refuses a blocked agent; the answer then stays queued for flush, or for the agent's own next call.
# The answer is claimed by a rename before it is sent, so a flush running beside a slow prompt cannot send it twice.
deliver() {
  local q=$dir/$1.queue c=$dir/$1.queue.$$
  mv $q $c 2>/dev/null || return 1
  if $h agent prompt ${1:h} "$(prompt_of $1 "$(<$c)")" >/dev/null 2>&1; then rm -f $c; return 0; fi
  [[ -e $q ]] || mv $c $q; rm -f $c; return 1
}
flush() { local q; for q in $dir/*/*.queue(N); do deliver ${${q#$dir/}%.queue}; done; return 0 }

# An agent that calls this tool reads the answers that never reached it as a prompt.
pull() {
  local q; pulled=()
  for q in $dir/$own/*.queue(N); do
    print -r -- "answer that did not reach you as a prompt: $(prompt_of $own/${q:t:r} "$(<$q)")"
    pulled+=($(thread $own/${q:t:r})); rm -f $q
  done
}

answer() {
  local k=$1 text=$2 seen=${3:-}
  [[ -e $dir/$k.md ]] || die "no card ${k:t}"
  [[ -n $text ]] || die "empty answer"
  print -r -- $text > $dir/$k.queue; print -r -- $text > $dir/$k.last
  # A card rewritten while the answer was typed stays waiting: its new text was never seen.
  [[ -z $seen || $seen == $(mtime $dir/$k.md) ]] && : > $dir/$k.sent
  log $k answer $text
  deliver $k; sync
}

# clip_image <file>: the image on the clipboard, saved as a PNG. HERDR_CARDS_CLIP names another command for it, which
# gets the file as its argument; the default is the macOS one.
clip_image() {
  if [[ -n ${HERDR_CARDS_CLIP:-} ]]; then ${=HERDR_CARDS_CLIP} $1
  else osascript -e 'set png to (the clipboard as «class PNGf»)' -e "set f to open for access POSIX file \"$1\" with write permission" -e 'write png to f' -e 'close access f'
  fi >/dev/null 2>&1 && [[ -s $1 ]]
}

# The panel is a split beside the chat. It opens with the chat's first card and leaves after the last one.
# Returns 0 only when it opened a panel.
dock() {
  [[ ${HERDR_CARDS_DOCK:-1} == 0 ]] && return 1
  local o=$1 d=$(rd $dir/$1/.dock) new ratio=${HERDR_CARDS_RATIO:-$(rd $dir/.ratio)}
  [[ -n $d ]] && $h pane get $d >/dev/null 2>&1 && return 1
  [[ $ratio == 0.<-> ]] || ratio=0.62
  new=$($h pane split $o --direction right --ratio $ratio --no-focus 2>/dev/null | jq -r '.result.pane.pane_id // empty' 2>/dev/null)
  [[ -n $new ]] || return 1
  print -r -- $new > $dir/$o/.dock
  $h pane run $new "${HERDR_CARDS_DIR:+HERDR_CARDS_DIR=${(q)HERDR_CARDS_DIR} }exec ${(q)self} ui --owner ${(q)o}" >/dev/null 2>&1
}

# A panel resized by hand opens at that width the next time.
save_ratio() {
  local r=$($h pane layout --pane $HERDR_PANE_ID 2>/dev/null | jq -r --arg o $1 --arg me "$HERDR_PANE_ID" '
    .result.layout.panes as $p
    | ([$p[] | select(.pane_id == $o) | .rect.width][0]) as $a | ([$p[] | select(.pane_id == $me) | .rect.width][0]) as $b
    | if $a and $b then ($a * 100 / ($a + $b) | round) else empty end' 2>/dev/null)
  [[ $r == <30-85> ]] && print -r -- "0.$r" > $dir/.ratio
}

# Rows and columns of the chat's panel: its own pane when it is open, otherwise the chat's height and the width dock()
# would give it. Without a layout it is 40 by 80: a command an agent runs has no terminal, so LINES and COLUMNS are 0.
panel_size() {
  local d=$(rd $dir/$own/.dock) ratio=${HERDR_CARDS_RATIO:-$(rd $dir/.ratio)} s
  [[ $ratio == 0.<-> ]] || ratio=0.62
  s=$($h pane layout --pane $own 2>/dev/null | jq -r --arg o $own --arg d "$d" --argjson r $ratio '
    .result.layout.panes as $p | ([$p[] | select(.pane_id == $d)][0].rect) as $k | ([$p[] | select(.pane_id == $o)][0].rect) as $c
    | if $k then "\($k.height) \($k.width)" elif $c then "\($c.height) \($c.width * (1 - $r) | floor)" else empty end' 2>/dev/null)
  print -r -- ${s:-40 80}
}
# tall <text> <columns>: the lines a card with this text takes in the panel, its title included, wrapped as body() does
tall() { print $(( $(print -r -- $1 | fold -s -w $(( $2 - $#M - 1 )) | wc -l) + 2 )) }

# questions <text>: the numbered questions at the start of a line into $nums and $qs, the text before the first into $intro.
# $loose is set when unindented text follows a numbered line: the numbers are then a list inside the text, such as the
# steps of a plan, and not the questions.
questions() {
  local line q=; intro=; nums=(); qs=(); loose=0
  for line in "${(@f)1}"; do
    if [[ $line == (#b)(<->)[.\)][[:space:]]* ]]; then [[ -n $q ]] && qs+=("${q%%$'\n'#}"); q=$line; nums+=($match[1])
    elif [[ -n $q ]]; then q+=$'\n'$line; [[ $line == [^[:space:]]* ]] && loose=1
    else intro+=$line$'\n'
    fi
  done
  [[ -n $q ]] && qs+=("${q%%$'\n'#}")
}

# lint: refuse the card cmd_set is about to file when the user could not take it in at one look: a question with no
# recommendation, more text than the panel shows, a drawing wider than the panel. The panel's own size is the pane's
# less its frame (2 rows, 3 columns), and around the text it draws 10 rows: its head, the list of the chat's cards,
# the card's title, the key line and the answer field.
# A panel squeezed under 10 rows or 30 columns of text is not measured against: no card would pass.
# shortcut: the list is counted as one card and a wide character as one column, so a chat with several cards or a
# drawing with CJK text can still overflow; measure the frame in body() when that bites.
lint() {
  [[ ${#${:-я}} == 1 ]] || local LC_ALL=en_US.UTF-8  # count characters, not bytes
  local line text what words=${HERDR_CARDS_RECOMMEND:-'ecommend|екоменд'}; local -a bad
  local -i n=0 at=0 wide=0 t rows=$(( size[1] - 12 )) cols=$(( size[2] - 3 - $#M - 1 ))
  if (( $#qs && ! loose )); then
    for n in {1..$#qs}; do [[ $qs[n] == *(${~words})* ]] || bad+=("question $nums[n] has no recommendation: name the option you would take and why, in a line with the word \"recommend\" («рекомендую»)"); done
  elif [[ $body != *(${~words})* ]]; then
    bad+=("it has no recommendation: name the option you would take and why, in a line with the word \"recommend\" («рекомендую»)")
  fi
  # A tall card that stays whole shows every numbered line on one screen, and questions() cannot tell a list from
  # questions it does not read: no dot after the number, or a line under one that is not indented. So two lines that
  # start with a number and a dot are refused, and two with a bare number when the second follows the first by one:
  # wrapped prose starts lines with bare numbers too. A number of four digits is a ticket, not a question.
  if (( ! split )) && (( $(tall $body $size[2]) > size[1] / 2 )); then
    local head=; local -a pair; local -i last=-9
    for line in "${(@f)body}"; do
      [[ $line == (#b)([0-9](#c1,3))([.\)](#c0,1))[[:space:]]##[^[:space:]]* ]] || continue
      if [[ -n $match[2] ]]; then
        [[ -n $head ]] && { pair=($head $match[1]$match[2]); break }
        head=$match[1]$match[2]
      else
        (( match[1] == last + 1 )) && { pair=($last $match[1]); break }
        last=$match[1]
      fi
    done
    (( $#pair )) && bad+=("lines \"$pair[1]\" and \"$pair[2]\" start with a number, yet the card cannot be split into one card per question. A question starts a line with a dot after its number (\"1. …\"), a number no other line starts with; every line under it is indented, and its own recommendation is one of them. No other line starts with a number: indent a list, or mark its items with dashes or letters")
  fi
  for n in {1..$(( split ? $#qs : 1 ))}; do
    if (( split )); then text=$intro$qs[n] what="question $nums[n] with the card's opening text"; else text=$body what="its text"; fi
    t=$(( $(tall $text $(( size[2] - 3 ))) - 2 ))
    (( rows >= 10 && t > rows )) && bad+=("$what takes $t rows and the panel shows $rows: keep what this decision needs")
  done
  n=0
  for line in "${(@f)body}"; do
    n+=1
    (( $#line > wide )) && [[ $line == *[─-╿]* || $line == [[:space:]]#\|* ]] && wide=$#line at=$n
  done
  (( cols >= 30 && wide > cols )) && bad+=("the drawing is $wide columns wide at line $at and the panel shows $cols: a drawing that wraps cannot be read")
  (( $#bad )) || return 0
  print -u2 -r -- "herdr-cards: card $id is not filed:"
  print -u2 -r -l -- "  - "${^bad}
  print -u2 -r -- "Fix that and set it again: the user takes a card in at one look, in a panel of $rows rows by $cols columns of text."
  exit 1
}

# write_card <id> <title> <text> [<thread id> <n> <the question's own text>]. A question's card left unchanged keeps
# its state. An answered question keeps its answer while its own text is unchanged, whatever the card's title and
# opening text say now: the agent sets the card again after each answer, and by then the user may have answered the next.
write_card() {
  local k=$own/$1 new=$2$'\n'$3 old=
  if [[ -n ${4:-} ]]; then print -r -- "$4 $5" > $dir/$k.of; else rm -f $dir/$k.of; fi
  print -r -- ${HERDR_WORKSPACE_ID:-} > $dir/$k.ws
  print -r -- $root > $dir/$k.dir
  [[ -n ${4:-} && -e $dir/$k.md ]] && old="$(<$dir/$k.md)"
  if [[ -n $old && $old == $new ]] || { [[ -n $old ]] && ! waits $k && [[ $old == *$'\n'"$6" ]] }; then
    # The answer may still be on its way to the agent, so the user is not asked again; the agent learns why.
    waits $k || print -r -- "question $5 of card $4 keeps the user's answer (\"${$(rd $dir/$k.last)//$'\n'/ }\") and is not shown to them again: its own text is unchanged. To ask it again, set the card with your reply to that answer inside the question."
    return 0
  fi
  print -r -- $new > $dir/$k.md.tmp && mv -f $dir/$k.md.tmp $dir/$k.md
  log $k set $2
}

close_card() {
  mkdir -p $dir/${1:h}/archive
  mv -f $dir/$1.md $dir/${1:h}/archive/$(date +%Y%m%d-%H%M%S)-${1:t}.md
  log $1 done ''
  rm -f $dir/$1.(ws|sent|queue|last|draft|dir|of|told)
}

cmd_set() {
  need_own; local id=${1:-}; valid "$id"; shift
  [[ -t 0 ]] && die "pipe the card text on stdin: herdr-cards set $id 'title' < card.md"
  [[ -e $dir/$own/$id.of ]] && die "$id is one question of card $(thread $own/$id): set that card again with the questions still open"
  local title="${*:-$id}" body="$(cat)" intro k; local -a nums qs ks keep size; local -i n loose split
  [[ -n ${body//[[:space:]]/} ]] || die "empty card text"
  mkdir -p $dir/$own; pull
  # The card's project is the chat's: the primary checkout of the directory its pane runs in, also when the command is
  # run from a worktree or after a cd elsewhere, such as into a scratch folder. Without herdr, the current directory's.
  local at=$($h pane get $own 2>/dev/null | jq -r '.result.pane.cwd // empty' 2>/dev/null) root
  root=${"$(git -C ${at:-$PWD} worktree list --porcelain 2>/dev/null | head -n 1)"#worktree }
  root=${root:-${"$(git worktree list --porcelain 2>/dev/null | head -n 1)"#worktree }}
  root=${root:-$PWD}
  size=(${=$(panel_size)}); questions $body; thread_cards $id
  # One card per question when the card ends in distinct numbered questions and is tall, or is split already: a card
  # must not change its form under an answer that is being typed.
  split=$(( $#qs && ! loose && ${#${(@u)nums}} == $#nums && (${#${ks:#$id}} || ($#qs > 1 && $(tall $body $size[2]) > size[1] / 2)) ))
  [[ ${HERDR_CARDS_LINT:-} == 0 ]] || lint
  if (( split )); then
    for n in {1..$#qs}; do write_card $id.$nums[n] "$title · $nums[n]" "$intro$qs[n]" $id $nums[n] "$qs[n]"; keep+=($id.$nums[n]); done
  else
    write_card $id $title $body; keep=($id)
  fi
  for k in $ks; do (( ${keep[(I)$k]} )) || close_card $own/$k; done  # left from an earlier set
  sync; dock $own
  (( $#keep > 1 )) && print -r -- "each question of card $id is a card of its own: $keep. An answer still comes as [$id] <question> <answer>, done $id closes them all, and to change a question you set $id again."
  print -r -- "card $id saved, $(count waiting $own) of your cards wait for an answer"
}

cmd_done() {
  need_own; local id k; local -a ks; pull
  for id; do
    valid $id; thread_cards $id
    (( $#ks )) || { print -u2 -r -- "no card $id"; continue }
    (( ${pulled[(I)$id]} )) && { print -r -- "card $id stays open: act on the answer above, then close it"; continue }
    for k in $ks; do close_card $own/$k; done
  done
  sync
  print -r -- "$(count keys $own) of your cards open, $(count waiting $own) wait for an answer"
}

cmd_ls() {
  local scope= k st
  if [[ ${1:-} != --all ]]; then need_own; scope=$own; pull; fi
  for k in $(order $scope); do
    if waits $k; then st=waiting; elif [[ -e $dir/$k.queue ]]; then st=undelivered; else st=answered; fi
    print -r -- "${k:t}$T$st$T$(age $dir/$k.md)$T${k:h}$T$(title $k)"
  done
}

cmd_show() {
  need_own; valid "${1:-}"; local -a ks; local k; thread_cards $1
  (( $#ks )) || die "no card $1"
  for k in $ks; do cat $dir/$own/$k.md; done
}

# The end of an agent's turn, run as its harness's hook (in Claude Code, a Stop hook). A card the user answered shows
# them no question until the agent closes it or sets it again, so an agent that ends its turn before that is told,
# once per answer: the text on stderr with exit code 2 is what makes Claude Code go on with the turn.
# Outside herdr it does nothing. The answer stays queued: it may still arrive as a prompt.
cmd_hook() {
  own=${HERDR_CARDS_OWNER:-${HERDR_PANE_ID:-}}
  [[ $own == [A-Za-z0-9:_-]## ]] || return 0
  local k a of; local -a open
  for k in $(keys $own); do
    waits $k && continue
    [[ -e $dir/$k.told && ! $dir/$k.sent -nt $dir/$k.told ]] && continue
    : > $dir/$k.told || continue  # a mark that cannot be written would hold every turn
    a=$(rd $dir/$k.last) of=$(rd $dir/$k.of)
    open+=("  card $(thread $k)${of:+, question ${of##* }}: \"${a//$'\n'/ }\"  (answered $(strftime %H:%M $(mtime $dir/$k.sent)))")
  done
  (( $#open )) || return 0
  print -u2 -r -l -- "herdr-cards: the user answered, and a card they answered shows them no question until you update it. Their answers:" $open \
    "Act on each answer if you have not yet (\`herdr-cards show <id>\` prints the card), then update its card: \`herdr-cards done <id>\` when nothing is open, or \`herdr-cards set <id> \"<title>\" < card.md\` again with what is still open. An answer that asks or instructs instead of deciding leaves its question open: put your result into the card and set it again. An answer listed here may also arrive as the prompt \"[<id>] ...\": it is the same answer."
  exit 2
}

cmd_answer() {
  local ref=${1:-} k; local -a m
  (( $# > 1 )) || die "usage: herdr-cards answer [<pane>/]<id> <text>"; shift
  valid "${ref:t}"
  if [[ $ref == */* ]]; then k=$ref
  else m=($dir/*/$ref.md(N)); (( $#m == 1 )) || die "card '$ref' matches $#m chats, name it as <pane>/<id>"; k=${${m[1]#$dir/}%.md}
  fi
  answer $k "$*"
}
cmd_flush() { flush }
cmd_sync() { sync }

# Bring back the panel of a chat: the calling pane, or the pane named.
cmd_panel() {
  if [[ -n ${1:-} ]]; then own=$1; else need_own; fi
  (( $(count keys $own) )) || die "chat $own has no cards"
  dock $own && print -r -- "panel opened beside $own" || print -r -- "the panel of $own is already open"
}

# The key: the panel of the focused chat. It opens the panel when needed and moves the keyboard into it; pressed
# inside the panel it moves the keyboard back to the chat.
cmd_open() {
  local now=$($h api snapshot 2>/dev/null | jq -r '(.result.snapshot // .result).focused_pane_id // empty' 2>/dev/null) f d
  f=${1:-$now}  # a pane can be named instead; the keyboard then stays where it is
  [[ $f == [A-Za-z0-9:_-]## ]] || return 1
  for d in $dir/*/.dock(N); do
    [[ $(<$d) == $f ]] && { $h pane focus --pane $f --direction left >/dev/null 2>&1; return 0 }
  done
  mkdir -p $dir/$f
  dock $f
  [[ $f == $now ]] && $h pane focus --pane $f --direction right >/dev/null 2>&1
  return 0
}

# The cards of every chat, in a popup.
cmd_board() { exec $h plugin pane open --plugin ${HERDR_PLUGIN_ID:-mn13.cards} --entrypoint cards }

# pane → "space · tab", to name the chat of each card in the list of all chats
labels() {
  local pane text
  typeset -gA lab; lab=()
  $h api snapshot 2>/dev/null | jq -r '(.result.snapshot // .result) as $s
    | ($s.workspaces | map({(.workspace_id): .label}) | add) as $ws
    | ($s.tabs | map({(.tab_id): .label}) | add) as $tabs
    | $s.agents[] | [.pane_id, ($ws[.workspace_id] // .workspace_id) + " · " + ($tabs[.tab_id] // .tab_id)] | join("\u001f")' 2>/dev/null |
    while IFS=$'\x1f' read -r pane text; do lab[$pane]=$text; done
}

body() {
  local width=$(( ${COLUMNS:-80} - $#M - 1 ))
  tail -n +2 $dir/$1.md | fold -s -w $width | sed -E -e "s/^/$M/" -e $'s/\\*\\*([^*]+)\\*\\*/\e[1m\\1\e[0m/g'
  [[ -s $dir/$1.last ]] && print -r -- $'\n'"${D}$(print -r -- "your last answer: $(<$dir/$1.last)" | fold -s -w $width | sed "s/^/$M/")${Z}"
}

# A frame replaces the last one in place, and only when it differs: the screen never blinks.
paint() {
  local f="$COLUMNS $LINES:${(F)@}"
  [[ $f == ${last_frame-} ]] && return 0
  last_frame=$f
  local nl=$'\n' eol=$'\e[K'
  # ESC[3J drops the scrollback, so scrolling up shows the top of this frame and never an older one.
  print -rn -- $'\e[3J\e[H'"${${(F)@}//$nl/$eol$nl}$eol$nl"$'\e[J'
}

# rows <numbered>: one line per card of $shown, into $out
rows() {
  local numbered=$1 i=0 k name mark; out=()
  for k in $shown; do
    i=$(( i + 1 )); name=${k:t}
    if (( numbered )); then mark="$M$i "; name="${lab[${k:h}]:-${k:h}} · ${k:t}"
    elif [[ $k == ${cur-} ]]; then mark="$M${Y}▸${Z}"
    else mark="$M "
    fi
    if replied $k; then  # the agent rewrote the card after your answer
      out+=("$mark ${Y}↻${Z} ${B}$name${Z}  $(title $k)  ${Y}replied $(strftime %H:%M $(mtime $dir/$k.md))${Z}")
    elif waits $k; then out+=("$mark ${Y}?${Z} ${B}$name${Z}  $(title $k)  ${D}$(strftime %H:%M $(mtime $dir/$k.md))${Z}")
    elif [[ -e $dir/$k.queue ]]; then out+=("$mark ${R}!${Z} $name  $(title $k)  ${R}not delivered${Z}")
    else out+=("$mark ${G}→${Z} ${D}$name  $(title $k)  answered $(strftime %H:%M $(mtime $dir/$k.sent))${Z}")
    fi
  done
}

# What the panel shows while its card $cur waits: the chat's cards, then the card in full.
frame_card() {
  seen=$(mtime $dir/$cur.md)
  shown=($all); rows 0
  frame=("$M${B}cards${Z} · $#w waiting" "" $out "" "$M${B}${cur:t}${Z} · $(title $cur)" "" "${(@f)$(body $cur)}" "")
  [[ -n $notice ]] && frame+=("$M${R}$notice${Z}" "")
  frame+=("$M${D}Enter send · Shift+Enter new line · ↑↓ cards · Esc close${Z}" "")
}

sig() { local -a f; f=($dir/$1/*.(md|sent|queue)(N)); print -r -- $COLUMNS $LINES $f $( (( $#f )) && zstat +mtime -- $f ) }

# While an answer is typed the alarm ticks every second. When the chat's cards change it repaints the panel above
# the answer field and leaves the typed text alone. It stays defined: zsh exits on an alarm that has no trap.
TRAPALRM() {
  (( editing )) || return 0
  local s=$(sig $scope)
  [[ $s == $sig0 ]] && return 0
  sig0=$s; flush
  look
  [[ -e $dir/$cur.md ]] || { zle cards-leave; return 0 }  # its card was closed: leave the field, keep the text
  news; [[ -n $jump ]] && zle cards-jump; (( jumped )) && return 0  # a reply came: it opens unless an answer is being typed
  # Always repaint here: after a trap that ran commands zle prints its prompt again, on a new line.
  frame_card
  zle -I; last_frame=; paint "${frame[@]}"
}

# Keyboard: Enter sends, Shift+Enter breaks the line, Esc leaves. Only the kitty keyboard protocol tells Shift+Enter
# from Enter. It also re-encodes Ctrl and Alt chords, so those are bound again to their usual editing widgets.
kbd_on() {
  local c m w
  zmodload zsh/zle; bindkey -e
  cards-leave() { held=$BUFFER; left=1; zle send-break }
  cards-jump() { [[ -z $BUFFER ]] || return 0; jumped=1; zle cards-leave }  # the field is empty: leave it for $jump
  cards-close() { closing=1; zle cards-leave }
  cards-newline() { LBUFFER+=$'\n' }
  cards-clear() { BUFFER= }
  cards-noop() { : }
  # Ctrl+V files the image on the clipboard and puts its path into the answer, for the agent to open.
  cards-image() {
    local f=$dir/img/$(strftime %Y%m%d-%H%M%S $EPOCHSECONDS).png
    mkdir -p $dir/img; rm -f $dir/img/*.png(Nm+30)
    if clip_image $f; then LBUFFER+="${LBUFFER:+ }[image: $f] "; else rm -f $f; zle -M "no image on the clipboard"; fi
  }
  # Up and Down move through the typed text first. At its very start Up goes to the card above, at its very end
  # Down goes to the card below.
  cards-up() {
    if [[ $LBUFFER == *$'\n'* ]]; then zle up-line
    elif (( CURSOR > 0 )); then CURSOR=0
    elif (( ${w[(I)${cur-}]} > 1 )); then nav=-1; zle cards-leave; fi
  }
  cards-down() {
    if [[ $RBUFFER == *$'\n'* ]]; then zle down-line
    elif (( CURSOR < $#BUFFER )); then CURSOR=$#BUFFER
    elif [[ -n ${cur-} ]] && (( ${w[(I)$cur]} > 0 && ${w[(I)$cur]} < $#w )); then nav=1; zle cards-leave; fi
  }
  for w in leave jump close newline clear noop image up down; do zle -N cards-$w; done
  bindkey $'\e[A' cards-up $'\eOA' cards-up $'\e[B' cards-down $'\eOB' cards-down
  KEYTIMEOUT=10
  bindkey $'\e' cards-close $'\e[27u' cards-close $'\e[13;2u' cards-newline $'\e\r' cards-newline '^I' cards-noop
  bindkey $'\e[127;3u' backward-kill-word $'\e[127;5u' backward-kill-word
  for c in {a..z}; do
    for m in 5 3 4 6 7; do  # Ctrl, Alt, then the shifted and combined chords, which do nothing here
      w=cards-noop
      [[ $m == 5 ]] && w=${"$(bindkey -M emacs -- "^${(U)c}")"##* }
      [[ $m == 3 ]] && w=${"$(bindkey -M emacs -- "\e$c")"##* }
      [[ -z $w || $w == undefined-key ]] && w=cards-noop
      bindkey $'\e['$(( #c ))";${m}u" $w
    done
  done
  # Chords that would search history, complete, clear the screen or abort the edit have no use in the field.
  for c in g i l o q r s x z; do bindkey $'\e['$(( #c ))';5u' cards-noop; done
  bindkey $'\e[99;5u' cards-clear  # Ctrl+C empties the field
  bindkey '^V' cards-image $'\e[118;5u' cards-image $'\e[1084;5u' cards-image  # Ctrl+V, also on the Russian layout
  print -n $'\e[>1u'
}
kbd_off() { print -n $'\e[<u' }

# After an Esc byte: true when it was the Esc key itself, in either encoding, and not the start of another key.
lone_esc() { local c seq=; while read -s -k 1 -t 0.05 c; do seq+=$c; [[ $c == [A-Za-z~] ]] && break; done; [[ -z $seq || $seq == '[27u' ]] }

# field <prompt>: edit $ans. 0 on Enter; 1 when Esc left it ($closing), the alarm left it ($left), or it was cancelled.
field() {
  local rc=9; left=0; closing=0; nav=0; jumped=0
  # send-break raises an interrupt; the always block keeps it from ending the program
  { vared -p $1 ans; rc=$? } always { TRY_BLOCK_ERROR=0; TRY_BLOCK_INTERRUPT=0 }
  (( left )) && ans=$held
  ans=${${ans##[[:space:]]#}%%[[:space:]]#}
  return $(( rc != 0 ))
}

# The panel of one chat. The answer field is always there, so typing needs no key first.
panel() {
  local scope=$1 cur= seen= notice= sig0= key jump=; local -a w; local -A heard; local -i idle=0 i
  trap '' INT
  # A resize leaves stale lines behind. The next alarm tick draws the whole panel again, after zle has done its own
  # redraw for the new size.
  TRAPWINCH() { save_ratio $scope; last_frame=; sig0= }
  # Each card keeps its own unsent answer, also across a closed panel.
  stash() { [[ -e $dir/$cur.md ]] || return 0; if [[ -n $ans ]]; then print -r -- $ans > $dir/$cur.draft; else rm -f $dir/$cur.draft; fi }
  bye() { [[ -n $1 && -d $dir/$scope ]] && print -r -- $1 > $dir/$scope/.draft; return 0 }
  # look: the chat's cards into $all and the waiting ones into $w, the cards the agent replied to in front
  look() { local -a o; w=($(front $(waiting $scope))); o=($(order $scope)); all=($w ${o:|w}) }
  # news: $jump is the card in front when a reply came since the last look, unless the open card is itself a reply
  news() {
    local k m; jump=
    for k in $w; do
      replied $k || break
      m=$(mtime $dir/$k.md); [[ ${heard[$k]-} == $m ]] || { heard[$k]=$m; jump=$w[1] }
    done
    if [[ $jump == $cur ]] || replied $cur; then jump=; fi
  }
  ans=$(rd $dir/$scope/.draft); rm -f $dir/$scope/.draft
  print -n $'\e[2J'
  while :; do
    flush
    look
    if (( ! $#w )); then
      # Nothing to answer. The panel leaves about 30 s after the chat's last card is closed.
      if (( $#all )); then idle=0; elif (( ++idle > 30 )); then return 0; fi
      cur=; shown=($all); rows 0
      frame=("$M${B}cards${Z} · 0 waiting" "" $out)
      (( $#all )) || frame+=("${M}no cards")
      [[ -n $ans ]] && frame+=("" "$M${D}kept for the next card: $ans${Z}")
      paint "${frame[@]}"
      key=; read -s -k 1 -t 1 key
      if [[ $key == $'\e' ]] && lone_esc; then bye $ans; return 0; fi
      continue
    fi
    idle=0
    news; [[ -n $jump && -z $ans ]] && { cur=$jump; ans=$(rd $dir/$cur.draft) }  # a reply came while no answer was typed
    if (( ! ${w[(I)$cur]} )); then cur=$w[1]; [[ -n $ans ]] || ans=$(rd $dir/$cur.draft); fi
    last_frame=; frame_card; paint "${frame[@]}"
    sig0=$(sig $scope); editing=1; TMOUT=1
    field "${M}answer > "; key=$?
    TMOUT=0; editing=0
    if (( closing )); then stash; return 0; fi
    if (( nav || jumped )); then
      stash; i=$(( ${w[(I)$cur]} + nav ))
      if (( jumped )); then cur=$jump; elif (( i >= 1 && i <= $#w )); then cur=$w[i]; fi
      ans=$(rd $dir/$cur.draft); notice=; continue
    fi
    if (( left )); then
      [[ -n $ans ]] && notice="${cur:t} was closed before your answer was sent; the text stays in the field"
      continue
    fi
    (( key )) && continue
    if [[ -z $ans ]]; then stash; i=${w[(I)$cur]}; cur=${w[i % $#w + 1]:-}; ans=$(rd $dir/$cur.draft); notice=; continue; fi
    if [[ -e $dir/$cur.md ]]; then
      answer $cur $ans $seen; rm -f $dir/$cur.draft; ans=; notice=
      # Every card of this chat is answered: the keyboard goes back to the chat.
      w=($(waiting $scope)); (( $#w )) || $h agent focus $scope >/dev/null 2>&1
    else
      notice="${cur:t} was closed before your answer was sent; the text stays in the field"
    fi
  done
}

view() {
  local k=$1 seen; local -a w
  ans=
  while [[ -n $k && -e $dir/$k.md ]]; do
    seen=$(mtime $dir/$k.md)
    print -n $'\e[H\e[2J'
    print; print -r -- "$M${B}${lab[${k:h}]:-${k:h}} · ${k:t}${Z} · $(title $k)  ${D}$(strftime %H:%M $(mtime $dir/$k.md))${Z}"; print
    body $k
    print; print -r -- "$M${D}Enter send · Shift+Enter new line · Esc back · /g go to the agent${Z}"; print
    field "${M}answer > " || return 0
    case $ans in
      '') return 0 ;;
      /g) $h agent focus ${k:h} >/dev/null 2>&1; exit 0 ;;
    esac
    answer $k $ans $seen; ans=
    w=($(front $(waiting))); k=${w[1]:-}
  done
}

# The cards of every chat, in the popup.
board() {
  local key cur=
  print -n $'\e[2J'
  while :; do
    flush; labels
    all=($(order)); shown=(${all[1,9]}); rows 1  # shortcut: digits reach the first 9 cards, add paging if more pile up
    frame=("" "$M${B}cards${Z} · $(count waiting) waiting" "" $out)
    (( $#all )) || frame+=("${M}no cards")
    (( $#all > $#shown )) && frame+=("$M${D}+$(( $#all - $#shown )) more${Z}")
    frame+=("" "$M${D}digit answer · q close${Z}")
    paint "${frame[@]}"
    read -s -k 1 -t 2 key || continue
    case $key in
      q) return 0 ;;
      $'\e') lone_esc && return 0 ;;
      [1-9]) (( key <= $#shown )) && { view $shown[key]; last_frame=; print -n $'\e[2J' } ;;
    esac
  done
}

cmd_ui() {
  [[ -t 0 ]] || die "the cards screen needs a terminal"
  kbd_on
  { if [[ ${1:-} == --owner ]]; then panel ${2:?}; else board; fi } always { kbd_off }
}

case ${1:-} in
  set|done|ls|show|answer|ui|flush|sync|open|board|panel|hook) cmd=$1; shift; cmd_$cmd "$@" ;;
  *) print -r -- "usage: herdr-cards set <id> [title] < text | done <id>... | ls [--all] | show <id> | answer [<pane>/]<id> <text> | panel [<pane>] | open | board | ui [--owner <pane>] | hook"; exit 2 ;;
esac
