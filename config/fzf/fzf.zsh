# Sourced by zsh/.zshdefault straight from the checkout ($real_script_dir/config/fzf/fzf.zsh, no link in ~), after
# `bindkey -v`. The paths to its neighbours in config/ are worked out from this file's own location.
typeset -g _fzf_dir=${${(%):-%x}:A:h}

# fzf's own key bindings and completion: CTRL-T files, ALT-C cd, **<TAB> (CTRL-R is fzf-history-widget below)
cached_eval fzf fzf --zsh

### fzf configuration
# list files with fd: fast, respects .gitignore, shows hidden files
export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'

# The look and keys of every fzf are in config/fzf/fzfrc, which fzf reads each time it starts. tmux.conf points
# its server at the same file, so the pickers in tmux popups match. It's this checkout's file, not a link setup
# makes: fzf fails when the file is missing, so it works as soon as a pull brings it. A FZF_DEFAULT_OPTS left
# over from before would be added on top of the file, so it goes.
export FZF_DEFAULT_OPTS_FILE=$_fzf_dir/fzfrc
unset FZF_DEFAULT_OPTS

typeset -g _fzf_picker=${_fzf_dir:h}/tmux/picker.zsh

# find_file [command…]: pick a file from what the command lists (default: fd, every file but ignored ones),
# with a preview, and print its path. The pickers of ;f, ;a and ;g below.
find_file() {
  source $_fzf_picker
  (( $# )) || set -- fd --type f --type l --hidden --exclude .git --color never
  local file
  file=$("$@" | awk '{ print $0 "\t" $0 }' |
    picker files --insert --header 'Enter opens · jj for j/k' \
      --preview 'bat --color=always --style=numbers {1}' --preview-window $picker_preview) || return
  print -r -- ${file%%$'\t'*}
}

# fif [text]: grep the project with rg as you type (starting from the text), with the match in its file as
# the preview, and open the one picked in nvim at its line. The picker of ;r below.
fif() {
  source $_fzf_picker
  local rg="rg --line-number --no-heading --color=never --smart-case --field-match-separator='\t' -- {q} || true"
  local -a match
  # fields: file, line, text; fzf doesn't filter (--disabled), rg does on every change of the query. The empty
  # stdin keeps fzf from listing FZF_DEFAULT_COMMAND's files first.
  match=("${(@ps:\t:)$(: | picker grep --insert --disabled --query "$1" --no-track \
    --bind "start:reload:$rg" --bind "change:reload:$rg" --with-nth '{1}:{2}: {3..}' \
    --header 'type to grep · Enter opens at the line · jj for j/k' \
    --preview 'bat --color=always --style=numbers --highlight-line {2} --line-range $(( {2} > 10 ? {2} - 10 : 1 )): {1}' \
    --preview-window $picker_preview)}")
  (( $#match >= 2 )) || return 1
  nvim +$match[2] -- $match[1]
}

# _find_run <command> / _find_open [command]: the find keys in normal mode (bound in zsh/.zshdefault), nvim's
# in the shell: ;f files, ;a all files (ignored ones too), ;g the branch's changed files (greview), ;r grep, ;p
# projects, and ,gs git status, ,e yazi, ,tt / ,tm the shells (;?, the commands, is commands-widget below).
# Each but the shells puts the command it runs on the command line and runs it, so it lands in the history;
# what was typed comes back afterwards.
_find_run() {
  zle push-line
  BUFFER=$1
  zle accept-line
}
_find_open() {
  local file
  file=$(find_file "$@")
  zle reset-prompt
  [[ -n $file ]] && _find_run "nvim -- ${(q)file}"
}
find-files-widget() { _find_open }
find-all-files-widget() { _find_open fd --type f --type l --hidden --no-ignore --exclude .git --color never }
git-review-widget() { _find_run greview }
find-grep-widget() { _find_run fif }
find-projects-widget() { _find_run tm }
git-status-widget() { _find_run gs }
yazi-widget() { _find_run yazi }
# ,tt / ,tm: nvim's two shells in a tmux pane below (config/tmux/scratch) for this directory; inside one, they
# hide it.
# Not put on the command line: they show and hide, they don't run a command.
scratch-tt-widget() { ~/.config/tmux/scratch tt; zle reset-prompt }
scratch-tm-widget() { ~/.config/tmux/scratch tm; zle reset-prompt }
# commands-widget (;? in normal mode): this setup's own commands (zsh_commands in zsh/functions/zsh.zsh), found
# by name or by what they do, with the definition and its comment as the preview. Enter puts the name on the
# command line, in insert mode, to finish typing. The shell's twin of nvim's ;? (keys).
commands-widget() {
  source $_fzf_picker
  local choice
  # ranked by the match (--sort), and no --track: it holds the cursor on a line while the best match moves up
  choice=$(zsh_commands | picker commands --insert --sort --no-track \
    --header 'a name or what it does · Enter puts it on the command line · jj for j/k' \
    --preview 'bat --color=always --style=numbers --highlight-line {4} --line-range {5}: {3}' \
    --preview-window $picker_preview)
  zle reset-prompt
  [[ -n $choice ]] || return
  BUFFER="${choice%%$'\t'*} " CURSOR=${#BUFFER}
  zle vi-insert
}
zle -N commands-widget
zle -N find-files-widget
zle -N find-all-files-widget
zle -N git-review-widget
zle -N find-grep-widget
zle -N find-projects-widget
zle -N git-status-widget
zle -N yazi-widget
zle -N scratch-tt-widget
zle -N scratch-tm-widget

# fzf-history-widget (ctrl+r, and / in normal mode; bound in zsh/.zshdefault after atuin's own): atuin's history
# in fzf, so it looks and works like every other fzf. Newest first, each command once, the commands alone;
# the preview beside them shows the selected one whole, with how long it ran (red when it failed), how long
# ago, its directory and exit code (ctrl+/ hides it). Keys as in every picker (config/tmux/picker.zsh): it
# opens ready to type, jj for j/k. Inside a git repo it opens on the repo's commands (atuin's workspace
# mode), elsewhere on all of them. ctrl+r again cycles atuin's filter modes, named after the count: this repo
# (workspace), everywhere (global), this Mac (host), this shell (session), this folder (directory); so from
# the repo's, one ctrl+r shows everything. The mode is kept in the list's label, which has no border to show
# it. Enter puts the command on the command line to edit, as atuin's enter_accept = false. atuin still
# records every command; config/atuin/fzf-history lists them.
typeset -g _fzf_history=${_fzf_dir:h}/atuin/fzf-history
fzf-history-widget() {
  source $_fzf_picker
  local cycle="case \$FZF_LIST_LABEL in
      ' workspace ') m=global ;; ' global ') m=host ;; ' host ') m=session ;; ' session ') m=directory ;;
      *) m=workspace ;;
    esac
    echo \"change-list-label( \$m )+reload($_fzf_history \$m)\""
  # over picker's options: ranked by the match (--sort), the command the only field searched, and no --track: it
  # kept the cursor on what the first j of jj matched
  local choice mode=global
  git rev-parse --is-inside-work-tree &> /dev/null && mode=workspace
  local where='case $FZF_LIST_LABEL in
      " workspace ") w="this repo" ;; " global ") w=everywhere ;; " host ") w="this Mac" ;;
      " session ") w="this shell" ;; *) w="this folder" ;;
    esac
    echo "${FZF_INFO%% +*} · $w"'
  choice=$($_fzf_history $mode | picker history --insert --read0 --sort --scheme history --tabstop 1 \
    --with-nth 4 --nth 1 --no-track --accept-nth 4 --list-label " $mode " --query "$BUFFER" \
    --info-command $where \
    --header 'Enter edits · ctrl+r widens · jj for j/k' \
    --bind "ctrl-r:transform:$cycle" \
    --preview $'printf "%s\e[90m · %s · exit %s\e[0m\n\n%s\n" {1} {2} {3} {4}' --preview-window "$picker_preview,wrap")
  [[ -n $choice ]] && BUFFER=$choice CURSOR=$#choice
  zle reset-prompt
}
zle -N fzf-history-widget

###### fzf-tab configuration - https://github.com/Aloxaf/fzf-tab#configure
# disable sort when completing `git checkout`
zstyle ':completion:*:git-checkout:*' sort false
# set descriptions format to enable group support
zstyle ':completion:*:descriptions' format '[%d]'
# set list-colors to enable filename colorizing
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS}
# don't show the plain completion menu, fzf-tab replaces it
zstyle ':completion:*' menu no
# preview directory's content with eza when completing cd
zstyle ':fzf-tab:complete:cd:*' fzf-preview 'eza -1 --color=always --icons=always $realpath'
zstyle ':fzf-tab:complete:cd:*' fzf-flags --preview-window=nohidden # fzfrc hides previews
# fzf's defaults for its look too: the border, colours and layout of every other fzf. fzf reads fzfrc whatever
# this says (fzf-tab only blanks FZF_DEFAULT_OPTS); it keeps a FZF_DEFAULT_OPTS set by hand from being dropped.
zstyle ':fzf-tab:*' use-fzf-default-opts yes
# its height is the number of candidates plus fzf-pad: the input's box and the list's border
zstyle ':fzf-tab:*' fzf-pad 5
# [ and ] switch to the previous / next group, as [x / ]x do in nvim; not , and ., which are in filenames
zstyle ':fzf-tab:*' switch-group '[' ']'
# the pickers' two modes (picker_modes, config/tmux/picker.zsh): Tab opens in normal mode, j/k go through what
# the command line already narrowed down, / filters, jj goes back; the prompt names the command being completed.
# fzf-tab's "accept and complete again" (a directory, then its contents) moves from / to ctrl-l, l as in
# going into a directory in the tree and yazi. Not l itself: fzf-tab reads it with --expect, which beats any
# --bind, so l would accept while typing a filter too. -e works the flags out at each Tab, so picker.zsh is
# sourced on the first one, not at start-up.
zstyle ':fzf-tab:*' continuous-trigger ctrl-l
zstyle -e ':fzf-tab:*' fzf-flags '(( $+functions[picker_modes] )) || source $_fzf_picker
  picker_modes ${words[1]:-complete} normal'
