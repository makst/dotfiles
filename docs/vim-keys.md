Vim keys everywhere
===

nvim's keys are the reference: the editors and tools next to it get the same keys, as far as each one can.
VS Code (the vim extension) and Android Studio (IdeaVim) get nvim's leader `,`, `jj`, the `;` pickers and
the `,` mappings, set in files in this repo. Xcode gets them through ShadowVim, which runs nvim behind its
editor; keys that need a picker, a split or LSP press Xcode's own shortcut for the same action. The shell,
Claude Code's prompt, tmux and the TUIs use vim keys too.

Adding a key
---
1. Bind it in nvim, in the plugin's `keymaps.lua` under `config/nvim/lua/user/` (see [nvim](nvim.md)).
2. In the same commit, add it to VS Code (`config/vscode/settings.json`, `vim.*`), Android Studio
   (`config/ideavim/ideavimrc`) and Xcode (`config/nvim/lua/user/shadowvim/keymaps.lua`, only if it needs an
   Xcode shortcut: plain nvim keys reach Xcode on their own) when the IDE has a matching action. In Android
   Studio, `:action` (or the IdeaVim icon in the status bar → Track Action IDs) shows the action ids.
3. Add a row to [Shared keys](#shared-keys), or to [Not shared](#not-shared) with the reason.

Keys
---
### Shared keys

`·` means the IDE's own behaviour, no mapping needed; `–` means it doesn't have it.

| Key | Does | nvim | VS Code | Android Studio | Xcode |
|---|---|---|---|---|---|
| `jj` | leave insert mode (zsh, Claude Code, readline REPLs and the fzf pickers too) | ✓ | ✓ | ✓ | – (Insert mode is Xcode's) |
| `,` | leader | ✓ | ✓ | ✓ | ✓ |
| `x` | delete a character without yanking it | ✓ | ✓ | ✓ | ✓ |
| yank / paste | system clipboard | ✓ | ✓ | ✓ | ✓ |
| `m` | jump anywhere on screen by label | flash | easymotion (2 chars) | AceJump | – |
| `ys` `ds` `cs`, `S` | surround | ✓ | ✓ | ✓ | ✓ |
| `gc` / `gcc` | comment | ✓ | · | ✓ | ✓ (⌘/) |
| `C-h/j/k/l` | to the split left/down/up/right | ✓ (and tmux panes) | ✓ | ✓ | ✓ (the editor that way) |
| `Space` | to the next split, cycling | ✓ | ✓ | ✓ | ✓ |
| `Backspace` | back to the last split | ✓ | ✓ (the previous group) | ✓ | – |
| `;f` | find a file | ✓ | ✓ (quick open) | ✓ (go to file) | ✓ (Open Quickly) |
| `;g` | the branch's changed files, to review | ✓ (since the default branch, committed or not) | ✓ (Source Control: uncommitted only) | ✓ (Commit window: uncommitted only) | ✓ (Source Control navigator) |
| `;r` / `;s` | grep the project / the word under the cursor | ✓ | ✓ | ✓ | ✓ (Find in Workspace / Find Selected Symbol) |
| `;b` | open files, most recent first | ✓ | ✓ | ✓ | – |
| `;d` / `;w` | symbols in this file / in the project | ✓ | ✓ | ✓ | ✓ (document items / Open Quickly) |
| `;e` | diagnostics | ✓ | ✓ (Problems) | ✓ (Problems) | ✓ (Issue navigator) |
| `;?` | the keys, searchable | ✓ (every key with a desc) | ✓ (Keyboard Shortcuts, VS Code's own, not the vim ones) | ✓ (`:map`, the vim ones, a plain list) | – |
| `;p` | projects | – (a tmux session each: `cmd+k`) | ✓ (recent) | ✓ (recent) | – |
| `gd` / `gr` | definition / references | ✓ | · / ✓ | ✓ | ✓ |
| `ga` | code actions / quick fix | ✓ | ✓ | ✓ | ✓ |
| `,rn` | rename | ✓ | ✓ | ✓ | ✓ (Edit All in Scope: this file only) |
| `]d` / `[d` | next / previous diagnostic | ✓ | ✓ | ✓ | ✓ |
| `,hd` / `,hs` | hover docs / signature | ✓ | ✓ | ✓ | ✓ / – |
| `,e` / `,f` | file tree / this file in it | ✓ | ✓ | ✓ | ✓ |
| `,w` / `,q` | save / close | ✓ | ✓ | ✓ | ✓ |
| `,bd` | close buffer | ✓ | ✓ | ✓ | ✓ (the tab) |
| `]b` / `[b` | next / previous buffer | ✓ | ✓ | ✓ | ✓ (tabs) |
| `,bb` | the previous buffer | ✓ | ✓ | – | ✓ (back) |
| `,sv` / `,ss` | split side by side / stacked | ✓ | ✓ | ✓ | ✓ |
| `,z` | zoom the split, and back | ✓ | ✓ | ✓ | ✓ |
| `,=` | make all splits equal | ✓ | ✓ | – | – |
| `,so` | outline | ✓ | ✓ | ✓ | ✓ (document items) |
| `,sr` | search and replace in the project | ✓ | ✓ | ✓ | ✓ |
| `,xx` | all diagnostics | ✓ | ✓ | ✓ | ✓ |
| `,re` | reload the config | ✓ | – | ✓ | ✓ |

### Debugging

These exist in the IDEs only: nvim has no debugger (its `,d` is free apart from `,dt` / `,do` for diff).

| Key | Does | VS Code | Android Studio | Xcode |
|---|---|---|---|---|
| `,db` | toggle a breakpoint | ✓ | ✓ | ✓ |
| `,ds` | start debugging | ✓ | ✓ | ✓ |
| `,dc` | continue | ✓ | ✓ | ✓ |
| `,dn` / `,di` / `,du` | step over (next) / into / out | ✓ | ✓ | ✓ |
| `,dx` | stop | ✓ | ✓ | ✓ |

In Android Studio, `,ar` runs the app and `,ax` stops it, like nvim's `,a` keys. In Xcode, `,ib` builds, `,ir`
runs, `,it` tests and `,ix` stops, like nvim's `,i` keys.

### Not shared

- **`H` `J` `K` `L`** walk the syntax tree in nvim (treewalker); the IDEs keep vim's meaning (top of screen,
  join lines, …).
- **Harpoon** (`;m`, `;j`, `;k`, `,m`), code tours (`;o`, `;l`) and review comments (`,n`, `;n`), git
  (`,g…`), terminals (`,tt`, `,tm`), mail (`;@`, `,@`, [himalaya](himalaya.md#keys)), Slack (`;#`, `,#`,
  [slack](slack.md#keys)) and `,ao` / `,io` / `,vo`, which open the IDEs, stay in nvim; the IDEs map their
  own run and build keys ([Debugging](#debugging)).

Config
---
How each tool gets its vim keys:

- **VS Code**: the vim extension (`vscodevim.vim`, installed by `setup_vscode`), configured in
  `config/vscode/settings.json`. Keys VS Code itself wants (`cmd+…`) still work.
- **Android Studio**: IdeaVim and AceJump, installed by `setup_ideavim` (Android Studio closed), which also
  links `~/.ideavimrc`. `C-h/j/k/l` go to IdeaVim rather than the IDE's own shortcuts. After editing the
  file, `,re` reloads it.
- **Xcode**: [ShadowVim](https://github.com/mickael-menu/ShadowVim) runs nvim in the background and keeps
  Xcode's editor in sync with it, so motions, operators, text objects, macros and `.` are nvim's own. It loads
  `config/nvim/init.lua`, which sees `g:shadowvim` and loads `user/shadowvim/` instead of the full config:
  nvim's options and plain keys, nvim-surround, and keys that press Xcode's shortcuts
  (`user/shadowvim/keymaps.lua`). Nothing nvim draws reaches Xcode (no pickers, flash labels or command
  line), so `/`, `n` and `N` use Xcode's find bar. ⌘ keys go straight to Xcode; `:w` does nothing, save with
  `,w` or ⌘S. Installed by hand (see [mobile](mobile.md#once-per-mac)).
- **zsh**: vi mode, `jj` leaves insert mode. In normal mode nvim's find keys work too: `;f` / `;a` files, `;g`
  changed files, `;r` grep, `;p` projects, `,gs` git status, `,e` yazi, and `;?` lists the shell's commands
  as nvim's lists its keys (see [zsh](zsh.md#vi-mode)).
- **fzf pickers** ([all of them](tmux.md#pickers)): a normal mode with `j`/`k`, `g`/`G`, `/` to filter and
  `jj` back from typing (see [tmux](tmux.md#picker-keys)).
- **Claude Code**: the prompt is in vim mode (`editorMode` in `config/claude/settings.json`), `jj` leaves
  insert mode (`vimInsertModeRemaps`). Motions, operators and text objects work; no other mappings. In
  normal mode, `j`/`k` at the first or last line go through earlier prompts, and `/` searches them.
- **Codex CLI**: the prompt has a vim mode, on at start (`tui.vim_mode_default` in
  `config/codex/config.toml`) and toggled with `/vim`: motions, operators and text objects work. Leaving typing
  is `Esc`; `jj` isn't set, since Codex's keymap (`tui.keymap.*`) names actions, not key sequences. Its
  external-editor action opens `$EDITOR`, nvim.
- **tmux**: copy mode uses vi keys, `v` selects, `y` copies, `[[` / `]]` go from prompt to prompt (see
  [tmux](tmux.md#copy-and-paste)); `C-h/j/k/l` cross into nvim.
- **AeroSpace**: `alt+h/j/k/l` move between windows (see [AeroSpace](aerospace.md)).
- **REPLs**: vi mode in everything that reads a line with GNU readline (bash, psql; `config/readline/inputrc`,
  with `jj`) or libedit (sqlite3, lldb, python; `config/readline/editrc`, Esc only: libedit can't wait for
  the second `j`, so a `j` before any other letter would be lost). Python runs its basic REPL
  (`PYTHON_BASIC_REPL=1`, `zsh/.exports`).
- **atuin** (`atuin search -i`; `C-r` is a picker): `keymap_mode = "auto"` in `config/atuin/config.toml`,
  vi keys starting in the mode the shell is in.
- **glow** (`mdv`): its pager is `less` (`PAGER` in `zsh/.exports`), so `j`/`k`, `/` and `q`.
- **btop**: `vim_keys` in `config/btop/btop.conf`: `h/j/k/l`, `g`/`G` move in lists; help and kill move to
  `H` and `K`.
- **fugitive** (`gs`, `,gs`): its status, blame and log are nvim buffers, so all of vim's keys; its own (`s`,
  `u`, `cc`, …) are listed by `g?`.
- **yazi, less, man**: `j`/`k`, `/` to search, out of the box.

To look out for
---
- Claude Code's `/config` → Editor mode turns vim mode off only until the next `claude` start, which merges
  the repo's `editorMode` back in ([claude](claude.md#how-settingsjson-is-merged)); to change it for good,
  change it in `config/claude/settings.json`.
- In REPLs that use libedit, `jj` doesn't leave insert mode: libedit can't wait for the second `j`.
- node's REPL has no vi mode.
- **Xcode**: `jj` doesn't leave insert mode: ShadowVim hands Insert mode to Xcode (for its completion and
  indentation), so imaps never run. `:` and `/` typed in nvim work but aren't shown; `:` commands run blind.
  A key that misbehaves: the 🅽 menu bar icon → Reset (⌃⌥⌘⎋). The Xcode shortcuts are its defaults; a
  changed one in Xcode's Key Bindings breaks the key here.
- ShadowVim waits for a VimEnter autocmd it registers before the config runs: an `autocmd!` at start (or
  anything else that clears autocmds) means it never attaches to Xcode, with no error. `,re` skips the clear
  in ShadowVim for the same reason.
- ShadowVim's config turns netrw off: for a Swift package Xcode sometimes names the package folder as the
  document, netrw opens that read-only, and ShadowVim fails with "Buffer is not 'modifiable'" on every sync.
- ShadowVim's last release is from July 2023 (Xcode 14); it works on Xcode 27 so far, but it may break with
  an Xcode update.

Decisions
---
- **Python's basic REPL**: from 3.13 on, Python's own REPL ignores `~/.editrc`; the basic one has vi keys, but
  no colours or multi-line editing.
