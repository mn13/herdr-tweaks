#!/bin/zsh
# Self-check of the one-card-per-question split in cards.zsh, against a stub herdr and a scratch state folder.
# Run as: zsh test.zsh [<cards.zsh>]
setopt err_return
C=${1:-${0:A:h}/cards.zsh}
T=$(mktemp -d); trap "rm -rf $T" EXIT
export HERDR_CARDS_DIR=$T/cards HERDR_CARDS_DOCK=0 HERDR_CARDS_OWNER=t:1 HERDR_BIN_PATH=$T/herdr STUB_LOG=$T/log HERDR_WORKSPACE_ID=
# The stub logs every call and gives the chat a pane of STUB_H rows by STUB_W columns. STUB_NO_LAYOUT and STUB_FAIL
# make the layout and the prompt fail.
cat > $HERDR_BIN_PATH <<'EOF'
#!/bin/zsh
print -r -- "$*" >> $STUB_LOG
case "$1 $2" in
  "pane layout") [[ -n ${STUB_NO_LAYOUT:-} ]] && exit 1
    print -r -- '{"result":{"layout":{"panes":[{"pane_id":"t:1","rect":{"height":'${STUB_H:-40}',"width":'${STUB_W:-130}'}}]}}}' ;;
  "agent prompt") [[ -n ${STUB_FAIL:-} ]] && exit 1; [[ -n ${STUB_SLOW:-} ]] && sleep $STUB_SLOW ;;
  "pane get") [[ -n ${STUB_CWD:-} ]] && print -r -- '{"result":{"pane":{"cwd":"'$STUB_CWD'"}}}' ;;
esac
exit 0
EOF
chmod +x $HERDR_BIN_PATH
D=$HERDR_CARDS_DIR/t:1
fail() { print -r -- "FAIL: $*"; exit 1 }
ok() { print -r -- "ok   $*" }
long=$(for i in {1..12}; do print "Context line $i that explains what was done and why a decision is needed."; done)
q() { print "$1. Question $1: pick one?"; print "   - a / b"; print "   - Recommend: a."; print }

# 1: tall card with 3 questions -> 3 question cards, no whole card
{ print -r -- $long; print; q 1; q 2; q 3 } | zsh $C set 412 "412 · topic" >/dev/null
[[ -e $D/412.1.md && -e $D/412.2.md && -e $D/412.3.md && ! -e $D/412.md ]] || fail "split into 412.1-3"
[[ $(<$D/412.2.of) == "412 2" ]] || fail ".of of 412.2"
[[ $(head -1 $D/412.2.md) == "412 · topic · 2" ]] || fail "title of 412.2"
grep -q "Context line 12" $D/412.3.md && grep -q "^2\. Question 2" $D/412.2.md && ! grep -q "Question 3" $D/412.2.md || fail "part text"
ok "tall card with 3 questions is split"

# 2: answer to a question card goes out as [412] 2 ...
zsh $C answer t:1/412.2 "да" >/dev/null
grep -qx "agent prompt t:1 \[412\] 2 да" $STUB_LOG || fail "prompt for 412.2: $(grep prompt $STUB_LOG)"
ok "answer arrives as [412] 2 да"

# 3: ls / show; re-set with questions 2 and 3 only -> 412.1 closed, 412.2 waits again only if changed
sleep 1
zsh $C ls | grep -q "^412.2	answered" || fail "412.2 answered in ls"
zsh $C show 412 | grep -q "Question 3" || fail "show 412 shows the parts"
{ print -r -- $long; print; q 2; q 3 } | zsh $C set 412 "412 · topic" >$T/out
[[ ! -e $D/412.1.md && -e $D/412.2.md && -e $D/412.3.md ]] || fail "412.1 closed on re-set"
zsh $C ls | grep -q "^412.2	answered" || fail "unchanged 412.2 stays answered"
grep -q 'question 2 of card 412 keeps the user.s answer ("да")' $T/out && ! grep -q "question 3 of card" $T/out || fail "set says which unchanged question stays answered: $(<$T/out)"
ok "re-set drops gone questions and keeps an unchanged answered one"

# 3b: an agent sets its card again after each answer, with the decision written into the opening text. The user has
# answered the next question by then: it keeps its answer, a waiting question takes the new text, and a question
# whose own text changed is asked again.
{ print -r -- $long; print; q 1; q 2; q 3 } | zsh $C set 420 "420 · topic" >/dev/null
zsh $C answer t:1/420.1 "a" >/dev/null; zsh $C answer t:1/420.2 "b" >/dev/null
sleep 1
{ print "Decided (1 a)."; print -r -- $long | sed 1d; print; q 2; q 3 } | zsh $C set 420 "420 · after the first answer" >$T/out
zsh $C ls | grep -q "^420.2	answered" || fail "420.2 keeps its answer under a new opening text: $(zsh $C ls)"
grep -q 'question 2 of card 420 keeps the user.s answer ("b")' $T/out || fail "set says that question 2 keeps its answer: $(<$T/out)"
zsh $C ls | grep -q "^420.3	waiting" && grep -q "Decided (1 a)" $D/420.3.md || fail "the waiting 420.3 takes the new opening text"
{ print "Decided (1 a)."; print -r -- $long | sed 1d; print; print "2. Question 2, asked again: pick one?"; print "   - a / b"; print "   - Recommend: a."; print; q 3 } | zsh $C set 420 "420 · after the first answer" >/dev/null
zsh $C ls | grep -q "^420.2	waiting" || fail "a question whose own text changed is asked again: $(zsh $C ls)"
zsh $C done 420 >/dev/null
ok "an answered question keeps its answer when only the card's opening text changes"

# 4: short card with 3 questions -> one card
{ print "Short context."; print; q 1; q 2; q 3 } | zsh $C set 413 "413 · topic" >/dev/null
[[ -e $D/413.md && ! -e $D/413.1.md && ! -e $D/413.of ]] || fail "short card stays whole"
ok "short card with 3 questions stays one card"

# 5: a card that is split stays split when it is set again short, down to its last question, and keeps a typed draft
print "typed for question 3" > $D/412.3.draft
{ print "Short context."; print; q 2; q 3 } | zsh $C set 412 "412 · topic" >/dev/null
[[ ! -e $D/412.md && -e $D/412.2.md && -e $D/412.3.md && -e $D/412.3.draft ]] || fail "split card stays split"
{ print "Short context."; print; q 3 } | zsh $C set 412 "412 · topic" >/dev/null
[[ ! -e $D/412.md && ! -e $D/412.2.md && -e $D/412.3.md ]] || fail "last question stays a question card"
zsh $C answer t:1/412.3 "нет" >/dev/null
grep -qx "agent prompt t:1 \[412\] 3 нет" $STUB_LOG || fail "prompt for the last question: $(grep prompt $STUB_LOG | tail -1)"
ok "split card stays split when set again short"

# 6: one question of a split card is changed through its card
print "3. Reworded?" | zsh $C set 412.3 "x" >/dev/null 2>&1 && fail "set 412.3 must be refused"
[[ $(<$D/412.3.of) == "412 3" ]] || fail "412.3 still belongs to 412"
ok "set of a question card is refused"

# 7: tall card with 1 question or with lettered options, short card with numbered steps before more text -> one card
{ print -r -- $long; print; q 1 } | STUB_H=60 zsh $C set 500 "500" >/dev/null
{ print -r -- $long; print; print "Open a ticket?"; print "  а) нет"; print "  б) да"; print "  Рекомендую: б." } | STUB_H=60 zsh $C set 5275-1 "5275" >/dev/null
{ print "Context."; print; print "1. Step one of the plan"; print "   in two lines"; print "2. Step two"; print "Do you approve the plan? Recommend: yes." } | STUB_H=60 zsh $C set 414 "414 · plan" >/dev/null
[[ -e $D/500.md && ! -e $D/500.1.md && -e $D/5275-1.md ]] || fail "single-question cards stay whole"
[[ -e $D/414.md && ! -e $D/414.1.md ]] || fail "numbered steps of a plan are not questions"
ok "tall card with one question, or short one with a numbered plan, stays one card"

# 8: a narrow panel splits what a wide one does not; with no layout from herdr a short card stays whole
{ print "Context."; print; q 1; q 2; q 3 } | HERDR_CARDS_LINT=0 STUB_H=20 STUB_W=40 zsh $C set 600 "600" >/dev/null
[[ -e $D/600.1.md ]] || fail "narrow, short panel splits"
{ print "Context."; print; q 1; q 2 } | STUB_NO_LAYOUT=1 zsh $C set 601 "601" >/dev/null 2>&1
[[ -e $D/601.md && ! -e $D/601.1.md ]] || fail "no layout: a short card stays whole"
ok "panel size decides"

# 9: done 412 closes every card of the thread, and only them
{ print -r -- $long; print; q 1; q 2 } | zsh $C set 412 "412" >/dev/null
zsh $C done 412 >/dev/null
[[ ! -e $D/412.1.md && ! -e $D/412.2.md && ! -e $D/412.3.md && ! -e $D/412.md && -e $D/500.md && -e $D/5275-1.md ]] || fail "done 412"
ok "done 412 closes all its question cards"

# 10: the sidebar token names the thread once
{ print -r -- $long; print; q 1; q 2 } | HERDR_WORKSPACE_ID=w9 zsh $C set 700 "700" >/dev/null
grep "report-metadata w9" $STUB_LOG | tail -1 | grep -q "cards=? 700$" || fail "token: $(grep 'report-metadata w9' $STUB_LOG | tail -1)"
ok "sidebar lists the thread once"

# 11: an answer that could not be delivered reaches the agent on its next call, in the same form
STUB_FAIL=1 zsh $C answer t:1/700.2 "нет" >/dev/null
zsh $C ls | grep -qx "answer that did not reach you as a prompt: \[700\] 2 нет" || fail "pulled answer: $(zsh $C ls | head -1)"
ok "undelivered answer is pulled as [700] 2 нет"

# 12: a card the user could not take in at one look is refused whole, and says why. The panel here shows 28 rows by 43 columns.
bare() { print "$1. Question $1: pick one?"; print "   - a / b"; print }
{ print "Context."; print; q 1; bare 2 } | zsh $C set 800 "800" >$T/out 2>&1 && fail "a question with no recommendation must be refused"
grep -q "question 2 has no recommendation" $T/out && ! grep -q "question 1" $T/out || fail "reason: $(<$T/out)"
[[ ! -e $D/800.md && ! -e $D/800.1.md ]] || fail "a refused card is not filed"
{ print "Do we ship?"; print "  a) yes  b) no" } | zsh $C set 800 "800" >/dev/null 2>&1 && fail "a card with no recommendation must be refused"
{ print "Context."; print; q 1 } | zsh $C set 800 "800" >/dev/null || fail "a good card is filed"
{ for i in {1..30}; do print "Line $i."; done; q 1 } | zsh $C set 800 "800" >$T/out 2>&1 && fail "a card longer than the panel must be refused"
grep -q "its text takes 33 rows and the panel shows 28" $T/out || fail "reason: $(<$T/out)"
grep -q "Context" $D/800.md || fail "a refused set leaves the card that was there"
{ print "Context."; print "  ┌──────────────────────────────────────────────┐"; print "  │ box │"; q 1 } | zsh $C set 801 "801" >$T/out 2>&1 && fail "a drawing wider than the panel must be refused"
grep -q "the drawing is 50 columns wide at line 2 and the panel shows 43" $T/out || fail "reason: $(<$T/out)"
{ print "A sentence of plain words that runs past the panel edge and simply wraps there."; print "  ┌─────┐"; q 1 } | zsh $C set 801 "801" >/dev/null || fail "long prose and a narrow drawing are fine"
{ print -r -- $long; print; bare 1; bare 2 } | HERDR_CARDS_LINT=0 zsh $C set 802 "802" >/dev/null || fail "the check can be turned off"
{ print -r -- $long; for i in {1..8}; do print "More context $i."; done; q 1; q 2 } | zsh $C set 803 "803" >$T/out 2>&1 && fail "a question card longer than the panel must be refused"
grep -q "question 1 with the card's opening text takes" $T/out || fail "reason: $(<$T/out)"
{ print -r -- $long; print; q 1 } | STUB_H=14 STUB_W=60 zsh $C set 804 "804" >/dev/null || fail "a squeezed panel is not measured against"
ok "a card that does not fit the panel or recommends nothing is refused"

# 12b: a tall card that stays whole is refused when it holds a numbered list: questions written with no dot, or with a
# line under them that is not indented, would all share one screen. An indented list and numbers in prose are fine.
mid=$(for i in {1..17}; do print "Context line $i."; done)
{ print -r -- $mid; print "1 Approve?  a yes  b no"; print "2 Limits?  a these  b softer"; print "Recommend: 1a 2a" } | zsh $C set 810 "810" >$T/out 2>&1 && fail "questions numbered with no dot must be refused"
grep -q 'lines "1" and "2" start with a number' $T/out || fail "reason: $(<$T/out)"
{ print -r -- $mid; print "7. Ship?"; print "   a) yes"; print "9. File a bug?"; print "   a) yes"; print "Recommend 7 a, 9 a." } | zsh $C set 810 "810" >$T/out 2>&1 && fail "questions with a line under them that is not indented must be refused"
grep -q 'lines "7." and "9." start with a number' $T/out && [[ ! -e $D/810.md ]] || fail "reason: $(<$T/out)"
{ print -r -- $mid; print "7. Ship?"; print "   a) yes"; print "   Recommend a."; print "9. File a bug?"; print "   Recommend a." } | zsh $C set 810 "810" >/dev/null || fail "the same questions written the way the refusal says are filed"
[[ -e $D/810.7.md && -e $D/810.9.md ]] || fail "and split into 810.7 and 810.9"
{ print -r -- $mid; print " 1 T-1 a ticket"; print " 2 T-2 another"; print "Recommend 1."; print "Which numbers?" } | zsh $C set 811 "811" >/dev/null || fail "an indented list to pick from is filed"
{ print -r -- $mid; print "12 charts count events,"; print "21 December against the 23rd."; print "6544 (P1). A ticket."; print "6545 (P2). Its neighbour."; q 1 } | zsh $C set 812 "812" >/dev/null || fail "numbers in prose and ticket numbers are not a list"
{ print "Context."; print "1 Approve?"; print "2 Limits?"; print "Recommend: 1a 2a" } | zsh $C set 813 "813" >/dev/null || fail "a short card stays as it was"
ok "a tall card with a numbered list it cannot split is refused"

# A slow prompt (the agent is busy) while another process flushes the queue: the answer goes out once.
{ print "Context."; print; q 1 } | zsh $C set 900 "900" >/dev/null
: > $STUB_LOG
STUB_SLOW=2 zsh $C answer t:1/900 "a" >/dev/null & sleep 0.5; STUB_SLOW=2 zsh $C flush >/dev/null; wait
(( $(grep -c "agent prompt t:1 \[900\]" $STUB_LOG) == 1 )) || fail "answer delivered $(grep -c 'agent prompt t:1 \[900\]' $STUB_LOG) times"
[[ ! -e $D/900.queue ]] || fail "a delivered answer leaves no queue"
ok "an answer in flight is not sent again by a flush"

# 14: a card belongs to the project of its chat, also when it is filed from another folder, such as a scratch one
mkdir -p $T/repo $T/scratch; git -C $T/repo init -q
( cd $T/scratch && { print "Context."; print; q 1 } | STUB_CWD=$T/repo zsh $C set 950 "950" >/dev/null ) || fail "filed from a scratch folder"
[[ $(<$D/950.dir) == ${T:A}/repo ]] || fail "project of a card filed from a scratch folder: $(<$D/950.dir)"
( cd $T/scratch && { print "Context."; print; q 1 } | zsh $C set 951 "951" >/dev/null ) || fail "filed with no pane directory"
[[ $(<$D/951.dir) == ${T:A}/scratch || $(<$D/951.dir) == $T/scratch ]] || fail "with no pane directory the current one stands: $(<$D/951.dir)"
ok "a card belongs to the project of its chat, wherever it is filed from"

# 15: the end-of-turn hook holds the turn, once per answer, while a card the user answered is neither closed nor set again
rc=0; zsh $C hook 2>$T/err || rc=$?
(( rc == 2 )) || fail "answered cards hold the turn: exit $rc, $(<$T/err)"
grep -q '^  card 700, question 2: "нет"  (answered [0-9][0-9]:[0-9][0-9])$' $T/err && grep -q '^  card 900: "a"  (answered' $T/err || fail "the hook names each answer: $(<$T/err)"
grep -q "card 95[01]" $T/err && fail "a waiting card is not named: $(<$T/err)"
zsh $C hook 2>$T/err || fail "an answer holds the turn once: $(<$T/err)"
[[ ! -s $T/err ]] || fail "the second run is silent: $(<$T/err)"
{ print "Context."; print; print "1. Reworded: pick one?"; print "   Recommend: a." } | zsh $C set 900 "900" >/dev/null
zsh $C hook 2>$T/err || fail "a card set again waits and holds no turn: $(<$T/err)"
sleep 1
zsh $C answer t:1/900 $'объясни\nподробнее' >/dev/null
rc=0; zsh $C hook 2>$T/err || rc=$?
(( rc == 2 )) && grep -q '^  card 900: "объясни подробнее"  (answered' $T/err || fail "a new answer holds the turn again: exit $rc, $(<$T/err)"
zsh $C answer t:1/950 "x" >/dev/null
chmod u-w $D
zsh $C hook 2>/dev/null || { chmod u+w $D; fail "a mark that cannot be written holds no turn" }
chmod u+w $D
rc=0; zsh $C hook 2>$T/err || rc=$?
(( rc == 2 )) && grep -q '^  card 950: "x"  (answered' $T/err || fail "the answer is told once its mark can be written: exit $rc, $(<$T/err)"
zsh $C done 900 >/dev/null
[[ ! -e $D/900.told ]] || fail "done drops the mark of a told answer"
HERDR_CARDS_OWNER= HERDR_PANE_ID= zsh $C hook 2>$T/err || fail "outside herdr the hook holds no turn"
[[ ! -s $T/err ]] || fail "outside herdr the hook is silent: $(<$T/err)"
ok "the end-of-turn hook holds the turn once per answer"

# 16: Ctrl+V in the answer field files the image on the clipboard and puts its path into the answer. The panel runs in
# a pseudo-terminal and is typed into; the clipboard is a stub.
zmodload zsh/zpty
print -r -- '#!/bin/zsh
[[ -n $STUB_NO_IMAGE ]] && exit 1; print -n PNGDATA > $1' > $T/clip; chmod +x $T/clip
# pump <seconds> [<text>]: read the panel's output for that long, or until the stub's log holds the text. The panel
# waits for its output to be read before it changes the terminal mode, so the output is read all the time.
pump() { local c; repeat $(( $1 * 10 )); do while zpty -r -t panel c 2>/dev/null; do :; done; [[ -n ${2:-} ]] && grep -qF -- $2 $STUB_LOG && return 0; sleep 0.1; done; return 0 }
# type_answer <card> <key> <text>: file the card for chat t:2, open that chat's panel, press the key, type the text, send
type_answer() {
  { print "Context."; print; q 1 } | HERDR_CARDS_OWNER=t:2 zsh $C set $1 "$1" >/dev/null
  zpty panel "stty rows 40 cols 100; TERM=xterm-256color HERDR_CARDS_CLIP=$T/clip exec zsh $C ui --owner t:2"
  pump 2; zpty -w -n panel $2; pump 1; zpty -w -n panel $3$'\r'; pump 10 "prompt t:2 [$1]"; zpty -d panel
}
type_answer 970 $'\e[118;5u' "see this"
img=($HERDR_CARDS_DIR/img/*.png(N))
(( $#img == 1 )) && [[ $(<$img[1]) == PNGDATA ]] || fail "the clipboard image is filed: $img"
grep -qxF "agent prompt t:2 [970] [image: $img[1]] see this" $STUB_LOG || fail "the answer carries the image path: $(grep 'prompt t:2' $STUB_LOG)"
export STUB_NO_IMAGE=1; type_answer 971 $'\x16' "no picture"; unset STUB_NO_IMAGE
img=($HERDR_CARDS_DIR/img/*.png(N))
(( $#img == 1 )) && grep -qxF "agent prompt t:2 [971] no picture" $STUB_LOG || fail "with no image on the clipboard the answer goes out as typed: $(grep 'prompt t:2' $STUB_LOG | tail -1)"
ok "Ctrl+V files the clipboard image and puts its path into the answer"

# 17: a reply the agent sets on a card answered before opens in the panel while the answer field is empty, and comes
# next while an answer is typed. ls keeps the oldest card first: the waiting list reads that order.
reply_setup() {  # <chat> <A> <B>: B waits and A is answered; then the chat's panel opens, on B
  { print "Context."; print; q 1 } | HERDR_CARDS_OWNER=$1 zsh $C set $2 "$2" >/dev/null; sleep 1
  { print "Context."; print; q 1 } | HERDR_CARDS_OWNER=$1 zsh $C set $3 "$3" >/dev/null
  zsh $C answer $1/$2 "what does a mean?" >/dev/null; sleep 1
  zpty panel "stty rows 40 cols 100; TERM=xterm-256color exec zsh $C ui --owner $1"; pump 2
}
reply() { { print "Context. a means the first way."; print; q 1 } | HERDR_CARDS_OWNER=$1 zsh $C set $2 "$2" >/dev/null }
reply_setup t:3 980 981
reply t:3 980; pump 3
[[ $(HERDR_CARDS_OWNER=t:3 zsh $C ls | head -1 | cut -f1) == 981 ]] || fail "ls keeps the oldest card first: $(HERDR_CARDS_OWNER=t:3 zsh $C ls)"
zpty -w -n panel $'okay17\r'; pump 10 okay17; zpty -d panel
grep -qxF "agent prompt t:3 [980] okay17" $STUB_LOG || fail "the reply opens while the field is empty: $(grep 'prompt t:3' $STUB_LOG)"
reply_setup t:4 982 983
zpty -w -n panel typed17; pump 1
reply t:4 982; pump 3
zpty -w -n panel $'\r'; pump 10 typed17
zpty -w -n panel $'next17\r'; pump 10 next17; zpty -d panel
grep -qxF "agent prompt t:4 [983] typed17" $STUB_LOG && grep -qxF "agent prompt t:4 [982] next17" $STUB_LOG || fail "a typed answer stays with its card and the reply comes next: $(grep 'prompt t:4' $STUB_LOG)"
ok "a reply opens in the panel, or comes next while an answer is typed"

# 17b: with several replies waiting, the panel opens the earliest reply, before a card that has waited longer unanswered
for k in 990 991 992; do { print "Context."; print; q 1 } | HERDR_CARDS_OWNER=t:5 zsh $C set $k "$k" >/dev/null; done
zsh $C answer t:5/990 "why?" >/dev/null; zsh $C answer t:5/991 "how?" >/dev/null; sleep 1
reply t:5 990; sleep 1; reply t:5 991
zpty panel "stty rows 40 cols 100; TERM=xterm-256color exec zsh $C ui --owner t:5"; pump 2
zpty -w -n panel $'first17\r'; pump 10 first17; zpty -d panel
grep -qxF "agent prompt t:5 [990] first17" $STUB_LOG || fail "the earliest reply opens first: $(grep 'prompt t:5' $STUB_LOG)"
ok "the earliest reply opens first"
