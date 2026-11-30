#!/usr/bin/env zsh
# Shell functions for git (config/git, docs/git.md). Sourced by .zshrc with the rest of zsh/functions/*.zsh;
# each function's comment says what it does.

# setup_git: links ~/.gitconfig and the global gitignore, and turns on this repo's hooks (.githooks), which
# run reload_dotfiles after a pull, rebase or branch switch.
function setup_git() {
  keep_real "$HOME/.gitconfig" &&
    ln -sfn "$real_script_dir/config/git/.gitconfig" "$HOME/.gitconfig" || return
  mkdir -p "$HOME/.config/git"
  keep_real "$HOME/.config/git/ignore" &&
    ln -sfn "$real_script_dir/config/git/ignore" "$HOME/.config/git/ignore" || return
  git -C "$real_script_dir" config core.hooksPath .githooks
}

# gsw [branch]: switch branch. With a name, as `git go`: switch to it, creating it if needed. Without one, pick
# a local or remote branch, newest commit first, with its log as the preview; a remote one is checked out as
# a tracking branch (git switch's guess). Typing filters the names only, not the subjects.
function gsw() {
  (( $# )) && { git go "$1"; return }
  source $_fzf_picker
  local branch
  branch=$(git for-each-ref --sort=-committerdate --format=$'%(refname:short)\t%(refname:short)\t\e[90m%(committerdate:relative) · %(subject)\e[0m' \
      --exclude 'refs/remotes/*/HEAD' refs/heads refs/remotes |
    picker branches --insert --with-nth $'{2}\t{3}' --nth 1 --tabstop 2 \
      --header 'type to filter (branch names), jj for j/k · Enter switches · Esc quits' \
      --preview 'git log --oneline --graph --color=always -20 {1}' --preview-window $picker_preview) || return
  branch=${branch%%$'\t'*}
  # a remote branch: switch to the local one of that name, which git creates tracking the remote
  git show-ref --verify --quiet refs/heads/$branch || [[ $branch != */* ]] || branch=${branch#*/}
  git switch $branch
}

# greview: the files this branch changes since it left the default branch, committed or not, in nvim's ;g
# picker (config/nvim/lua/user/git/changes.lua): Enter opens one beside its old side to read and comment on
# (,n), M-p sends the comments to the agent; Esc quits nvim again. zsh's ;g in normal mode runs it.
function greview() {
  git rev-parse --show-toplevel > /dev/null || return
  nvim +'lua require("user.git.changes").pick({ quit = true })'
}

# gfix: commit what's staged as a fixup of a commit picked from those not yet on the upstream (or on main,
# where there's no upstream), with the commit as the preview. `git rebase -i --autosquash <base>` folds it in.
function gfix() {
  git diff --cached --quiet && { print -u2 "gfix: nothing staged"; return 1 }
  source $_fzf_picker
  local base commit
  base=$(git rev-parse --abbrev-ref --symbolic-full-name @{upstream} 2> /dev/null)
  [[ -n $base && $(git rev-list --count $base..HEAD) -gt 0 ]] || base=$(git merge-base HEAD origin/main 2> /dev/null || git merge-base HEAD main)
  commit=$(git log --format=$'%H\t%h %s \e[90m%cr\e[0m' $base..HEAD |
    picker fixup --insert --header 'type to filter, jj for j/k · Enter makes the fixup · Esc quits' \
      --preview 'git show --stat --patch --color=always {1}' --preview-window $picker_preview) || return
  git commit --fixup ${commit%%$'\t'*}
}

# gpush: pushes the current branch to origin. The first time with `-u origin HEAD` (so it tracks), later a
# plain `git push`; never forced. On the default branch it pushes only when origin's is an ancestor of it
# (pushing it after gland is normal); a diverged one stops and says to pull. Pushing asks for Touch ID.
function gpush() {
  local branch=$(git branch --show-current)
  [[ -n $branch ]] || { print -u2 "gpush: not on a branch"; return 1 }
  local main
  main=$(_agent_main) || return
  if [[ $branch == $(_agent_default $main) ]] &&
    git rev-parse -q --verify refs/remotes/origin/$branch > /dev/null &&
    ! git merge-base --is-ancestor origin/$branch HEAD; then
    print -u2 "gpush: $branch has diverged from origin/$branch; pull it first (never forced)"
    return 1
  fi
  if git rev-parse -q --verify @{upstream} > /dev/null 2>&1; then
    git push
  else
    git push -u origin HEAD
  fi
}

# gland [--no-check] [branch]: lands your own branch (the current one by default) on the default branch in one
# go, as agent_land does for an agent's, instead of rebase, checks, switch, merge --ff-only and branch -d by
# hand. Stops at the first step that fails and says why:
# 1. nothing uncommitted, the branch isn't checked out in another worktree (an agent's is agent_land's) and the
#    local default branch isn't behind origin's, since you push it afterwards
# 2. the branch is rebased onto the default branch; a conflict undoes the rebase and stops
# 3. the command in `git config agent.check` runs (as for agent_land); without one it stops, --no-check skips
# 4. the checkout moves to the default branch, which is fast-forwarded to the branch; the branch is deleted
# It never pushes: `gpush` does, on the default branch. Shares its rebase and check step with agent_land
# (_agent_rebase_check in zsh/functions/agent.zsh).
function gland() {
  local check=1
  [[ $1 == --no-check ]] && { check=0; shift }
  local main
  main=$(_agent_main) || return
  local default=$(_agent_default $main) here=$(git branch --show-current) cmd
  local branch=${1:-$here}
  [[ -n $branch ]] || { print -u2 "gland: not on a branch; name one: gland [--no-check] <branch>"; return 1 }
  [[ $branch != $default ]] || { print -u2 "gland: $branch is the default branch"; return 1 }
  git rev-parse -q --verify refs/heads/$branch > /dev/null || { print -u2 "gland: no branch $branch"; return 1 }
  # where each branch is checked out: one (or the default branch) out in another worktree can't be switched to
  local top=$(git rev-parse --show-toplevel) line dir
  for line in ${(f)"$(git worktree list --porcelain)"}; do
    [[ $line == worktree\ * ]] && dir=${line#worktree }
    [[ ${dir:A} == ${top:A} ]] && continue
    [[ $line == "branch refs/heads/$branch" ]] &&
      { print -u2 "gland: $branch is checked out in $dir; land it there (an agent's: agent_land)"; return 1 }
    [[ $line == "branch refs/heads/$default" ]] &&
      { print -u2 "gland: $default is checked out in $dir; land from there"; return 1 }
  done
  if [[ -n $(git status --porcelain) ]]; then
    print -u2 "gland: uncommitted changes; commit or stash them first:"
    git status --short >&2
    return 1
  fi
  _agent_not_behind $main $default || return
  if (( check )); then
    cmd=$(git config agent.check)
    [[ -n $cmd ]] || {
      print -u2 "gland: no checks set for this repo: git config agent.check '<command>', or gland --no-check"
      return 1
    }
  fi
  if ! git merge-base --is-ancestor $branch $default; then
    [[ $branch == $here ]] || git switch -q $branch || return
    _agent_rebase_check $top $branch $default "$cmd"
    case $? in
      0) ;;
      2) print -u2 "rebase $branch onto $default yourself and fix the conflicts, then land again"; return 1 ;;
      3) print -u2 "checks failed on $branch (rebased onto $default); fix them, then land again"; return 1 ;;
      *) return 1 ;;
    esac
  fi
  local count=$(git rev-list --count $default..$branch)
  git switch -q $default && git merge -q --ff-only $branch || return
  git branch -d $branch || return
  (( count )) && print "landed $count commit${${count:#1}:+s} from $branch on $default; gpush pushes it" ||
    print "$branch was already in $default"
}

# _gland: completion for gland: its flag and the local branches
function _gland() {
  _arguments '--no-check[land without the checks]' \
    '1:branch:{ compadd -- ${(f)"$(git for-each-ref --format="%(refname:short)" refs/heads 2> /dev/null)"} }'
}
# only once completion is set up (compdef exists before compinit has made _comps, e.g. in a script)
if (( $+functions[compdef] && $+_comps )); then
  compdef _gland gland
fi
