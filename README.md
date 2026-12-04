dotfiles
===

A keyboard-driven macOS development setup for Apple silicon, built for working alongside coding agents.
Ghostty opens straight into tmux, tmux holds the shells, nvim sessions and agents (Claude Code, Codex, each in
its own window and git worktree), and one base16 colour scheme is shared by all of them. Around the agents sits
a harness layer they all share: instructions, hooks, skills, a sandbox and checks they run on their own work.

| Layer | Tool | Docs |
|---|---|---|
| Install and update | Homebrew (`Brewfile`), `setup_dotfiles`, `check_dotfiles` (also CI), `check_mac` | [setup](docs/setup.md) |
| Terminal | Ghostty | [ghostty](docs/ghostty.md) |
| Sessions, windows, panes | tmux + session picker | [tmux](docs/tmux.md) |
| Shell | zsh (no framework, vi mode), starship, atuin, zoxide, fnm, uv | [zsh](docs/zsh.md) |
| Fuzzy finding | fzf, fzf-tab, fd, bat, eza | [fzf](docs/fzf.md) |
| Editor | Neovim (lazy.nvim, LSP, treesitter, fzf-lua) | [nvim](docs/nvim.md) |
| Version control | git, delta, difftastic, fugitive (in nvim), gh, Secretive (SSH keys) | [git](docs/git.md) |
| AI agents | any coding CLI in its own tmux window and git worktree, Claude Code by default; one agent can ask another (`agent_ask`) | [agent](docs/agent.md) |
| Claude Code | the default agent tool: settings, hooks, status line, skills | [claude](docs/claude.md) |
| Codex CLI | a second agent tool, `agent --tool codex`: hooks, skills and instructions shared with Claude Code | [codex](docs/codex.md) |
| iOS and Android apps | nvim (sourcekit-lsp, xcodebuild.nvim; kotlin-lsp, Gradle) next to Xcode and Android Studio | [mobile](docs/mobile.md) |
| Vim keys everywhere | nvim's keys in VS Code (vim extension) and Android Studio (IdeaVim) | [vim-keys](docs/vim-keys.md) |
| Project environment | direnv: a project's `.envrc` sets `AWS_PROFILE`, `PATH` and other variables when you `cd` in | [direnv](docs/direnv.md) |
| AWS | aws CLI with SSO logins; Claude Code reads, can't change | [aws](docs/aws.md) |
| Google Cloud | gcloud, bq, gsutil on work Macs; Claude Code reads, can't change | [gcloud](docs/gcloud.md) |
| Containers | podman in a VM as `docker` and `docker compose`, no Docker Desktop | [podman](docs/podman.md) |
| Mail | himalaya CLI for Gmail and Posteo, read and written in nvim (`inbox`, `;@`), scripted from the shell | [himalaya](docs/himalaya.md) |
| Mail sync | neverest copies an account's mail to a local store that himalaya reads, so lists and messages open at once (Posteo first) | [neverest](docs/neverest.md) |
| Mail login | ortie signs in with OAuth where an organisation has turned app passwords off, and hands himalaya the token | [ortie](docs/ortie.md) |
| Slack | slackcli, logged in with the browser's session: what's unread, channels, threads and searches read and answered in nvim (`slack`, `;#`) with mail's keys | [slack](docs/slack.md) |
| Kubernetes deploys | argocd CLI: what's deployed, healthy, in sync | [argocd](docs/argocd.md) |
| Infrastructure | `cmd+i`: teams, their services with health (Kubernetes and Google Cloud), a service's pods or functions; logs, a shell, Argo CD, metrics, from Argo CD, Cloud Asset Inventory and CODEOWNERS | [infra](docs/infra.md) |
| GitHub | a watcher: notifications and a tmux mark for your pull requests' checks and reviews, mentions, comments | [github](docs/github.md) |
| Debugging | VS Code next to nvim (`,vo`), for backends and the web | [debugging](docs/debugging.md) |
| Colours | base16 scheme for nvim, Ghostty and everything else | [theme](docs/theme.md) |
| Window manager | AeroSpace (tiling, workspaces, SIP stays on) | [AeroSpace](docs/aerospace.md) |
| Design | the principles every key, file, page and change follows; which layer owns which modifier | [design](docs/design.md) |

Install from scratch
---
**Fork this repo first** and change at least the git identity in `config/git/.gitconfig`: it is set up for
one person.

```sh
git clone <your fork> ~/repos/dotfiles && cd ~/repos/dotfiles
./prepare-zsh-install.sh   # Homebrew, zsh, links ~/.zshrc, makes zsh the login shell
exec zsh
setup_dotfiles             # asks the Mac's name and kind once, then everything; rerun after `git pull`
```

Then follow [A new Mac](docs/setup.md#a-new-mac): Accessibility access, the SSH keys in Secretive and what
only this Mac needs. [docs/setup.md](docs/setup.md) also lists what each step does and every symlink.

How it is designed
---
Seven principles decide where every key, file, page and tool goes and how a change is made, so learning one
part of the setup teaches the rest. [design](docs/design.md) defines them:

- **Learn it once**: vim is the grammar, the key names the action and the modifier the layer, nvim is the
  reference.
- **One search away**: the file name says the kind and the folder the tool, each thing is defined in one
  place, and state you check opens in a list with a preview.
- **Same shape, every page**: every `docs/<tool>.md` has the same sections in the same order, and says what
  the config does, no less and no more.
- **One tool per job**: each job (terminals, editing, lists, projects, git) has one tool that owns it, and the
  others hand it over instead of doing it their own way; every list is the same picker.
- **Fits in one head**: each part is used from its edge (the comment that says how to call it, what it relies
  on), so a change, or an agent, needs to know one part and not the whole setup.
- **Safe to try**: a setup step can be run again, nothing deletes for good, and a change can be taken back.
- **A rule has a check**: `check_dotfiles`, fast enough for every commit, checks a rule, or the rule is listed
  as not checked.

Whatever can't follow one says why, where the rule would be looked up.

Each layer owns a modifier ([how the keyboard is split](docs/design.md#how-the-keyboard-is-split)), and a move
you know on one layer works on the others ([same key, every layer](docs/design.md#same-key-every-layer)).

Switching sessions and windows
---
| Key | Action |
|---|---|
| `cmd+j` | every session and window as tmux's tree, in fzf with a live preview; `j`/`k` move, `/` filters, `Enter` switches, `d` kills, `r` renames |
| `cmd+shift+j` | only the coding agents (Claude Code, Codex), most urgent first: their state, what each works on, a live preview of its screen |
| `cmd+g` | your pull requests and GitHub notifications, most urgent first: checks or the thread in the preview, Enter opens it |
| `cmd+shift+space` | the next agent that needs you, in any session: waiting ones first, then done ones; again for the one after |
| `cmd+k` | fuzzy-find a running session or a project directory, which becomes a session (`tm` outside tmux) |
| `cmd+[` / `cmd+]`, `cmd+1`…`9` | previous / next window, window by number |
| `cmd+0` / `cmd+shift+0` | back to the last window / session |
| `cmd+r` / `cmd+shift+r` | rename the window / session |

More in [tmux](docs/tmux.md#keys).

A typical day
---
1. Open Ghostty: you land in the tmux session `main`, exactly as you left it, even after a reboot.
2. `cmd+k`, type part of a project name: a tmux session for that directory opens (or is reused).
3. `vim .` in one window, `cmd+d` for a shell next to it, `C-h`/`C-l` to move between them.
4. `agent fix-login "the login form rejects valid emails"` starts Claude Code in its own worktree and
   window; its state shows on the window, the session and the status bar: waiting for you, done, working.
5. `agent_review fix-login` puts a reviewer beside it; `agent_land fix-login` rebases, checks and merges the
   finished work.

Repository layout
---
```
Brewfile                  every package and app, commented by purpose
prepare-zsh-install.sh    first-run bootstrap (bash, before zsh exists)
.zshrc                    sources zsh/*; everything else is linked from config/
zsh/                      shell config, aliases, functions/<tool>.zsh (setup_dotfiles: functions/setup.zsh), bin/ (agent_ask)
config/atuin/             shell history search
config/direnv/            direnv: quiet loading, a warning for a slow .envrc
config/btop/              btop: vim keys, the terminal's colours
config/himalaya/          mail: the Gmail and Posteo accounts' shared settings (addresses and logins are per Mac)
config/neverest/          mail sync: the synced accounts' shared settings (logins are per Mac)
config/ortie/             mail login: Google's OAuth settings and where the token is kept (the client is per Mac)
config/readline/          vi mode in REPLs (inputrc for GNU readline, editrc for libedit)
config/fzf/               fzf.zsh: fzf and fzf-tab configuration, the zsh pickers; fzfrc: the look and keys every fzf reads
config/glow/              mdv's Markdown style
config/ghostty/           Ghostty config and the generated base16 theme
config/tmux/              tmux.conf and the pickers (sessions, windows, agents, paste buffers)
config/nvim/              Neovim: one directory per plugin under lua/user/
config/starship/           starship: the prompt
config/git/.gitconfig     git
config/ssh/config         ssh: Secretive agent, which key for which host
config/aerospace/         window manager
config/vscode/            VS Code, the debugger: settings (with nvim's keys) and the extensions to install
config/ideavim/           nvim's keys in Android Studio (IdeaVim)
config/agent/             shared by every agent tool: hooks, skills, global instructions (AGENTS.md)
config/claude/            Claude Code: settings, global CLAUDE.md, status line
config/codex/             Codex CLI: hooks.json and command rules (the scripts are in config/agent)
config/machine/           templates for this Mac's own files in ~/.config/dotfiles
docs/                     this documentation
.githooks/                reload the live setup after a pull, rebase or branch switch
.github/                  CI: check_dotfiles and the fresh-Mac rehearsal
checks/                   check_dotfiles: the checks run before a commit and on CI; mutate tests them;
                          fresh_mac rehearses a new Mac; links_diagram draws the links in docs/setup.md
CLAUDE.md                 instructions for Claude Code working on this repo
```

The same repo serves any number of Macs, e.g. one for home and one for work. What only one Mac needs (work email,
work plugins for Claude Code, extra packages, shell settings) lives outside the repo in `~/.config/dotfiles`,
see [setup](docs/setup.md#several-macs). Secrets go in files that are gitignored and loaded when
present: `zsh/.private` (shell, e.g. tokens) and `config/nvim/lua/user/hidden/init.lua` (nvim).
