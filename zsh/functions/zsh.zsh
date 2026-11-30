#!/usr/bin/env zsh
# Shell functions for the shell itself and its language versions (docs/zsh.md). Sourced by .zshrc with the
# rest of zsh/functions/*.zsh; each function's comment says what it does.

# timezsh [shell]: shell start-up time (default: $SHELL), measured with hyperfine; zsh-bench
# (https://github.com/romkatv/zsh-bench) measures input lag too
timezsh() {
  hyperfine --warmup 3 --shell=none "${1-$SHELL} -i -c exit"
}

# _usage: Tab completion for a command with none of its own (zsh's -default-, set in zsh/.zshdefault): a
# script's subcommands and flags from the usage lines at its top, each subcommand with its line's description.
# Every script here starts that way: `# Usage: name …`, more forms on the indented `#` lines below, a
# description after two spaces (or `# name …: description` on line 2). It reads the script, never runs it:
# `name --help` would run a script that doesn't know --help (review.sh would start a review). After a flag
# followed by <arg>, past the first word, and for anything that isn't a script with usage lines: files, as
# zsh's own _default.
function _usage() {
  setopt local_options extended_glob
  local cmd=${words[1]/#\~/$HOME} name=${words[1]:t} file line body rest spec desc
  [[ $cmd == */* ]] && file=$cmd || file=${commands[$cmd]}
  local -a specs descs
  local -i n=0 inblock=0
  [[ -f $file && -r $file ]] && while (( ++n <= 40 )) && IFS= read -r line; do
    if (( n == 1 )); then [[ $line == '#!'* ]] && continue || break; fi
    [[ $line == '#'* ]] || break
    body=${line#\#}
    if [[ $body == ' Usage: '* ]]; then inblock=1 rest=${body# Usage: }
    elif (( inblock )) && [[ $body == '  '* ]]; then rest=${body##[[:space:]]#}
    elif (( inblock )); then break
    elif (( n == 2 )); then rest=${body# }
    else continue
    fi
    # a form of another command in the same header (agent_ask_edit in agent_ask's) is skipped
    [[ $rest == "$name" || $rest == "$name"[[:space:]]* ]] || continue
    rest=${rest#"$name"}
    if [[ $rest == [[:space:]][[:space:]]* ]]; then spec= desc=${rest##[[:space:]]#}
    else
      spec=${${rest##[[:space:]]#}%%[[:space:]][[:space:]]*}
      desc=${${${rest##[[:space:]]#}#"$spec"}##[[:space:]]#}
      [[ -z $desc && $spec == *': '* ]] && desc=${spec#*: } spec=${spec%%: *}
    fi
    specs+=("$spec") descs+=("$desc")
  done < $file
  if (( ! $#specs )); then
    # a CLI carapace knows (Brewfile; ~560, claude among them): its completion, loaded the first time. The
    # script carapace prints completes at once when sourced here and compdefs itself for the next Tab.
    if (( $+commands[carapace] )); then
      (( $+_usage_carapace )) || typeset -ga _usage_carapace=(${(f)"$(carapace --list | jq -r 'keys[]')"})
      (( ${_usage_carapace[(Ie)$name]} )) && { eval "$(carapace $name zsh)"; return }
    fi
    _default "$@"
    return
  fi

  # Each form: its first word (a subcommand, a|b, or a flag), optional when in [ ], then its flags; a flag
  # followed by <…> takes an argument. The first word typed picks the forms whose first word it is.
  local -a toks subs opts typed=(${words[2,CURRENT-1]})
  local -A argflag
  local i j t lead next
  local -i optional
  for (( i = 1; i <= $#specs; i++ )); do
    toks=(${=specs[i]})
    lead=${toks[1]//[\[\]]/} optional=0
    [[ ${toks[1]} == '['* || -z $lead || $lead == '<'* ]] && optional=1
    if (( CURRENT == 2 )); then
      [[ -n $lead && $lead != '<'* ]] && for t in ${(s:|:)lead}; do subs+=("${t//:/\\:}${descs[i]:+:${descs[i]}}"); done
    elif (( ! optional )) && [[ -z ${(M)${(s:|:)lead}:#${words[2]}} ]]; then
      continue
    fi
    for (( j = 1; j <= $#toks; j++ )); do
      t=${${toks[j]//[\[\]]/}%%[=<]*} next=${toks[j+1]//[\[\]]/}
      [[ $t == -[-[:alnum:]]* ]] || continue
      [[ $next == '<'* ]] && argflag[$t]=1
      (( j == 1 )) && continue   # the form's first word, offered above
      (( CURRENT == 2 && ! optional )) && continue
      (( ${typed[(Ie)$t]} )) || opts+=("$t")
    done
  done
  (( CURRENT > 2 && $+argflag[${words[CURRENT-1]}] )) && { _files; return }
  # in one _tags loop: _describe and _files each claim a tag, and outside a loop only the first one shows
  local ret=1
  opts=(${(u)opts})
  _tags commands options files
  while _tags; do
    (( $#subs )) && _requested commands && _describe -t commands 'subcommand' subs && ret=0
    (( $#opts )) && _requested options && _describe -t options 'option' opts && ret=0
    (( CURRENT > 2 )) && _requested files && _files && ret=0
    (( ret )) || break
  done
  return ret
}

# zi [words…]: pick among the directories zoxide knows (matching the words, most used first) and change into
# the one picked. Replaces zoxide's own zi (zsh/.zshdefault loads it first), which runs a plain fzf: this one
# is the picker's (config/tmux/picker.zsh), with the same keys as every other list, and a tree preview.
function zi() {
  local dir
  source $_fzf_picker
  dir=$({ for dir in ${(f)"$(zoxide query --list -- "$@")"}; print -r -- "$dir"$'\t'"${dir/#$HOME/~}" } |
    picker directories --insert --header 'type to filter, jj for j/k · Enter goes there · Esc quits' \
      --preview 'eza --tree --level=2 --color=always --icons=always {1}' --preview-window $picker_preview) || return
  __zoxide_cd "${dir%%$'\t'*}"
}

# zsh_commands: every command this setup defines (functions and aliases in the shell's files, this Mac's
# ~/.config/dotfiles/zshrc and zsh/.private included, and the scripts in zsh/bin), one per line, sorted:
# "name<tab>shown<tab>file<tab>line<tab>first comment line". "shown" is the name and the first line of the
# comment above it, which is its usage line, dimmed; a run of aliases under one comment shares it. Names
# starting with _ and zle widgets (*-widget) are left out: you don't type them. Read from the files, not the
# running shell, so it works in any shell. The list of `;?` in zsh's normal mode (commands-widget in
# config/fzf/fzf.zsh).
function zsh_commands() {
  setopt local_options bare_glob_qual
  local -a files=($real_script_dir/.zshrc $real_script_dir/zsh/{.exports,.zshdefault,.aliases,.private}(N)
    $real_script_dir/zsh/functions/*.zsh(N) $real_script_dir/config/fzf/fzf.zsh
    $real_script_dir/config/tmux/picker.zsh ~/.config/dotfiles/zshrc(N) $real_script_dir/zsh/bin/*(N))
  awk '
    function emit(name, line) {
      if (name ~ /^_/ || name ~ /-widget$/) return
      d = desc; sub(/^# */, "", d); sub(/^Usage: */, "", d)
      if (index(d, name) == 1 && substr(d, length(name) + 1, 1) ~ /^[ :]?$/) d = substr(d, length(name) + 1)
      sub(/^:? */, "", d)
      printf "%s\t%-18s \033[90m%s\033[0m\t%s\t%d\t%d\n", name, name, d, FILENAME, line, start ? start : line
    }
    FNR == 1 { start = 0; desc = ""; alias = 0 }
    /^#!/ { next }
    # a script in zsh/bin: its name, and the comment under the shebang
    FILENAME ~ /\/zsh\/bin\// { if (FNR == 2 && /^#/) { start = 1; desc = $0; n = FILENAME; sub(/.*\//, "", n); emit(n, 2) } nextfile }
    # a comment right after an alias starts a new block
    /^#/ { if (alias) { start = 0; alias = 0 }; if (!start) { start = FNR; desc = $0 }; next }
    /^function [A-Za-z_]/ { n = $2; sub(/\(.*/, "", n); emit(n, FNR); start = 0; next }
    /^[A-Za-z_][A-Za-z0-9_-]*\(\)/ { n = $0; sub(/\(.*/, "", n); emit(n, FNR); start = 0; next }
    # an alias keeps the comment for the next one: a group of aliases has one comment
    /^(alias |\[\[.*&& alias )/ { n = $0; sub(/.*alias /, "", n); sub(/=.*/, "", n); emit(n, FNR); alias = 1; next }
    { start = 0; desc = ""; alias = 0 }
  ' $files | sort -t $'\t' -k1,1 -u
}

# setup_node: installs the latest node LTS with fnm (Brewfile, zsh/.exports), makes it the default and
# installs the global npm packages into it. Through fnm exec: a shell started before node had a default (a
# new Mac's) has no `npm` on PATH (Homebrew's node, which the language servers run on, isn't linked: Brewfile).
function setup_node() {
  fnm install --lts || return
  fnm default lts-latest || return
  fnm exec --using=default -- npm install -g \
    typescript
}

# npm_gh_token: gives npm the token gh is logged in with, for GitHub's npm registry (npm.pkg.github.com). npm
# keeps its own copy in ~/.npmrc, so a refreshed gh login doesn't reach it and npm keeps answering 401; run
# this after `gh auth refresh` (check_mac says when). gh's token needs read:packages: `gh auth refresh -s
# read:packages`.
function npm_gh_token() {
  local token
  token=$(gh auth token) || return
  npm config set //npm.pkg.github.com/:_authToken=$token
}

# setup_python: uv (Brewfile) installs python itself: `python` and `python3` in ~/.local/bin are the latest
# version. Projects pin theirs with `uv python pin` / .python-version; `uv tool install` puts CLI tools on PATH.
function setup_python() {
  uv python install --default
}
