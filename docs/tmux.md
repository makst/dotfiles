tmux
===

tmux is where everything lives. Ghostty attaches to it, every project gets a session, and sessions survive
closing Ghostty and, thanks to resurrect/continuum, rebooting the Mac.

What it is
---
- **Session** per project: created by the session picker from a directory, named after it. `main` is the
  one Ghostty opens.
- **Window** per task: an editor, a dev server, a coding agent. Windows are numbered from 1, matching
  `cmd+1`…`9`, and renumbered when one closes.
  A window is named after what runs in its active pane: `nvim`, `claude` or `codex`, `cli` for a shell (what
  the window is for, not which shell), and `slack` or `inbox` while those run, though both are nvim. A window
  opened from a [saved arrangement](#saved-arrangements) is named the same way. A name given by hand (`cmd+r`)
  stays, and so does one a script gave: an agent's window, `ask-…`, `pr-…`.
- **Panes** for things you want side by side. Splits and new windows start in the current pane's directory.
- Closing the last window of a session switches to another session instead of closing the terminal.
- **Shells that wait**: `,tt` and `,tm` (nvim, and zsh's normal mode) show a shell in a pane below, one each per
  directory; the same key hides it again, still running, into the session `_scratch`, which no picker lists.
  It is a real pane: `C-h/j/k/l`, zoom and `cmd+w` work on it ([nvim](nvim.md)). nvim's Android keys
  run Gradle and logcat in two more of these, at the project root ([mobile](mobile.md)).
- **Moving between panes and nvim**: `C-h/j/k/l` work without the prefix: vim-tmux-navigator checks whether
  the pane runs nvim and, if so, lets nvim move between its own splits first. Inside nvim the same keys cross
  into tmux panes.
- **Saved across reboots**: tmux-resurrect saves sessions, windows, panes, their directories and contents;
  tmux-continuum does it every 15 minutes and restores automatically when the tmux server starts.
- **Saved arrangements**: windows, their splits and what each pane runs (nvim, an agent, a shell), saved
  under a name and opened in any project's folder from the session picker; or every session in the tree at
  once, each with its folder, saved from the tree. See [Saved arrangements](#saved-arrangements).
- **Commands in the scrollback**: zsh marks each prompt and where each command's output starts (OSC 133, see
  [zsh](zsh.md#prompt-marks)), so copy mode jumps from command to command with `[[` / `]]`, `C-a y` copies
  what the last command printed and `C-a v` opens the pane's whole history in nvim at that output. A command
  that printed nothing is skipped, and so is one that cleared the screen (its mark is cleared with it), so
  `C-a y` then takes the one before; the message names the command.
- **Copying** goes to the macOS clipboard, from copy mode and from mouse selections. Copies also travel over
  ssh: tmux sends them to Ghostty as OSC 52, so text copied in a remote tmux lands in the local clipboard.
- **Terminal capabilities** are set up so nvim inside tmux looks the same as outside: true colour, undercurls
  and coloured underlines (diagnostics), focus events (nvim reloads files changed on disk), no delay on
  `Esc`, OSC 52 clipboard and passthrough (images, notifications). The window title in Ghostty shows
  `session · window`.

### Session picker

`cmd+k` (or `tm` in a shell outside tmux) opens fzf with the running sessions first, then every directory
zoxide knows, most used first, those in your home as `~/…`. Choosing a directory creates a session there named
after it, or switches to it if it exists. Outside tmux, `tm` attaches. So the directories you `z` into in the
shell are the projects you can jump to ([zsh](zsh.md#jumping-to-a-directory)).

It opens in a popup that looks like fzf in the shell, 80 % of the window wide and as high as its list: one
rounded frame, the theme's colours. A session says what its agent is doing in a word (`waiting`, `done`,
`working`); a directory shows its name, then the folder it's in, in grey. The preview, on the right of the
list when `ctrl+/` shows it, as in every picker, shows a session's screen or a directory's files, and its
label which one; the agents' states and the preview update while it's open. It opens ready to type; `jj`
switches to moving with `j`/`k` ([picker keys](#picker-keys)). `alt-a` (`a` in normal mode) lists the
[saved arrangements](#saved-arrangements) to open where the cursor is.

### Saved arrangements

`alt-a` in the session picker (`a` in normal mode) lists this Mac's arrangements, each with its windows and
what their panes run; the preview shows them window by window. Enter opens the chosen one on the line the
session picker was on: a folder without a session gets a new session there, named after it, with only the
arrangement's windows; a running session, or a folder that has one, gets them after its own windows. Every pane
starts in the session's folder, and the first new window has the focus.

| Key | Action |
|---|---|
| Enter | open it (`arrangements --apply <name> <session or folder>`) |
| `n` | save the session the picker was on (on a folder, the current session) under a name you type (`arrangements --save <name> [session]`); a name in use asks before replacing |
| `r` | rename it (`arrangements --rename <name> <new name>`) |
| `d` | delete it, after a `y` (`arrangements --delete <name>`) |
| `q` | back to the session picker |

**Every session at once.** `a` in the tree (`cmd+j`, `alt-a` while filtering) opens the same list, and there
`n` saves what the tree shows: every session with its folder, its windows, their splits and what the panes
run, under one name (`arrangements --save <name> --all`). The list shows such an arrangement as
`3 sessions: …`, and Enter on it, from the tree or the session picker, brings back what is missing of it and
leaves what is open as it is:

- a session that isn't running is made in its own folder, with all its windows;
- a running session gets the windows it no longer has, after its own. A window is known by the name it was
  saved under, also after tmux renamed it for the program in it;
- a window with fewer panes than it was saved with gets them back. One down to a single pane is split as
  saved, with that pane where its program was; one with more panes left gets the missing ones split off its
  last pane.

It switches to the first session that got something. When nothing is missing, as right after saving, it says
so and changes nothing. A session whose folder is gone is skipped, and says so. `q` goes back to the tree.

`~/.config/dotfiles/tmux-arrangements` (this Mac's own, from `config/machine/tmux-arrangements`) has a line
for each pane: the arrangement's name, the window's name, the layout on the window's first line (`-` on the
others) and the command the pane types into its shell, none for a plain shell:

```
dev      edit       h(65,35)               nvim
dev      edit       -                      claude
dev      shell      -
```

A layout is `-` for one pane, one of tmux's own (`even-horizontal`, `even-vertical`, `main-horizontal`,
`main-vertical`, `tiled`), or a split: `h(…)` side by side or `v(…)` stacked, each part's size in percent,
and after a size a split of that part: `h(70,30v(50,50))` is a wide pane on the left and two stacked on the
right. A window's lines follow its panes from left to right and top to bottom. Sizes are in percent, so an
arrangement fits a window of any size.

An arrangement with sessions of its own has a line before each session's windows, the session's name behind
an `@` and its folder (`~` is the home):

```
work     @dotfiles  ~/repos/dotfiles
work     edit       h(65,35)               nvim
work     edit       -                      claude
work     @notes     ~/notes
work     cli        -
```

**Agents resume.** A `claude` pane runs `claude --continue` and a `codex` pane `codex resume --last`: the
folder's last conversation. When that tool already runs in a pane in the folder, or has no conversation there,
the pane starts a new one, so two agents never write to the same conversation; only the first pane of each
tool resumes.

**Saving** writes each window of the session with its name, its split in percent and what its panes run:
`nvim`, `claude` or `codex`. Any other pane is saved as a plain shell, so opening an arrangement never
re-runs a command, a deploy say, by itself; a command can still be written into the file by hand. Each change
keeps the file as it was in `tmux-arrangements.prev` next to it. `check_dotfiles` checks the file
(`~/.config/tmux/arrangements --check <file>` on its own); `TMUX_ARRANGEMENTS=<file>` points the script at
another file, to try it without touching this Mac's.

### Tree

`cmd+j` shows every session and window, drawn as tmux's own tree (`choose-tree`): `├─>` / `└─>` lines, a
session's window count and whether it's attached, each window's number and name as in the status bar, and
the panes of windows that have more than one. Each line carries the mark of its most urgent agent and what its
agents work on. It's fzf in a popup, so it has the [picker keys](#picker-keys); it opens on the current
window, list and preview update while it's open, and the preview's label says which window it shows.
`Enter` switches to the session, window or pane. Two keys act on the line and one opens a list, in normal
mode as in nvim's pickers (`alt-` the same letter while filtering):

| Key | Action |
|---|---|
| `d` / `alt-d` | kill the session, window or pane: asks first, `y` kills, anything else keeps it |
| `r` / `alt-r` | rename the session or window (a pane's line renames its window): the prompt has the current name and the shell's keys: Backspace and `C-w` delete into it, `C-u` clears it, `jj` is normal mode |
| `a` / `alt-a` | the [saved arrangements](#saved-arrangements): `n` there saves every session in the tree under a name, Enter opens one |

### Picking from the screen

`C-a Y` lists what can be picked off the pane's screen, lowest on the screen first, each once and with its
kind: URLs, paths that exist (absolute, `~/…` or relative to the pane's directory, with a `:line` or
`:line:col` kept; git's `a/` and `b/` and a `--flag=` in front are left out) and git hashes that the pane's
repo knows. A URL that wraps onto the next row is found whole; a full stop, comma, closing bracket or quote
after it isn't part of it. It opens in normal mode ([picker keys](#picker-keys)); the preview (`ctrl+/`) shows
the file around the line, a directory's tree or the commit's files. A screen with none of them gives a message
instead of an empty list.

| Key | Does |
|---|---|
| `Enter` | copy it to the clipboard and a paste buffer |
| `o` / `alt-o` | open it: a URL in the browser, a path in nvim at its line, a hash with `git show`, each in a new window after this one |
| `p` / `alt-p` | paste it into the pane at the cursor, as `C-a p` pastes a buffer |

### Pickers

The fzf pickers share their keys. This is the list of them, and the other pages point here: the session picker
(`cmd+k`), the tree (`cmd+j`), the agents (`cmd+shift+j`), GitHub (`cmd+g`), the infrastructure (`cmd+i`), the
paste buffers (`C-a P`), what's on the screen (`C-a Y`), `agent_resume`, `mdv`, `zi`, `change_theme`, git's
`gsw` and `gfix`, kubectl's `kctx`, `kns`, `klo` and `kex`, the shell's history search (`C-r`,
[zsh](zsh.md#searching-history)), zsh's `;` keys ([zsh](zsh.md#vi-mode)) and nvim's `;` pickers
([nvim](nvim.md#finding-things)). They have the same keys and work like nvim: a normal mode to move and an
insert mode to type a filter. The session picker, `change_theme`, the history search and nvim's pickers open
ready to type, the others in normal mode. The filter box stays on screen in both modes, so the list doesn't
jump when you start or stop typing; the prompt shows the mode, as zsh's does: `❯` while typing, `❮` in normal
mode, where an empty filter says `/ to filter` in grey. The picker's name is on its frame, its own keys at the
bottom (`? keys` there in normal mode), and the preview is hidden until `ctrl+/`, then sits beside the list on
the right, so the list keeps the picker's whole height. tmux's pickers open in a popup 80 % of the window wide
and only as high as the list (at most 80 %), so two agents get a small box, not most of the screen; a list
that grows while it's open scrolls inside it, as tmux can't resize a popup. A picker appears with its list
already in and closes as soon as you leave it.


### Status bar

At the top. Left: the session name, blue on a dark grey tab with rounded ends. Then the windows: the current
one is a blue tab, so the thing you switch between most is the brightest thing on the line; the others are in
the text's grey. A zoomed window has a fullscreen icon, and **a window that rang the bell is yellow with a bell
icon** until you visit it. Programs ring the bell when they want attention, and the shell does when a command
that ran 30 s or more ends ([zsh](zsh.md#long-commands)). A window running an agent tool
shows its agent's state instead: waiting 󰂞, done but not seen 󰄬, working 󰔟 (see
[agent](agent.md#noticing-an-agent-that-waits)); on the current window's blue tab the mark is black, as
yellow and cyan don't read on blue. Right: how many
agents are in each state across all sessions, your pull requests and notifications on GitHub (see
[github](github.md)), the Slack messages and mail that need you and are still unread, `@2 ✉1` in yellow (the
global option `@inbox_alerts`, which nvim sets: [slack](slack.md#alerts)), a rounded yellow `PREFIX` badge while
the prefix is pressed, date, time, battery.
Windows are two spaces apart, as the session name and the first window, and so are the groups on the right;
a tab's rounded ends take the place of the padding spaces, so nothing moves when you switch windows. The date,
time and battery are grey, as the text, and end flush with the edge. The rounded ends are the `` and ``
glyphs, which Ghostty draws itself at the cell's full height.

The tree (`cmd+j`) and the session picker (`cmd+k`) show the same marks: on each pane, window and session,
the most urgent agent in it. Visiting a window marks its finished agents as seen.

It uses only the 16 ANSI colours, so it follows the [theme](theme.md). So do popups, menus, tmux's own tree
(`C-a s`), search matches and the command prompt.

Updating plugins
---
tpm manages the plugins, installed under `~/.tmux/plugins` (outside the repo). `C-a I` installs newly added
plugins, `C-a U` updates them.

Keys
---
The prefix is `C-a`. Press it twice to send a literal `C-a` to the program. The `cmd` column is what Ghostty
sends for you, see [ghostty](ghostty.md).

| Key | cmd | Action |
|---|---|---|
| `C-a c` | `cmd+t` | new window |
| `C-a \|` / `C-a -` | `cmd+d` / `cmd+shift+d` | split right / down |
| `C-a x` | `cmd+w` | close pane |
| `C-a 1`…`9` | `cmd+1`…`9` | go to window |
| `C-a [` / `C-a ]` | `cmd+[` / `cmd+]` | previous / next window (copy mode and paste, tmux's own `[` / `]`, are on `C-a Enter` and `C-a p`) |
| `C-a l` | `cmd+0` | back to the last window |
| `C-a ;` | `ctrl+0` | back to the last pane |
| `C-a (` / `C-a )` | – | previous / next session, past `_scratch` (no Cmd key, see [Decisions](#decisions)) |
| `C-a S` | `cmd+shift+0` | back to the last session (tmux's own key for it, `C-a L`, resizes panes here) |
| `C-a z` | `cmd+shift+enter` | zoom pane |
| `C-a f` | `cmd+k` | [session picker](#session-picker), ready to type ([picker keys](#picker-keys)); `alt-a` there lists the [saved arrangements](#saved-arrangements) to open in a session or folder |
| `C-a w` | `cmd+j` | [tree](#tree) of sessions and windows, with previews: the quickest way to switch to any of them; `d` kills, `r` renames, `a` lists the [saved arrangements](#saved-arrangements) to save every session |
| `C-a a` | `cmd+shift+j` | the coding agents only (Claude Code, Codex), in a popup: most urgent first, each with its state and what it's working on, and a live preview of its screen. Opens in normal mode: `j`/`k` move, `/` filters ([picker keys](#picker-keys)) |
| `C-a g` | `cmd+g` | your pull requests and GitHub notifications in a popup, most urgent first, with checks or the thread in the preview ([github](github.md#keys)) |
| `C-a i` | `cmd+i` | what runs on the infrastructure in a popup: teams, their services with health, a service's pods, one environment at a time (`[ ]`); logs, a shell, Argo CD, metrics ([infra](infra.md#keys)). Replaces tmux's own `prefix i` (the window's info) |
| `C-a A` | `cmd+shift+space` | the next agent that needs you, in any session: waiting ones first, then done ones; again for the one after; `cmd+0` back, or `cmd+shift+0` from another session |
| `C-a /` | `cmd+f` | search the scrollback upwards (`n` / `N` for more) |
| `C-a ,` / `C-a $` | `cmd+r` / `cmd+shift+r` | rename the window / session. The prompt opens in the status bar with the current name; `C-u` clears it |
| `C-a H/J/K/L` | | resize pane (repeatable), as `alt+shift+h/j/k/l` in AeroSpace |
| `C-a =` | | make all panes equal (`C-a P` chooses a paste buffer, tmux's own `=`) |
| `C-a d` | | detach |
| `C-a r` | | reload the config |
| `C-a C-s` / `C-a C-r` | | resurrect: save / restore all sessions |
| `C-a I` / `C-a U` | | tpm: install / update plugins |
| `C-h/j/k/l` | | move to the pane left/down/up/right, *including nvim splits* |
| `C-a C-l` | | clear the screen (`C-l` moves to the pane on the right) |
| `C-Space` | | next pane, cycling: see [same key, every layer](design.md#same-key-every-layer) |

### Picker keys

| Key | Mode | Does |
|---|---|---|
| `j` / `k` | normal | next / previous line, wrapping round from the last to the first and back |
| `g` / `G` | normal | first / last line |
| `ctrl+d` / `ctrl+u` | normal | half a page down / up |
| `/` | normal | type a filter |
| `jj` | typing | back to normal mode, keeping the filter, so `j`/`k` move through what it matched |
| `Esc` | both | clear the filter and go back to the mode the picker opened in; there, with no filter, quit |
| `q` | normal | quit |
| `Enter` | both | choose the line |
| `?` | normal | list the keys at the bottom, in place of the picker's own; `?` again brings those back |
| `ctrl+/` | both | show / hide the preview (every fzf list, see [fzf](fzf.md#inside-any-fzf-list)) |

### Copy and paste

| Key | Action |
|---|---|
| `C-a Enter` | enter copy mode (scrolling with the mouse does too) |
| `v` / `C-v` | start selection / toggle block selection |
| `y` | copy and leave |
| `H` / `L` | start / end of line |
| `[[` / `]]` | the previous / next command's prompt, as in nvim's mail and Slack readers; `[` or `]` followed by another key does nothing |
| `Esc` | leave |
| `C-a y` | copy the last command's output, without its trailing blank lines, to the clipboard and a paste buffer; while a command runs, what it has printed so far |
| `C-a v` | the pane's history in nvim, in a new window after this one, the cursor on the last command's output: read-only, plain text, `[[` / `]]` from prompt to prompt, `/` searches, `gf` opens a path (nvim starts in the pane's directory), `q` closes it and you're back |
| `C-a p` | paste the last buffer |
| `C-a P` | the paste buffers in a picker, newest first, the whole text in the preview; `Enter` pastes the chosen one ([picker keys](#picker-keys)) |
| `C-a Y` | the URLs, paths and git hashes on the screen in a picker ([Picking from the screen](#picking-from-the-screen)) |
| `C-a :` | the command prompt, also used by renaming and `/` search: vi keys (`status-keys vi`), opens in insert mode, `Esc` goes to normal mode |

Config
---
| File | Contains |
|---|---|
| `config/tmux/tmux.conf` (linked to `~/.config/tmux/`) | everything; reload with `C-a r` |
| `tmux_pane_as <name> <command>` (`zsh/functions/tmux.zsh`) | runs a command with its pane named `<name>`, for a tool inside another program: how `slack` and `inbox` name their window |
| `config/tmux/scratch` | the `,tt` / `,tm` shells and nvim's Gradle and logcat ones: shows, hides and finds each one by its name and directory; `--show` prints its pane for nvim to type into |
| `config/tmux/arrangements` | the [saved arrangements](#saved-arrangements): the list (`alt-a` in the session picker, `a` in the tree), opening, saving a session or all of them, renaming, deleting and `--check` |
| `config/tmux/popup` | opens a tmux picker in a popup as high as its list (`<picker> --list`, counted first), for the `C-a f`, `w`, `a`, `g`, `P` and `Y` keys and alt+w's fallback |
| `config/tmux/onscreen` | `C-a Y`'s picker: the URLs, paths and git hashes on the pane's screen; `--match <dir>` is the matching alone, on text from stdin |
| `config/tmux/scrollback` | what a pane's commands printed, found through zsh's prompt marks: `copy` for `C-a y`, `open` for `C-a v`; `last` and `text` read a capture on stdin, to try them alone |
| `config/tmux/scrollback.lua` | nvim's side of `C-a v`: read-only, the cursor on the last output, `[[` / `]]` and `q` in that buffer only |
| `config/tmux/picker.zsh` | the shared part of every picker: `picker_modes`, which nvim's pickers ask for their modes too; it also keeps the list and the preview of the tmux pickers current, redrawing only what changed |
| `~/.tmux/plugins` | the plugins, installed by tpm, outside the repo |

| Plugin | Does |
|---|---|
| vim-tmux-navigator | `C-h/j/k/l` across tmux panes and nvim splits |
| tmux-resurrect | saves and restores all sessions, windows, panes, their directories and contents |
| tmux-continuum | saves every 15 minutes and restores automatically when the tmux server starts |

To look out for
---
- `C-h/j/k/l` don't reach programs in the shell: `C-l` no longer clears the screen, `C-a C-l` does.
- `C-Space` always goes to tmux, even in nvim: there it no longer opens completion (`Tab` does).
- resurrect brings back the layout, directories and pane contents, but running programs are not restarted
  (except a few like `vim`), so an agent or dev server shows up as a shell.
- fzf has no timeout for the second `j`: `jj` in a filter always leaves typing.
- An arrangement starts every pane in the session's folder: one that was in a subfolder when saved comes back
  in the folder. A saved window keeps its name, even one tmux had named after its program (`cli`, a shell); a
  name's spaces are saved as `_`. Every session saved at once keeps each session's folder, not its panes' folders,
  nor which window was current. Opening it again doesn't restart a program that quit in a pane that is still
  there, close what was opened since, or put a window of three or more panes that lost some back in its exact
  split. A window renamed by hand since the save counts as missing.
- `:Slack` or `:Mail` typed in an nvim that is already open leaves the window named `nvim`: only the shell's
  `slack` and `inbox` name it.
- After a change to `tmux.conf`, reload it (`C-a r`): a running server keeps the old config. One started before
  `@listed` (which hides `_scratch`) lists every session in the pickers, `_scratch` too.
- The tree can't collapse sessions, tag or run a command on the tagged ones as `choose-tree` does, and a
  filter matches the text of each line, so a window matches by its own name, not its session's.
- Remote hosts often lack the `tmux-256color` terminfo, so inside tmux the `ssh` alias connects with
  `TERM=xterm-256color`.

Decisions
---
- **`C-a` as the prefix**: with Caps Lock as Ctrl, it's a left-hand roll.
- **No Cmd key for previous / next session**: too close to `cmd+[` / `cmd+]`, previous / next window.
- **`C-a S` for the last session**: tmux's own `C-a L` resizes panes here, as `H/J/K/L` on the other layers.
- **tmux's own tree stays on `C-a s`, next to the `cmd+j` tree**: it collapses sessions, tags and runs a
  command on the tagged ones, which a list in the picker can't; `cmd+j` is for going somewhere and tidying up
  on the way (`d` kills, `r` renames, nvim's picker keys), with the picker's marks.
- **`d` in the tree asks first, unlike `alt-d` in nvim's buffers**: a window or session may hold an agent or a
  server still running, and a killed one can't be brought back.
- **The current window in bold, not underlined** as tmux 3.8 does by default.
- **The `,tt` / `,tm` shells in a pane, not a popup**: a popup that keeps its shell running while hidden needs
  a tmux client nested inside it, and that holds every `Esc` for half a second.
- **Arrangements are a script of our own, not tmuxp or tmuxinator**: the same kind of file, list and keys as
  AeroSpace's [arrangements](aerospace.md#saved-arrangements), opened from the session picker that already
  makes sessions, and nothing to install.
- **Splits saved in percent, not as tmux's layout string**: tmux 3.8 writes a layout as JSON in cells, with
  pane ids, which can't be written by hand and fits one window size.
- **Popups centred by the config**: tmux's own centring is a column and a row off.
- **tmux 3.8's fixed shades mapped onto the ANSI colours**: it colours popups, menus and the prompt from a
  theme of fixed shades (a grey popup background, `skyblue3`, …), which wouldn't follow the theme.
- **The scrollback keys are prefix keys, with no `cmd` key**: `C-a y` and the others are used now and then,
  and Ghostty's `cmd` keys are kept for what is used all the time.
- **Scrollback in copy mode for a look, in nvim for a read**: copy mode shows the text in place, with its
  colours, and is enough to jump to a prompt or copy a few lines. A long output (a test run, a build log) is
  read and searched better in nvim, which `C-a v` opens on a temporary file; that costs a key and a window,
  so copy mode stays the first stop.
- **`C-a v` shows plain text, without the colours**: a search, a yank or `gf` then gets the text as it reads,
  without escape codes in the way, and nvim needs no terminal buffer or plugin to show them.
