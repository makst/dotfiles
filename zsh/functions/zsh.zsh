#!/usr/bin/env zsh
# Shell functions for the shell itself and its language versions (docs/zsh.md). Sourced by .zshrc with the
# rest of zsh/functions/*.zsh; each function's comment says what it does.

# timezsh [shell]: shell start-up time (default: $SHELL), measured with hyperfine; zsh-bench
# (https://github.com/romkatv/zsh-bench) measures input lag too
timezsh() {
  hyperfine --warmup 3 --shell=none "${1-$SHELL} -i -c exit"
}

# _usage_split <name> <line>: splits a usage line (the comment text after `# `, without `Usage: `) of <name>
# into reply=(spec description tail), or fails when the line isn't <name>'s. spec is what follows the name up
# to the description (`[--no-check] [branch]`); the description starts after `: ` or two spaces; tail is all
# of it (`[--no-check] [branch]: lands…`), what `;?` shows. The one reader of usage lines: _usage (scripts
# and functions) and zsh_commands use it, so a line means the same in Tab completion and in `;?`.
function _usage_split() {
  setopt local_options extended_glob
  local name=$1 rest=$2 spec desc
  [[ $rest == "$name" || $rest == "$name"[[:space:]:]* ]] || return 1
  rest=${rest#"$name"}
  local tail=${${rest#:}##[[:space:]]#}
  if [[ $rest == :* ]]; then spec= desc=$tail
  elif [[ $rest == [[:space:]][[:space:]]* ]]; then spec= desc=$tail
  else
    spec=${${rest##[[:space:]]#}%%[[:space:]][[:space:]]*}
    desc=${${${rest##[[:space:]]#}#"$spec"}##[[:space:]]#}
    [[ -z $desc && $spec == *': '* ]] && desc=${spec#*: } spec=${spec%%: *}
  fi
  reply=("$spec" "$desc" "$tail")
}

# _usage_function: completion of a function of this setup from the comment above it (`# name [args…]: what
# it does`, checked by checks/style.zsh): its flags with the description, and for a positional argument what
# its placeholder names: <branch> the local branches, <file> files, <dir> directories, <a|b> those words;
# any other shows the usage line as a message. Fails with 2 when the function has no such comment (a
# function from elsewhere), so _usage goes on. The comment is read when Tab is pressed, from the file zsh
# says the function came from, so start-up reads nothing. Called by _usage, in its completion context.
function _usage_function() {
  setopt local_options extended_glob
  local name=$words[1] src=${functions_source[$words[1]]} spec desc line
  [[ $name != _* && -r $src ]] || return 2
  local -a lines=("${(@f)$(< $src)}")
  local -i n j
  for (( n = 1; n <= $#lines; n++ )); do
    [[ $lines[n] == ("function $name"[[:space:]\(\{]*|"$name("*|"$name ("*) ]] && break
  done
  (( n <= $#lines )) || return 2
  for (( j = n; j > 1; j-- )); do [[ $lines[j-1] == '#'* ]] || break; done
  (( j < n )) || return 2
  line=${${lines[j]#\#}# }
  _usage_split $name "${line#Usage: }" || return 2
  spec=$reply[1] desc=$reply[2]

  # the usage line's words: a flag (and its <arg>, which takes the next word), or a placeholder
  local -a toks=(${=spec}) flags pos typed=(${words[2,CURRENT-1]}) seen
  local -A argflag
  local -i i k=0 more=0 piped=0
  local t next prev=$words[CURRENT-1]
  [[ $spec == *' | '* ]] && piped=1
  for (( i = 1; i <= $#toks; i++ )); do
    t=${toks[i]//[\[\]]/} next=${toks[i+1]//[\[\]]/}
    if [[ $t == -[-[:alnum:]]* ]]; then
      t=${t%%[=<]*}
      flags+=($t)
      [[ $next == '<'* ]] && { argflag[$t]=$next; (( i++ )) }
    elif [[ $t == ('<'*'>'|*…|*...) || ${toks[i]} == '['*']' ]]; then
      (( piped )) || pos+=(${t%%(…|...)})
      [[ $t == *(…|...) ]] && more=1
    fi
  done
  (( CURRENT > 2 && $+argflag[$prev] )) && { _message -r ${argflag[$prev]}; return }

  # the flags still unused, once `-` is typed
  if [[ $PREFIX == -* ]]; then
    local -a opts
    for t in $flags; do
      (( ${typed[(Ie)$t]} )) && continue
      opts+=("$t${desc:+:${desc//:/\\:}}")
    done
    _describe -t options option opts
    return
  fi

  # the positional word being completed: the typed ones that are neither a flag nor a flag's argument
  for (( i = 1; i <= $#typed; i++ )); do
    if (( $+argflag[$typed[i]] )); then (( i++ )); elif [[ $typed[i] != -* ]]; then (( k++ )); fi
  done
  local want=$pos[k+1]
  (( k >= $#pos && more )) && want=$pos[-1]
  want=${${want#<}%>}
  case $want in
    '') (( more )) || return 1; _files ;;
    branch*) compadd -- ${(f)"$(git for-each-ref --format='%(refname:short)' refs/heads 2> /dev/null)"} ;;
    *file*|path*) _files ;;
    dir*) _files -/ ;;
    *'|'*) compadd -- ${(s:|:)want} ;;
    *) _message -r "$name $spec${desc:+  $desc}" ;;
  esac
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
  # a function of this setup: its comment is the usage line (_usage_function); other functions go on below
  if [[ $words[1] != */* ]] && (( $+functions[$name] )); then
    _usage_function
    local -i rc=$?
    (( rc == 2 )) || return rc
  fi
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
    _usage_split $name "$rest" || continue
    spec=$reply[1] desc=$reply[2]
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
    picker directories --insert --header 'Enter goes there · jj for j/k' \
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
      printf "%s\037%s\037%s\037%d\037%d\n", name, d, FILENAME, line, start ? start : line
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
  ' $files | sort -t $'\037' -k1,1 -u | while IFS=$'\037' read -r name d file line start; do
    # the rest of the usage line after the name (_usage_split), dimmed; a comment of another shape as it is
    _usage_split $name "$d" && d=$reply[3]
    printf '%s\t%-18s \e[90m%s\e[0m\t%s\t%d\t%d\n' $name $name "$d" $file $line $start
  done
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

# reload_zsh: marks the shell config as changed (reload_dotfiles runs it after a pull that changed .zshrc,
# zsh/ or the fzf config), so every open interactive shell replaces itself with a new one (exec zsh): before
# its next prompt, or, in tmux, within 5 s while it waits at an empty one. A shell with text on its line or
# with jobs waits until it has neither. The new shell keeps the directory and exported variables, not
# unexported ones or functions defined by hand. The mark is the file in _zsh_reload_file: a count that goes up
# by one.
function reload_zsh() {
  local count=0
  [[ -r $_zsh_reload_file ]] && read -r count < $_zsh_reload_file
  mkdir -p ${_zsh_reload_file:h} && print -r -- $(( count + 1 )) >| $_zsh_reload_file
}

# _zsh_reload: the precmd hook: runs `exec zsh` when reload_zsh has changed the mark since this shell started
# (_zsh_reload_seen) and there are no jobs. Otherwise it starts _zsh_reload_watch for the prompt it comes
# before, unless one runs: precmd runs only before a prompt, so `zsh -i -c` and scripts get none.
typeset -g _zsh_reload_file=${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/zsh-reload _zsh_reload_seen=
typeset -gi _zsh_reload_fd=-1
# how often _zsh_reload_watch looks, in hundredths of a second; set before .zshrc to try it faster (checks/)
typeset -gi _zsh_reload_every=${_zsh_reload_every:-500}
function _zsh_reload() {
  local mark
  [[ -r $_zsh_reload_file ]] && read -r mark < $_zsh_reload_file
  if [[ $mark == $_zsh_reload_seen ]]; then
    if (( _zsh_reload_fd < 0 )) && [[ -o zle ]]; then
      exec {_zsh_reload_fd}< <(_zsh_reload_watch $$) && zle -F -w $_zsh_reload_fd _zsh_reload_idle
    fi
    return 0
  fi
  (( $#jobstates )) && return 0
  (( _zsh_reload_fd >= 0 )) && { zle -F $_zsh_reload_fd; exec {_zsh_reload_fd}<&- }
  exec zsh
}

# _zsh_reload_watch: for a shell that waits at its prompt, which runs no precmd: a subshell that checks the
# mark every 5 s (_zsh_reload_every; zselect, no process started) and writes a line to its output when it
# changed, then ends; it ends too when the shell is gone. The shell reads that output with `zle -F`, so zle
# calls _zsh_reload_idle between keys, when it waits for one, with $BUFFER as it is. Not TMOUT's TRAPALRM:
# that comes in the middle of widgets too (an open fzf), and a function that fails in it ends the shell.
function _zsh_reload_watch() {
  zmodload zsh/zselect || return
  local mark
  while zselect -t $_zsh_reload_every || true; do
    kill -0 $1 2> /dev/null || return
    mark=
    [[ -r $_zsh_reload_file ]] && read -r mark < $_zsh_reload_file
    [[ $mark == $_zsh_reload_seen ]] || { print; return }
  done
}

# _zsh_reload_idle: the zle -F widget for _zsh_reload_watch's output: with the line empty and no jobs, it
# has the line aborted, as ctrl+c would, so precmd runs _zsh_reload, which execs; a line with text in it
# reloads after its command. It types _zsh_reload_key into its own tmux pane, and _zsh_reload_now aborts
# the line: what zle does from an fd handler (send-break, accept-line, a SIGINT to itself alike) sometimes
# waits for the next key you type and swallows it. A pane in copy mode would take the keys as tmux's: it
# watches again and tries in 5 s. Outside tmux it leaves the shell to reload after its next command. Also
# failing in zle: exec, which ends the shell.
function _zsh_reload_idle() {
  zle -F $_zsh_reload_fd
  exec {_zsh_reload_fd}<&-
  _zsh_reload_fd=-1
  [[ -z $BUFFER && -n $TMUX_PANE ]] && (( ! $#jobstates )) || return 0
  case $(tmux display -p -t $TMUX_PANE '#{pane_in_mode}' 2> /dev/null) in
    0) tmux send-keys -t $TMUX_PANE -l $_zsh_reload_key ;;
    1) exec {_zsh_reload_fd}< <(_zsh_reload_watch $$) && zle -F -w $_zsh_reload_fd _zsh_reload_idle ;;
  esac
  return 0
}

# _zsh_reload_now: the widget on _zsh_reload_key, a sequence no key sends: aborts the line when the mark has
# changed, the line is empty and there are no jobs (checked again: a key may have come in between).
typeset -g _zsh_reload_key=$'\e[9999~'
function _zsh_reload_now() {
  local mark
  [[ -r $_zsh_reload_file ]] && read -r mark < $_zsh_reload_file
  [[ $mark != $_zsh_reload_seen && -z $BUFFER ]] && (( ! $#jobstates )) && zle send-break
  return 0
}
# long_command_seconds: how long a command has to run before its end rings the bell and notifies
# (_long_command_done); set another in ~/.config/dotfiles/zshrc, which is read after this file
typeset -gi long_command_seconds=30
typeset -gi _long_command_at=0
typeset -g _long_command_line=

# _long_command_start: the preexec hook: notes when the command started and its line, for _long_command_done
function _long_command_start() {
  _long_command_at=$EPOCHSECONDS _long_command_line=$1
}

# _long_command_done: the precmd hook, inside tmux: after a command that ran long_command_seconds or more, it
# rings the bell, so tmux marks the window yellow until you visit it (monitor-bell) and Ghostty flags itself
# when it's in the background, and has config/agent/hooks/notify.sh send a macOS notification, which it does
# only when you aren't looking at the pane and which takes you there when clicked. The title is the command's
# first words, the text "done in 3m 12s" or "failed (exit 1) after 3m 12s". A program you end yourself (nvim,
# ssh, an agent) ends while you look at it, so it needs no list of exceptions. Below the threshold it starts
# no process; the notification runs in the background.
function _long_command_done() {
  local rc=$?
  (( _long_command_at )) || return 0
  local -i took=$(( EPOCHSECONDS - _long_command_at ))
  _long_command_at=0
  (( took >= long_command_seconds )) || return 0
  setopt local_options extended_glob
  # the first three words that aren't only punctuation, as ( in `(cd x && make)`
  local -a words=(${${(z)_long_command_line}:#[^[:alnum:]]##})
  local title=${(j: :)words[1,3]} span=
  (( took >= 3600 )) && span+="$(( took / 3600 ))h "
  (( took >= 60 )) && span+="$(( took % 3600 / 60 ))m "
  span+="$(( took % 60 ))s"
  print -n '\a'
  local text="done in $span"
  (( rc )) && text="failed (exit $rc) after $span"
  $real_script_dir/config/agent/hooks/notify.sh --say "${title[1,60]}" "$text" < /dev/null &> /dev/null &!
}

if [[ -o interactive ]]; then
  if [[ -n $TMUX ]]; then
    zmodload zsh/datetime
    autoload -Uz add-zsh-hook
    add-zsh-hook preexec _long_command_start
    add-zsh-hook precmd _long_command_done
  fi
  [[ -r $_zsh_reload_file ]] && read -r _zsh_reload_seen < $_zsh_reload_file
  autoload -Uz add-zsh-hook
  add-zsh-hook precmd _zsh_reload
  zle -N _zsh_reload_idle
  zle -N _zsh_reload_now
  bindkey -M emacs $_zsh_reload_key _zsh_reload_now
  bindkey -M viins $_zsh_reload_key _zsh_reload_now
  bindkey -M vicmd $_zsh_reload_key _zsh_reload_now
fi
