design
===

The principles every key, file, page and change here follows, and the two keyboard tables that apply them.
The README sums them up; this page is where they are defined, and where a change that can't follow one says
why.

What it is
---
Seven principles, one per question: how the keys work (Learn it once), where a thing is (One search away),
where on its page (Same shape, every page), which tool does it (One tool per job), how much a change has to
know (Fits in one head), what happens when it goes wrong (Safe to try) and what keeps a rule true (A rule has
a check). One rule holds under all seven.

### Exceptions say why
Something that can't follow a principle says what it does instead and why, in the place where the rule would
be looked up, so the gap is a decision and not an accident.

| Principle | Where the reason goes |
|---|---|
| Learn it once | the cell of the key table ([Same key, every layer](#same-key-every-layer)), or the tool's entry in [vim keys](vim-keys.md), as for Xcode |
| One search away | the file's top comment, or its doc |
| Same shape, every page | the page's Decisions |
| One tool per job | the page's Decisions, as VS Code has for debugging ([debugging](debugging.md#decisions)) |
| Fits in one head | the part's top comment, as zsh's widgets have in `config/fzf/fzf.zsh`: the key that runs one is its edge |
| Safe to try | the page's "To look out for", next to what can't be run again or taken back |
| A rule has a check | the "Not checked" column in [A rule has a check](#a-rule-has-a-check) |

### Learn it once
The design principle behind every key here: learn a move once and it works on every layer, from a line of
text up to a macOS workspace.

1. **Vim is the grammar.** Anything that takes keys moves like vim: `h/j/k/l`, `g`/`G` for the ends,
   `ctrl+d`/`ctrl+u` for half a page, `/` to search and `n`/`N` for the next match, `v` to select and `y` to
   copy, `q` to quit. Where a tool lets you type, typing and moving are separate modes and `jj` leaves typing.
   A list is no different: the picker has a normal mode with the same keys ([picker keys](tmux.md#picker-keys)).
2. **The key names the action, the modifier names the layer.** Splits, panes, windows, sessions and workspaces
   nest, and the same key does the same thing at each level: `h/j/k/l` goes that way, `Space` to the next one,
   `0` back to the last. Each layer has its own modifier ([How the keyboard is split](#how-the-keyboard-is-split),
   [Same key, every layer](#same-key-every-layer)).
3. **nvim is the reference.** `,` starts an action and `;` opens a picker. Another tool with a leader or a
   normal mode borrows nvim's key for the same action ([vim keys](vim-keys.md)).
4. **Set it, don't hope for it.** A tool whose own keys already follow is left alone and noted as such; one
   that can follow with some config gets that config here.

### One search away
The design principle behind how files and lists are laid out: anything here is found with one search in a
picker, not by remembering where it is, and anything running is looked at in a list, not recalled as a command.

1. **The file name says the kind, the folder says the tool.** Things of one kind have the same name
   everywhere: each nvim plugin is `lua/user/<plugin>/` with a `config.lua` and a `keymaps.lua`; each tool has
   `config/<tool>/`, `docs/<tool>.md` and `setup_<tool>`. Search for the kind (`;f keymaps`, `setup_<Tab>`)
   and you get all of them; search for the tool (`;f tmux`) and you get every part of it.
2. **One place per thing.** A key, a setting or a setup step is defined once, in the file its name points to.
   Everywhere else refers to it by file and section (`docs/design.md`, "Same key, every layer"), so one grep
   finds the definition and everything that relies on it.
3. **Files say who uses them.** The comment at the top of a file says what links it, loads it or calls it
   (`config/tmux/picker.zsh` lists every picker built on it), so a thing can be followed in both directions.
   Two kinds of file are fixed by their tools and have none: nvim's `init.lua` in a plugin's folder holds only
   the `require` lines for its `config.lua` and `keymaps.lua` (that is how nvim loads a folder), and JSON
   files can't hold comments (their doc says who uses them).
4. **Look, don't recall.** Something you check often (sessions, windows, agents, paste buffers, the docs,
   history) opens as a list with a live preview, so you see the state and go to it in one step.

### Same shape, every page
The design principle behind the docs: every `docs/<tool>.md` has the same sections in the same order, so you
know where to look before you open the page. The sections follow [Diátaxis](https://diataxis.fr), which sorts
writing by what the reader is doing (understanding, doing a task, looking something up), but they stay on one
page per tool instead of four folders, so a tool is still one search away.

| Section | Kind | What goes in it |
|---|---|---|
| What it is | explanation | the model and why it is set up this way: what loads what, what nests in what |
| Once per Mac / Once per project | how-to | steps to run, in order, each one a command or a click |
| A heading per task | how-to | named for the task ("Switching schemes"), short steps, no background |
| Keys | reference | the key table, nothing but rows; a line above it may say which layer it is |
| Commands | reference | the same for commands, aliases and functions you type |
| Config | reference | which files, where they link, what each setting changes |
| To look out for | how-to | gotchas and their fixes, one bullet each |
| Decisions | explanation | "X, not Y, because …": what was tried or dropped, so it isn't tried again |

1. **Leave out, don't reorder.** A page skips the sections it doesn't need; the ones it has come in this
   order. A page that covers several areas (mobile: iOS, Android) gives each area a top-level section and
   repeats the shape inside it.
2. **One kind per section.** Explanation doesn't go into a key table and steps don't go into "What it is";
   a sentence that would belong elsewhere moves there and is linked.
3. **The README is the only tutorial.** "Install from scratch" and "A typical day" walk through the whole
   setup once; everything else assumes you have it.
4. **The page is the config.** A change updates its page in the same commit, and an idea not built yet stays
   out of the pages until it is, so a page says neither less nor more than what runs.

### One tool per job
The design principle behind which tool does what: every job has one tool that owns it, and the other tools
hand the job to it instead of doing it their own way.

| Job | Owner | How the other tools reach it |
|---|---|---|
| Terminals, panes and anything long-running | tmux | Ghostty's `cmd` keys become tmux commands; agents get a tmux window each (`agent`); pickers open in tmux popups, nvim's shells (`,tt`, `,tm`, Android's Gradle and logcat) in tmux panes |
| Editing text | nvim | `EDITOR`, git's `core.editor`, `git difftool` and `git mergetool`, zsh's `vv`, Claude Code's `ctrl+g`, `man` (`MANPAGER`); VS Code and Android Studio borrow its keys ([vim keys](vim-keys.md)) |
| Reading long output | `less`, for anything a renderer has coloured; nvim for man pages | git's pager (delta) and `mdv` (glow) colour their output and hand it to `less`; `man` opens in nvim (`MANPAGER`); bat only colours files in the pickers' previews ([zsh](zsh.md#decisions)) |
| Choosing from a list | fzf, through `picker` (`config/tmux/picker.zsh`) | tmux popups (`C-a Y` picks a URL, path or hash off the screen), AeroSpace's `alt+w` (a Ghostty window of its own), zsh widgets, nvim's fzf-lua; every fzf reads `config/fzf/fzfrc` |
| Projects | a tmux session per directory, from zoxide's list | `cmd+k` in tmux, `tm` in the shell |
| Saved layouts | arrangements: AeroSpace's for apps on workspaces and displays (`config/aerospace/windows`), tmux's for a session's windows and panes (`config/tmux/arrangements`) | `a` in `alt+w` and in `cmd+k`, the same list and keys; resurrect brings back what was open after a reboot, an arrangement opens a template, so neither does the other's job |
| Directories you visit | zoxide | `z`, the project picker (`cmd+k`, and `;p` in zsh's normal mode) |
| Shell history | atuin | `C-r` in zsh, in the picker |
| Completing a command line | zsh's completion system, shown in fzf (fzf-tab, the pickers' keys) | a command's own completion first; for one without, `_usage` reads a script's usage lines or a function's comment, or hands a CLI carapace knows to carapace ([zsh](zsh.md#decisions)) |
| Git: staging, committing, history, reviewing | git, with fugitive in nvim on top; delta and difftastic for diffs; gh for GitHub | `gs` and `,gs` (status), `;g` and `greview` (the branch's changes), `gsw` (switch or create a branch), `gland` (land your branch on the default one) and `gpush` (push it), nvim's `,go` / `,gp` / `,gn` through gh; git's pager and the pickers' previews are delta |
| Handing work to another agent tool | `agent_ask`, in the agent layer (`zsh/bin/agent_ask`) | Claude Code's `/ask`, Codex's `$ask` and your shell call it; the other tool runs in a tmux window of the caller's session, under its own sandbox ([agent](agent.md#asking-another-agent)) |
| Finding an old conversation | `agent_resume`, in the agent layer: the repo's agents by name, `--search` by what was said, in any project, `--runs` from the run log (model, time, checks, commits) | every agent tool's transcripts; the picker, preview and resume are the same for all three ([agent](agent.md#finding-a-conversation-by-what-was-said)) |
| Keeping what a session learned | `review.sh` proposes at the session's end, `agent_lessons` opens them in nvim (`:Lessons`) to add, reword or drop ([agent](agent.md#lessons-from-a-session)) | Claude Code and Codex run it from their hooks; `/handoff` is the same job done now, by hand, before a `/clear` whose next session carries on the task |
| Which model a kind of work gets | `config/agent/models.json`, the roles (read, code, judge) and their model per tool ([agent](agent.md#tasks-and-roles)) | `agent`, `agent_ci`, `agent_review` and `agent_ask` apply it through `--role` or their default role; the instructions only point to it |
| What an agent may do | `config/agent/policy.json`, written into each tool's settings by `agent_policy` and kept by the hook `policy.sh` ([agent](agent.md#policy)) | Claude Code's permissions and sandbox, Codex's permission profile and command rules; neither tool's file is edited by hand for a rule |
| Copying | the macOS clipboard | nvim (`unnamedplus`), tmux (`pbcopy`, OSC 52 over ssh), fzf (`ctrl-y`), VS Code and Android Studio |
| Looking back at what has scrolled by | tmux's copy mode | `C-a Enter` or the mouse wheel enters it, `C-a /` (`cmd+f`) searches it; vi keys, `[[` / `]]` from prompt to prompt, `v` selects and `y` copies to the macOS clipboard; `C-a y` copies the last command's output without entering it ([tmux](tmux.md#decisions)) |
| Reading a pane's whole history | nvim, on a plain-text copy | `C-a v` opens it in a tmux window, read-only, at the last command's output ([tmux](tmux.md#copy-and-paste)) |
| Coding agents | the agent layer (`zsh/functions/agent.zsh`), running the tool `git config agent.tool` names (Claude Code by default) | `agent`, `agent_ci` from the GitHub inbox, nvim's review comments (`;n`), the tmux marks and `cmd+shift+j`; each tool plugs in through the interface in [agent](agent.md#one-layer-any-tool) |
| Telling you something happened elsewhere | a macOS notification (terminal-notifier) you can click, and a mark in tmux's status line | the agent tools' hooks for agents that wait or finish, the GitHub watcher for pull requests ([github](github.md)), the shell for a command that ran 30 s or more (through the agents' `notify.sh`, [zsh](zsh.md#long-commands)) |
| Files to open | nvim-tree inside nvim, yazi in the shell, both on `,e` | one key, the tool depends on where you are ([nvim](nvim.md#decisions)); in mail's and Slack's tab `,e` is that tab's own tree, the sidebar below; a message's attachments and files are downloaded and shown in yazi too (`gf`, `messages/files.lua`), which previews images and PDFs, rather than drawn in nvim |
| What needs reading, at a glance | the sidebar of nvim's mail and Slack tab (`,e`): this Mac's filters (switches over the list that is open) and views, what `inbox_triage` left by group, mail's Feed and Paper trail, mail's senders with the most mail, and what has unread messages, each with its count, from the last counts mail and Slack gave | `;@` and `;#` stay the way to any mailbox or conversation by name: they pick from every one, the sidebar shows the few that need you, so neither does the other's job ([slack](slack.md#decisions)) |
| Sorting the unread | `inbox_triage`, from the shell only: one Claude call without tools, capped | each tool's `triage` view only shows its suggestions, agreed to with `e` / `s` / `vip`; the tasks stay stars and Later (`todo` views), no list of their own ([himalaya](himalaya.md#triage)) |
| Mail | himalaya, the CLI, with Gmail and Posteo over IMAP and SMTP | nvim's mail (`;@`, `inbox`) and scripts run its commands with `--json`; an agent gets it as `himalaya mcp` ([himalaya](himalaya.md)) |
| Signing in to mail without a password | ortie: the browser login once, the token in the Keychain | himalaya runs `ortie token show` for an account whose organisation has turned app passwords off; the others keep their password ([ortie](ortie.md)) |
| Reading a message | nvim's reader (mail, Slack), the text laid out by nvim with the markup drawn (`messages/wrap.lua`) | pandoc turns a mail's HTML into Markdown (`config/himalaya/html.lua`) for `messages/markdown.lua`, `slack/mrkdwn.lua` reads Slack's mrkdwn; `gx` opens a link, `go` the original ([himalaya](himalaya.md), [slack](slack.md)) |
| Slack | slackcli, the CLI, logged in with a browser's Slack session | nvim's Slack (`;#`, `slack`) and scripts run its commands with `--json`; the Slack app stays for live chat and calls ([slack](slack.md)) |
| Formatting | the formatter the project configures (prettier, ruff, stylua, shfmt, gofmt, …) | conform in nvim on save, Claude Code's format hook after its edits; neither brings a style of its own |
| Language versions | fnm for node, uv for python | `setup_node` and `setup_python`; fnm installs a project's pinned node on `cd`; Homebrew's node, which nvim's language servers run on, stays off `PATH` ([nvim](nvim.md#decisions)) |
| Per-project environment | direnv | a project's `.envrc` sets `AWS_PROFILE`, `PATH` and variables on `cd`; fnm stays the owner of node versions and uv of python ([direnv](direnv.md)) |
| Containers | podman in its VM | `docker` and `docker compose` are podman ([podman](podman.md)) |
| SSH keys | Secretive | git signs and pushes through its agent ([git](git.md)) |
| Colours | the base16 theme, as the terminal's 16 ANSI colours | every tool that draws in the terminal ([theme](theme.md)) |
| Diagrams in the docs | Mermaid, in a `mermaid` code block of the Markdown page, unstyled | GitHub draws it in the page, in its light or dark theme; no picture file to keep in step. The links diagram in [setup](setup.md#symlinks) is made from the setup by `checks/links_diagram` |

1. **Join before you add.** Before adding a tool, a plugin or a script, check whether the tools already here
   can do it wired together: nvim in a tmux pane rather than a terminal emulator inside nvim, git's editor set
   to nvim rather than a second editor. A new one comes in only for a job none of them does, and its Brewfile
   comment or doc names the job.
2. **One owner per job.** A tool that needs a job calls the owner (`$EDITOR`, `tmux display-popup`, `picker`)
   rather than carrying its own copy, and the copy already running where there is one. So the job looks and
   works the same wherever it starts, and its keys, its state and its fixes live in one place. Choosing from a
   list (a session, a window, an agent, a conversation, a command from history) is one picker with one look,
   and a tool with a list of its own gets its output wrapped in the picker wherever it can be; plain fzf keeps
   three keys in the shell ([fzf](fzf.md#decisions)).
3. **Meet at the seams.** Where two tools touch, crossing from one to the other takes no thought: `C-h/j/k/l`
   crosses nvim splits and tmux panes, OSC 52 carries a copy through tmux and ssh, focus events reload files in
   nvim when you come back to its pane, `fzfrc` gives nvim's pickers the shell's look.

### Fits in one head
The design principle behind how a part is built and how much a change has to know: each part is used from its
edge (how it is called, what it gives back, what it relies on), never from its inside, so a change, yours or a
Claude Code agent's, holds one part in mind and not the whole setup. Claude Code does best what it can see
whole: a part it can rewrite from its edge is new code to it, and checked on its own it needs no trust.

| Part | Its edge |
|---|---|
| a zsh function | the usage line of the comment above it, its arguments, what it prints and returns |
| a script (`config/tmux/`, `config/github/`, `config/agent/hooks/`) | its `Usage:` line and top comment, its arguments, its output |
| an nvim plugin's folder | the keys in its `keymaps.lua` and the `M.` functions other files `require` |
| a group of checks | the top comment of `checks/<group>.zsh` and the labels of its checks |
| shared state: a tmux option (`@agent`), a state file (the GitHub watcher's), a line format another part splits | what it holds, in the top comment of the file that writes it |

1. **Deep parts, narrow edges.** A part does a lot behind a short edge. A helper exists because it hides
   something (where the repo is, how a worktree is made again), not to hand its arguments on; a new job gets a
   deep part, not one more layer over an old one (Ousterhout, *A Philosophy of Software Design*).
2. **The comment is the edge.** The comment above a function or at the top of a script starts with how to call
   it, then says what it does and why, who uses it, and what it relies on or changes beyond its arguments: an
   environment variable, a file, a tmux option, a tool it needs. That is enough to use it or replace it without
   reading its inside or its callers.
3. **Shared state is described where it's written.** What one part writes and another reads is described,
   with its readers, in the top comment of the part that writes it, so a change of format starts in one place,
   and a grep for its name finds the rest.
4. **A part can be tried on its own.** A part has a way to show it works without the rest running: a check in
   `checks/`, a run in `tmux -L probe`, a throwaway HOME (`checks/fresh_mac`). Then its inside can be rewritten
   and checked by someone who doesn't know the rest.
5. **Reading outside is a sign.** A change inside a part that needs another part's inside shows that an edge
   is missing something, and the change adds it: to the comment, an argument, the note on the shared state.
   Changing an edge is the bigger change: its users are found first (the top comment, a grep) and change with
   it, in the same commit.
6. **Someone else's inside, through one file.** Config that needs a plugin's or tool's internals, beyond what
   it documents, reaches them from one file of its own, so an update that moves them breaks one place, and the
   pinned version (`lazy-lock.json`) shows when.

### Safe to try
The design principle behind every command and change here: trying something costs nothing, because a step
can be run again and a change can be taken back.

1. **Run it again.** Every `setup_<tool>` leaves a Mac that is already set up as it is, so `setup_dotfiles`
   is rerun after a pull, after a failed step or when in doubt, and a step that fails doesn't stop the others
   ([setup](setup.md#what-it-is)). Homebrew is the exception: a rerun upgrades
   ([setup](setup.md#to-look-out-for)).
2. **Trash, don't delete.** Nothing here deletes for good: scripts move things to the Trash, a setup step
   moves a real file there before it links over it (`keep_real`), a hook stops Claude Code's recursive `rm`
   ([claude](claude.md#hooks)), and a Brewfile package that is dropped stays commented out at the
   bottom.
3. **Looking changes nothing.** What reports on state only reports: `check_dotfiles` and `check_mac` print
   each problem with the step that fixes it and leave the fixing to you, Claude Code reads AWS and Google
   Cloud but can't change them ([aws](aws.md), [gcloud](gcloud.md)), and `agent_done` removes a worktree only
   when nothing would be lost ([agent](agent.md#finishing-an-agent)).
4. **One step back.** A change is made on a branch (an agent's in a worktree of its own), nvim's plugins are
   pinned (`lazy-lock.json`) so an update is a commit, and swapping something familiar for something new goes in a
   commit of its own, so `git revert` brings the old one back and keeps the rest. What isn't pinned is
   listed ([setup](setup.md#to-look-out-for)).
5. **The live setup stays valid.** The config files are links into this repo, so an edit is live at once:
   each step leaves them loadable (`zsh -n`, `jq -e .`), and keys and anything interactive are tried in a tmux
   server of their own (`tmux -L probe`) before the running one gets them.

### A rule has a check
The design principle behind the rules themselves: a rule that nothing checks holds only as long as it is
remembered, so a rule here is checked by `check_dotfiles`, or is listed as not checked.

1. **The check comes with the rule.** A rule a script can test gets a check in the same commit, in the group
   of `checks/` it belongs to ([setup](setup.md#checks)), and the check's comment names the rule, so a grep
   for the rule's name finds what holds it.
2. **Fast enough for every commit.** `check_dotfiles` takes seconds, not minutes (its groups run at the same
   time; about 12 s on an M5), so it runs before every commit, on every push and at the end of every agent
   turn that changed the repo ([the check gate](agent.md#the-check-gate)). What takes minutes stays out of it
   and has its own moment: `checks/mutate` when a check looks like it lets something through,
   `checks/fresh_mac` after changing a setup step.
3. **Fail what breaks, warn what drifts.** A check fails the run for what breaks the setup (a file that
   doesn't parse, a step or script that can't run, a key on another layer's modifier, a link or path to
   something that isn't there), for what could lose something and for what gets published (a secret, an
   address, a commit). One that compares the docs or a convention with the config warns.
4. **Check the checks.** A check that stays green on a broken repo is worse than none: `checks/mutate` breaks
   the repo on purpose, says which check missed it and lists the checks that have no break
   ([setup](setup.md#testing-the-checks)).

What the checks hold of each principle, and what is left to reading the change. `docs/setup.md`, "Checks",
has every check.

| Principle | Checked | Not checked |
|---|---|---|
| Learn it once | each layer keeps to its modifier; Ghostty's `cmd` keys reach tmux bindings; `docs/vim-keys.md` agrees with nvim, VS Code and IdeaVim on the keys it lists and has an entry for every TUI in the Brewfile; mail opens a message without marking it read and binds `e` / `U` to the one-way marks and `s` to star and mark read, as Slack's keys work (`checks/nvim.lua`, "unread"); mail's and Slack's list keys are bound nowait (`checks/nvim.lua`, "nowait") | that a tool's keys are vim's (only that it has an entry); that a new key joins its family in "Same key, every layer"; that every nvim key is in `docs/vim-keys.md` and in the other editors |
| One search away | each file starts with a comment; every picker is in `config/tmux/picker.zsh`'s list; every nvim key set with `vim.keymap.set` is in a `keymaps.lua` and has a desc; the links, paths and names in the docs exist; setup steps and symlinks agree with `docs/setup.md` | that the top comment names who uses the file; nvim keys a plugin takes as a table; that a tool's parts carry its name; that a thing is defined only once; that state has a list with a preview |
| Same shape, every page | the order of a page's sections; a heading has an empty line above it; the README links every page | one kind per section; that a page says what the config does, beyond the names it mentions; that a change and its page are one commit |
| One tool per job | no zsh file runs `fzf` or `fzf-tmux` itself; each agent tool defines the whole interface of the agent layer (including `_agent_<t>_ask`) and wires the policy hook, every state mark and the answer hook in its hooks; Claude Code allows `agent_ask`, asks for `agent_ask_edit`, runs both outside the sandbox and denies writing their state directory, and Codex's rules decide the same; `agent_ask` end to end with a stub tool: answer, follow-up (its escape removed), read-only, refusals, `--edit` refused (`checks/behaviour.zsh`); the links diagram in `docs/setup.md` is what the setup links | lists in nvim; a second tool for any other job in the table; the seams; that a tool's start runs it in a sandbox; that a Mermaid diagram parses beyond having no `;` in a line, which needs mermaid-cli (Node and a headless browser): GitHub shows a broken one as an error box |
| Fits in one head | each zsh function's comment starts with how to call it (zle widgets excepted); no zsh function only hands its arguments to another; each file starts with a comment; the agent functions (and Codex's conversation list), the agents' state, the GitHub watcher, which events `notify.sh` sends and its `--say` form, and what `C-a y`, `C-a v` and `C-a Y` find in a pane's text work on their own (`checks/behaviour.zsh`); a plugin's modules beyond what it documents are required from one file of nvim's config (`checks/nvim.lua`, "internals") | that the comment is enough to use the part without its inside; that shared state is described where it's written; that every other part can be tried on its own; that a change needed only its part; a plugin's internals reached through a module name built at runtime, or in another tool's config |
| Safe to try | the policy hook blocks the recursive `rm` forms and the denied commands in `checks/policy-hook.cases`; every agent tool's hooks run it; each tool's settings are what `config/agent/policy.json` gives; `agent_done` and `agent_land` keep unmerged or uncommitted work; no code deletes recursively; every link the setup makes keeps a real file (`keep_real`); nvim's plugins are pinned; zsh, JSON, TOML, YAML, Lua, tmux, git, ssh, Ghostty, starship, fzf and AeroSpace config parses or loads in its tool | that a setup step can be run twice (`checks/fresh_mac` runs each once); a locked agent worktree in `agent_done` (each lock case waits 2 s); that what reports changes nothing; that a replacement has its own commit; `ideavimrc`, which nothing parses; secrets in git's history |
| A rule has a check | `checks/mutate`, by hand, with the list of checks that have no break | that a new rule got a check; how long `check_dotfiles` takes; that a check's level follows item 3; that this table is complete |

Keys
---
The two tables that put "Learn it once" on the keyboard: which layer owns which modifier, and which keys mean
the same on every layer.

### How the keyboard is split
Every tool owns its own modifier, so the layers don't fight over keys:

| Keys | Owner | Examples |
|---|---|---|
| `Cmd` | Ghostty, translated into tmux commands | `cmd+t` new window, `cmd+d` split, `cmd+k` session picker |
| `C-a` | tmux prefix | `C-a f` session picker, `C-a w` session tree, `C-a z` zoom, `C-a y` copy the last command's output (`y` yanks, `C-a p` pastes), `C-a v` the pane's history in nvim (as `vv` edits zsh's line in nvim), `C-a Y` pick a URL, path or hash off the screen (shift lists, as `C-a P` lists the buffers) |
| `C-h/j/k/l` | tmux panes *and* nvim splits, seamlessly | |
| `Option` (Alt) | AeroSpace, globally; the few it leaves free reach the terminal, for keys inside a list (fzf: `alt-a` mark all, `ctrl-alt-n/p` scroll the preview; nvim's pickers and tmux's tree: `alt-d` delete, `alt-r` reword, `alt-p` paste into the agent (plain `p` in mail's and Slack's `todo` views, `P` a follow-up there), `alt-n` / `alt-g` from `;g` to `;n` and back: alt plus the picker's letter) | `alt+h` focus window left, `alt+2` workspace 2 |
| `Caps Lock` | remapped to Ctrl | |
| `,` | nvim leader, and zsh's normal mode for the same tools | `,e` file tree (zsh: yazi; mail and Slack: the sidebar), `,gs` git status |
| `;` | nvim pickers (fzf-lua, harpoon), and zsh's normal mode for the same lists | `;f` files, `;r` grep, `;b` open files |
| `jj` | leave insert mode, in nvim, zsh, Claude Code, VS Code, Android Studio, readline REPLs (bash, psql) and every picker (the top of `config/tmux/picker.zsh` lists them), zsh's `Tab` list among them | |
| `C-r` / `C-t` | history (atuin's, in fzf), files, in zsh | |

### Same key, every layer
A move you know on one layer works on the others: the key stays the same and the modifier picks the layer,
from nvim splits up to AeroSpace workspaces. A new key joins one of these families where it can.

| Key | nvim splits | tmux panes | tmux windows | AeroSpace |
|---|---|---|---|---|
| `Space`: the next one, cycling | `Space` | `C-Space` | – (`cmd+space` is Spotlight; `cmd+]`; agents that need you: `cmd+shift+space`) | `alt+space` (windows on the workspace) |
| `h/j/k/l`: the one in that direction | `C-h/j/k/l` | `C-h/j/k/l` | – | `alt+h/j/k/l` (windows) |
| `[` / `]`: previous / next | – (`[` / `]` start nvim's motions) | – (`ctrl+[` is Esc) | `cmd+[` / `cmd+]` (sessions: `C-a (` / `C-a )`, no `cmd` key: too easy to mix up with windows) | `alt+[` / `alt+]` (workspaces with windows) |
| `1`…`9`: by number | a count: `3 Space` | – (`C-h/j/k/l` is enough) | `cmd+1`…`9` | `alt+1`…`9` (workspaces) |
| `0`: back to the last one | `Backspace` (`0` is start of line) | `ctrl+0` | `cmd+0` (sessions: `cmd+shift+0`) | `alt+0` (workspace) |
| `z`: zoom, and back | `,z` | `C-a z` (`cmd+shift+enter`: `cmd+z` is undo) | – | `alt+z` (fills the workspace) |
| `Shift+h/j/k/l`: resize | arrow keys (`H J K L` walk the syntax tree) | `C-a H/J/K/L` | – | `alt+shift+h/j/k/l` |
| `=`: all the same size | `,=` | `C-a =` | – | `alt+=` |
| `Shift+Ctrl+h/j/k/l`: move it that way | `C-w H/J/K/L` (nvim's own) | – (not bound; tmux's own `C-a {` / `}` swap panes) | – (not bound) | `alt+ctrl+shift+h/j/k/l` (the window, through the layout) |
| split | `,sv` / `,ss` | `cmd+d` / `cmd+shift+d` (`C-a \|` / `C-a -`) | `cmd+t` (a new window) | `alt+e` (side by side / stacked; new windows tile themselves) |
| list them, pick one | `;b` (open files) | `cmd+j`, in the tree | `cmd+j` (the tree: sessions, windows, panes) | `alt+w` (the tree: displays, workspaces, windows; `alt+j` is focus down) |
| `a`: saved arrangements, in the list of them | – | – | `a` in `cmd+k` (a session's windows and panes), `a` in `cmd+j` (every session) | `a` in `alt+w` (apps on workspaces and displays) |
| close | `,q` (the window, without saving) | `cmd+w` (`C-a x`) | `C-a &` (tmux's own); any window or session: `d` in the tree (`cmd+j`) | – (the app closes it: `cmd+w`) |

`Space`, `Backspace` and `,z` in nvim do the same in VS Code and Android Studio, `,=` in VS Code ([vim
keys](vim-keys.md); VS Code goes to the previous editor group, as it doesn't track the last one).
A "–" cell means the layer has no such key. Where the reason isn't in the cell: tmux windows sit in a row, so
`[` / `]` and the numbers are their directions; a window is always full size (no zoom, resize or `=`); and
splitting and closing differ in letter from layer to layer (`,sv` / `cmd+d`, `,q` / `cmd+w`) because
`cmd+d` and `cmd+w` are the Mac's own keys for them, which Ghostty hands to tmux.
`C-Space` goes to tmux in every pane, nvim's too, so nvim's completion opens with `Tab` instead.
A picker with tabs above its list joins the `[` / `]` and `1`…`9` rows without a modifier, in normal mode:
the environments of `cmd+i` ([infra](infra.md#keys)).
`K` shows what the thing under the cursor is, as vim's `K` its documentation: a service's card in `cmd+i`.
Its tutor there is `A`, not `a`, which lists saved arrangements in the other pickers.
In zsh's completion list (fzf-tab), `[` / `]` go to the previous / next group of completions.
`[[` / `]]` go to the previous / next item of a reader, as vim's go from section to section: a row of the
list in mail and Slack, a command's prompt in tmux's copy mode and in the history `C-a v` opens in nvim.
In nvim, one letter is one area: `,` plus the letter acts on it, `;` plus the letter lists it. `,m` / `;m`
mark a file / list the marked ones (harpoon), `,n` / `;n` write a review comment / list them (`,n` on a task
in mail's or Slack's `todo` writes your note on it), `,g…` / `;g` act through git / list the branch's changed
files, `,@` / `;@` write a message / list a mailbox (mail, [himalaya](himalaya.md)), `,#` / `;#` write a
message / list a channel (Slack, [slack](slack.md)), in which mail's keys do the same: one verb each, `e` done
(read), `U` not done (unread), `s` a task (starred or saved for later, and read), and opening marks nothing,
so unread means not handled yet; `u` takes the last `e`, `s` or `U` back, as vim's `u` undoes (in mail also
`M` and `dd`, and a sent mail for the 10 seconds it waits; in Slack `dd` deletes your own message, asking
first, and `u` can't take that back, and `E` edits it), and `za` opens and folds what a row holds (a sidebar's
section, a thread or a run of mails in mail's list; a mail of a
thread or its quoted text in mail's reader), as vim's folds. The lessons reader (`:Lessons`,
[agent](agent.md#lessons-from-a-session)) has the same shape and vim's verbs: `a` adds a lesson, `cc`
rewords it first, `dd` drops it as it deletes a message, `u` takes the last one back, `q` closes. `,e` shows
the tree of the place you are in: the file tree in nvim, yazi in zsh and, in the tab of mail or Slack, the
sidebar of views and unread conversations (`l` or Enter opens, or switches a filter, `R` reads the counts
again, `q` closes, as in the file tree; `g/` there narrows a section as it narrows a list and stays, and `o`
switches a section to its next order, a key no other layer has, so it joins no family). `?` lists the keys,
searchable: `;?` in nvim (VS Code and Android Studio too), `C-a ?` in tmux, `g?` in fugitive's buffers, and
`?` in normal mode in every picker; in zsh, where you type commands rather than press keys, `;?` lists the
commands; `ctrl+/` shows / hides a picker's preview.

Decisions
---
- **One page for the principles, not sections of the README**: the README is the overview and the tutorial;
  the principles are what every change is checked against, so they get a page of their own that `docs/`,
  `CLAUDE.md` and the checks refer to.
- **"Exceptions say why" once, not as the last item of each principle**: it was the same rule three times,
  and the docs' principle had none. Stated once, it covers every principle, new ones too.
- **The picker belongs to "One tool per job"**, not to "Learn it once" or "One search away": those two keep
  what is theirs (its keys are vim's, state opens in a list) and point to the owner.
