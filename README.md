# herdr-tweaks

Small [herdr](https://herdr.dev) add-ons for running a fleet of coding agents: managers that hand work to workers, each in its own space.

| Piece | What it does |
| --- | --- |
| [`first-tab-mgr`](first-tab-mgr) | A new space asks for its first tab's name, prefilled with `mgr`. Spaces created over the API without focus get `mgr` silently. |
| [`waiting-list`](waiting-list) | Keeps a `★ waiting` space at the top of the spaces sidebar that lists every chat with question cards you have not answered. Needs `cards`. |
| [`cards`](cards) | Agents file their questions for you as cards, one per thread. A panel beside the agent's chat shows them and takes your answers, and each space lists its waiting cards in the sidebar. |
| [`fleet-role`](fleet-role) | Agent hook that tags each pane as a manager (`★ mgr`) or a worker (`↳ wkr`) in the agents sidebar. `waiting-list` marks managers with the same star. |

Requires herdr 0.9.4 or newer, `jq`, `bash`, `zsh` (the first-tab prompt), and `perl` + `nc` (moving the waiting space to the top).

## Install

```sh
herdr plugin install mn13/herdr-tweaks/first-tab-mgr
herdr plugin install mn13/herdr-tweaks/waiting-list
herdr plugin install mn13/herdr-tweaks/cards
```

Merge [`config.example.toml`](config.example.toml) into `~/.config/herdr/config.toml` and run `herdr server reload-config`.

`waiting-list` creates its space from a startup hook, so it appears on the next herdr server start. To create it now, run its `ensure` step once:

```sh
cd "$(herdr plugin list | jq -r '.result.plugins[] | select(.plugin_id == "mn13.waiting-list") | .plugin_root')"
bash waiting.sh ensure
```

### fleet-role hook

The hook uses the Claude Code hooks format.

1. Copy [`fleet-role/herdr-fleet-role.sh`](fleet-role/herdr-fleet-role.sh) to `~/.claude/hooks/`.
2. Add the entries from [`fleet-role/settings.json`](fleet-role/settings.json) to `~/.claude/settings.json`.

A session is a **worker** when its working directory holds a `.fleet-brief.md`, and a **manager** when it runs `herdr agent prompt|rename|start` from anywhere else. A new or cleared session drops both tags.

## How `waiting-list` works

- A chat is listed while it holds a card you have not answered; `herdr-cards ls --all` is where the list comes from. An agent that is done or blocked with no card for you is not listed.
- The waiting chats are written as workspace metadata tokens `$w1`..`$w5` on the `★ waiting` space. The spaces sidebar renders them as rows, and a row with no value disappears, so other spaces look unchanged.
- Each row reads the number of unanswered cards (`2×`), `★` for a manager, then the space and tab name. The chat whose card has waited longest comes first. A sixth chat and beyond fold into `+N more`.
- The list refreshes every 2 s from the space's own pane, and on `pane.agent_status_changed` and `pane.closed`.
- Clicking the space opens the full numbered list; press a digit to jump to that chat.
- The space is a real space: closing it lasts until the next server start, when the startup hook brings it back. To remove it for good, uninstall the plugin, drop the `[ui.sidebar.spaces]` block, and close the space.

## How `cards` works

Put `cards.zsh` on your `PATH` as `herdr-cards` (`ln -s <plugin root>/cards.zsh ~/.local/bin/herdr-cards`); agents call it from their own pane.

- An agent files one card per thread (a ticket, a worker): `herdr-cards set <id> "<title>" < card.md`. `herdr-cards done <id>` closes it, `herdr-cards ls` lists the open ones.
- Cards belong to the chat that filed them, which is the agent's pane. `ls`, `done` and `show` reach only the caller's cards, so two chats can use the same id and neither sees the other's questions.
- With its first card a panel opens beside the chat, a split on the right, and stays out of the keyboard's way. It lists that chat's cards and shows the first waiting one in full, with the answer field under it.
- To answer, click the panel, type and press Enter. The agent receives the prompt `[<id>] <answer>` and the next waiting card opens. Shift+Enter breaks the line, Ctrl+C empties the field. After the last answer the keyboard goes back to the chat.
- Ctrl+V in the answer field takes the image on the clipboard, such as a screenshot: it is saved under `img/` in the cards folder and your answer carries its path as `[image: <path>]`, which the agent opens. Images are kept for 30 days. The clipboard is read the macOS way; `HERDR_CARDS_CLIP` names another command, which gets the file to write as its argument.
- Up and Down move between the waiting cards: Up at the very start of the field goes to the card above, Down at its very end to the card below. Inside typed text they move the cursor first. Each card keeps its own unsent answer, also across a closed panel.
- Shift+Enter needs the kitty keyboard protocol, which herdr passes to a pane that asks for it; the panel and the popup ask. Ctrl and Alt editing chords arrive re-encoded in that mode and are bound again to their usual actions.
- The panel repaints only when the chat's cards change, and the text you are typing stays in the field. If the agent closes the card you are answering, the text stays for the next one.
- The panel is an ordinary split: drag its border or use herdr's resize mode. It re-wraps to the new width and opens at that width the next time. `HERDR_CARDS_RATIO` sets the share of the width the chat keeps (default `0.62`), `HERDR_CARDS_DOCK=0` turns the panel off.
- Esc closes the panel; unsent answers stay with their cards. The panel also leaves by itself about 30 s after the chat's last card is closed.
- `prefix+a` is the panel of the focused chat: it opens the panel if it is closed and moves the keyboard into it; pressed inside the panel it moves the keyboard back to the chat. `prefix+shift+a` opens a popup with the cards of every chat, each named by its space and tab.
- A space shows `? <id> <id>` in the sidebar while its cards wait for you (the `$cards` workspace token).
- Scrolling the panel up shows the top of a card taller than the screen; older frames are not kept in the scrollback.
- A card waits again when the agent rewrites it, for example with its reply to your question or with the questions that are still open. Such a card is marked `↻` and comes first in the panel, the earliest reply first; in the popup it opens next after an answer. When it arrives, the panel opens it at once, unless you are typing an answer or reading another reply; then it opens after you press Enter. `herdr-cards ls` and the sidebar keep the oldest card first.
- A card taller than half the panel that ends in two or more numbered questions (`1.` or `1)` at the start of a line, with only indented lines under each) is filed as one card per question, `<id>.<n>`, each with the card's opening text. A numbered list that more text follows, such as the steps of a plan, is not split. You answer each question on its own; the agent still gets `[<id>] <n> <answer>`, `done <id>` closes them all, and `set <id>` again replaces them: a question card whose text did not change stays as it was (an answered one stays answered, and `set` tells the agent so), and a card that is split stays split. The sidebar and `flow` count them as one card. `zsh test.zsh` in the plugin folder checks the split against a stub herdr.
- `set` refuses a card you could not take in at one look, and tells the agent why: a question with no recommendation (a line with "recommend" or «рекоменд»; `HERDR_CARDS_RECOMMEND` sets another pattern), a text with more rows than the panel shows, a drawing (box-drawing characters, or a table row) wider than the panel, and, on a card taller than half the panel that is not split, two lines that start with a number and a dot (`7.` and `9.`), or with bare numbers one after the other (`1` and `2`): questions written with no dot, or with a line under them that is not indented, would share one screen, and a list takes an indent, dashes or letters. Numbers of four digits are taken for tickets. Nothing is filed and the card that was there stays. `HERDR_CARDS_LINT=0` files a card unchecked.
- herdr refuses a prompt to a blocked agent (a permission dialog). The answer then stays queued: the panel and the popup retry while they are open, and the agent reads it on its next `herdr-cards` call.
- `herdr-cards hook` is for the end of the agent's turn. While a card you answered is neither closed nor set again, it tells the agent which answers are open and, with exit code 2, keeps the turn going, once per answer. Outside herdr it does nothing. In Claude Code it is a `Stop` hook, in `~/.claude/settings.json` for every project or in a project's `.claude/settings.local.json` for that one: `{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "~/.local/bin/herdr-cards hook", "timeout": 10}]}]}}`.
- Cards live in `~/.local/state/herdr-cards` (override with `HERDR_CARDS_DIR`), one directory per chat: the open cards, `archive/` for closed ones, and a shared `log.tsv` with every card and answer. Each card remembers the repository it was filed from, and the log carries it as the last column.
- Limits: a draft left unsent in the agent's input is submitted together with the answer, and the digits reach the first nine cards.

Tell the agent that asks the questions:

```text
File your questions for me as cards, not in the chat. One card per thread (the ticket number or the worker's name):
herdr-cards set <id> "<title>" < card.md. I answer from the card alone, without opening the ticket: it first says what
goes wrong or is missing for a person using the product and what the ticket asks for, then why it comes to me and what
you propose, then only the questions still open, numbered, and nothing else numbered; a question keeps its number, and has its options and a
line with the word "recommend" that names the one you would take and why. A card must fit the panel in one look: set
refuses one that does not and says why. In the chat write one line per card. My answer arrives as the prompt "[<id>] ...". From then on the card
is answered: it shows me no question until you set it again. Act on the answer, then run herdr-cards done <id>, or set
the card again with what is still open; when my reply asks instead of deciding, put your answer into the card and set it
again. Before you end a turn, run herdr-cards ls: no card is left answered.
```

## License

MIT
