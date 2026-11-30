direnv
===

A project sets its own environment: `cd` into it and its `AWS_PROFILE`, `PATH` additions and variables are
there; `cd` out and they're gone. Nothing to remember, and no variable left over in the wrong project.

What it is
---
- **An `.envrc` per project.** A plain shell file in the project's root. direnv's hook, which zsh runs at each
  prompt, looks for one in the current directory and its parents, loads it when you enter and unloads
  exactly what it set when you leave.
- **Allowed once.** An `.envrc` is code, so direnv runs nothing until you say so with `direnv allow`, and asks
  again when the file changes. A cloned repository can't run anything on `cd`.
- **Only the environment.** direnv sets variables and `PATH`; it doesn't pick node or python versions. fnm
  keeps those (it switches on `cd` from `.node-version`, [zsh](zsh.md#switching-language-versions)), uv keeps
  python.
- **A personal part stays out of git.** A project often commits its `.envrc`. What is yours (a profile name,
  a token) goes in `.envrc.local`, which git ignores in every repo (`config/git/ignore`), and the committed
  file loads it with one line.

Once per Mac
---
`setup_direnv`, which `setup_dotfiles` runs; it needs `setup_brew` first. Then `exec zsh`, so the hook is
loaded.

Setting up a project
---
In the project's root, which is yours to edit; the repo here never writes into a project.

```sh
# .envrc
export AWS_PROFILE=my-account      # docs/aws.md: the profile from ~/.aws/config
PATH_add bin                       # ./bin on PATH, only in here
source_env_if_exists .envrc.local  # your own, uncommitted part
```

`direnv allow` loads it. `AWS_PROFILE` is then set while you're in the project, so `aws` needs no
`--profile` there ([aws](aws.md)).

A project that commits its `.envrc` without the last line needs it added once, or you keep your own values
in a file that project already ignores: this repo never edits a project.

Commands
---
| Command | What it does |
|---|---|
| `direnv allow` | trusts this directory's `.envrc` as it is now and loads it |
| `direnv deny` | stops trusting it, and unloads it |
| `direnv edit` | opens `.envrc` in `$EDITOR` (nvim) and allows it when you save |
| `direnv reload` | loads it again, e.g. after editing `.envrc.local`, which direnv also watches |
| `direnv status` | which `.envrc` is loaded, and whether it is allowed |
| `direnv exec <dir> <cmd>` | runs one command with that directory's environment, from any shell |
| `direnv version` | |

Config
---
| Part | Where | What it does |
|---|---|---|
| `direnv` formula | `Brewfile` | the command |
| the hook | `zsh/.zshdefault`, `cached_eval direnv direnv hook zsh` | runs direnv at each prompt; cached like the other tools' init scripts, so it adds nothing to start-up |
| `setup_direnv` | `zsh/functions/direnv.zsh` | links `~/.config/direnv/direnv.toml` |
| `direnv.toml` | `config/direnv/direnv.toml` | `hide_env_diff`: no list of every variable on each `cd`; `warn_timeout`: a warning when an `.envrc` takes longer than 5 s |
| `.envrc.local`, `.direnv/` | `config/git/ignore` | ignored in every repo: your personal part, and direnv's cache (`layout`) |
| allowed files | `~/.local/share/direnv/allow` | which `.envrc` you trusted; not in the repo |

`check_dotfiles` fails when `.envrc.local` or `.direnv/` stop being ignored.

To look out for
---
- **Claude Code's shell doesn't load it.** Claude's Bash tool runs each command from a snapshot of your
  shell, and zsh's prompt hooks, which direnv uses, don't run there ([claude](claude.md#to-look-out-for)).
  So an agent's `aws` or `terraform` runs without the project's `AWS_PROFILE`. Have it run
  `direnv exec . <command>`; the same works for scripts and cron. An agent in its own worktree
  (`agent`) is in a new directory: `direnv allow` there once, since an allow belongs to a path.
- **`direnv: error … is blocked`**: the `.envrc` is new or changed. Read it, then `direnv allow`.
- **A variable doesn't disappear when you leave**: direnv only unsets what the `.envrc` set. Something the
  shell exported itself, or a variable you exported by hand, stays.
- **A slow `.envrc` freezes the prompt** (a login, a network call): direnv waits for it and warns after 5 s.
  Keep it to exports; `layout` and `use` helpers cache their work in `.direnv/`.
- **Secrets in a committed `.envrc`**: don't; they go in `.envrc.local`.
- **The hook is cached**: after `brew upgrade direnv` the cached script refreshes by itself (see
  [zsh](zsh.md#measuring-start-up)); `exec zsh` if a shell was open meanwhile.

Decisions
---
- **direnv, not mise.** mise would also set a project's environment, but it brings node and python versions
  with it, which fnm and uv already own ("One tool per job", [design](design.md)). direnv does only the
  environment.
- **A hook, not `cd` wrapping**: the hook also covers `pushd`, `z`, `zi` and tmux opening a pane in a
  project, which a `cd` alias wouldn't.
- **`.envrc.local`, not a global file per project**: it sits where the project is, moves with it and is
  found by anyone reading the `.envrc`. Git's global ignore keeps it out of commits without touching any
  project's `.gitignore`.
- **`hide_env_diff`**: the list of variables on every `cd` is noise once the `.envrc` is yours; `direnv
  status` shows it on request.
