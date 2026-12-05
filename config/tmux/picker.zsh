# The fzf pickers' shared part, sourced by agents (cmd+shift+j), sessionizer (cmd+k), arrangements (alt-a in
# it), tree (cmd+j), config/github/inbox (cmd+g), config/aerospace/windows (alt+w), buffers (C-a P), onscreen
# (C-a Y), config/infra/infra (cmd+i), agent_resume, agent_lessons, mdv, zi, change_theme, gsw, gfix and
# kctx/kns/klo/kex (zsh/functions/), the history search (C-r, fzf-history-widget) and the find keys (;f, ;r,
# ;?, … in zsh's normal mode; find_file, fif and commands-widget in config/fzf/fzf.zsh), zsh's Tab completion
# list (fzf-tab's fzf-flags in config/fzf/fzf.zsh) and nvim's pickers (;f, ;r, …) for their keys: the agent
# marks, nvim's keys, and a list and preview that stay current while fzf is open.

# an agent's state as its mark, in the colours tmux uses for it (config/tmux/tmux.conf, "agents (Claude Code
# or another tool)")
typeset -gA picker_marks=(waiting $'\e[33m󰂞\e[0m' done $'\e[32m󰄬\e[0m' working $'\e[36m󰔟\e[0m')
# fzf's preview of the screen of the line's tmux target, without the empty lines below the last output: the
# preview follows the bottom, which would show only those on a screen that isn't full
typeset -g picker_screen='screen=$(tmux capture-pane -ep -t {1} 2> /dev/null) && printf "%s\n" "$screen"'
# fzf's preview label for the line's tmux target: which window the preview shows
typeset -g picker_label='focus:transform-preview-label:tmux display -p -t {1} " #S:#I #W "'
# every picker's preview: hidden until ctrl+/, then beside the list on the right, behind a line, the same
# size, so they look alike; the list keeps the picker's whole height either way
typeset -g picker_preview='hidden,right,55%,border-left,noinfo'
# the keys ? lists in a picker: picker_modes' (below) and fzfrc's (config/fzf/fzfrc). No ) or ' in it: it goes
# into an fzf action in quotes.
typeset -g picker_help='normal   j/k down/up · g/G first/last · ctrl+d/u half a page · / filter · q quit
typing   jj back to normal mode, keeping the filter
both     Enter pick · Esc clear the filter, then quit
         ctrl+n/p down/up · ctrl+/ preview · ctrl+alt+n/p scroll it · ctrl+y copy'

# session_for <dir>: the name of a project directory's tmux session, the directory's own; tmux turns . and :
# in session names into _ anyway. For the sessionizer, which makes the session, and whatever opens a window
# in it (config/github/inbox).
function session_for() { print -r -- ${${1:t}//[.:]/_} }

# clone_of [-q] <owner/repo>: the top of a clone of that GitHub repo among zoxide's directories (its origin is
# that repo), or fails saying there's none in tmux's message line (-q: silently). For the pickers that open a
# repo's session (config/github/inbox, config/infra/infra).
function clone_of() {
  local d quiet=0
  [[ $1 == -q ]] && { quiet=1; shift }
  for d in ${(f)"$(zoxide query --list 2> /dev/null)"}; do
    [[ $(git -C $d remote get-url origin 2> /dev/null) == *[:/]$1(|.git) &&
      $(git -C $d rev-parse --show-toplevel 2> /dev/null) == $d ]] && { print -r -- $d; return }
  done
  (( quiet )) || tmux display-message "no clone of $1 among zoxide's directories: clone it and cd there once"
  return 1
}

# picker <name> [--insert] [--live <command>] [--keys <key:presses,…>] [--keys-of <command>] [fzf options…]:
# fzf over the lines on stdin, each "key<tab>what fzf shows", printing the chosen line, with the two modes of
# picker_modes (below), its name on the frame and its --header <keys>, the line of keys, as the footer at the
# bottom, in grey, j/k wrapping round at either end. It opens in normal mode, or with --insert ready to type.
# --keys gives the picker's own normal-mode keys, as picker_modes takes them (d:alt-d), for the actions the
# caller binds. --keys-of <command> is for a picker whose keys depend on what it shows (infra's levels): the
# command prints the line of keys, in place of --header, and is asked again whenever the list is loaded or
# the mode changes; a caller that binds fzf's load event itself binds it with load:+.
# --live <command> reprints the list every second, and the key is a tmux target (pane, window or session):
# while fzf is open, the list follows the command's output and the preview the target's screen.
function picker() {
  local name=$1 start=normal live= keys= keys_of=
  shift
  while [[ $1 == --insert || $1 == --live || $1 == --keys || $1 == --keys-of ]]; do
    case $1 in
      --insert) start=insert; shift ;;
      --live) live=$2; shift 2 ;;
      --keys) keys=$2; shift 2 ;;
      --keys-of) keys_of=$2; shift 2 ;;
    esac
  done
  # the caller's --header <keys> is the picker's keys: it goes to the footer, with "ctrl+/ preview" when there
  # is a preview. --header=<text> stays a header above the list, e.g. a list's column names.
  local hint=
  local -a rest
  while (( $# )); do
    case $1 in
      --header) hint=$2; shift 2 ;;
      *) rest+=("$1"); shift ;;
    esac
  done
  set -- "$rest[@]"
  [[ -n $hint$keys_of && -n ${(M)rest:#--preview(|=*)} ]] && hint+="${hint:+ · }ctrl+/ preview"
  local -a reply
  picker_modes $name $start "$keys" abort '' "$hint" "$keys_of"
  # --sync draws the picker once the list is in, not first an empty frame that fills a moment later
  local -a opts=(--sync --cycle --no-multi --no-sort --ansi --delimiter '\t' --with-nth 2 --track --id-nth 1 $reply)

  if [[ -z $live ]]; then
    fzf $opts "$@"
    return
  fi
  # fzf takes actions over a socket. A loop checks every second, while fzf runs, and sends only what changed:
  # redrawing an unchanged list or preview flickers. reload-sync swaps the list in at once, --track keeps the
  # cursor on the same key when the order or its line changes. The selected key comes from fzf itself, so its
  # preview refreshes only when that target's screen changed. The loop's output goes nowhere: pickers run
  # inside $(…), which waits for every holder of its pipe, so a loop still in its sleep held fzf's exit up
  # to a second.
  local sock=${TMPDIR:-/tmp}/tmux-picker-$$.sock
  {
    local list=$(eval $live) new shown= screen= target
    while sleep 1 && kill -0 $$ 2> /dev/null; do
      new=$(eval $live)
      if [[ $new != $list ]]; then
        list=$new
        curl -s --unix-socket "$sock" http://localhost -d "reload-sync($live)" > /dev/null
      fi
      target=$(curl -s --unix-socket "$sock" http://localhost | jq -r '.current.text // empty')
      target=${target%%$'\t'*}
      [[ -n $target ]] || continue
      new=$(tmux capture-pane -ep -t "$target" 2> /dev/null)
      # moving the cursor already redraws the preview: only a new screen on the same target needs it
      if [[ $target == $shown && $new != $screen ]]; then
        curl -s --unix-socket "$sock" http://localhost -d refresh-preview > /dev/null
      fi
      shown=$target screen=$new
    done
  } > /dev/null &!
  local loop=$! choice
  choice=$(fzf --listen="$sock" $opts "$@")
  local rc=$?
  kill $loop 2> /dev/null
  [[ -n $choice ]] && print -r -- $choice
  return $rc
}

# picker_modes <name> <normal|insert> [key:presses,…] [quit] [help] [keys line] [keys command]: fzf's options
# for the pickers' two modes, in $reply, opening in the one given, with the name on the frame and the line of
# keys as the footer. With a keys command, the footer starts with what it prints (never nothing), asked again
# at each load and change of mode: it is run by fzf, with fzf's variables, and holds no ~ or '.
# Used by picker and by nvim's pickers (config/nvim/lua/user/fzf-lua/config.lua), which pass their own
# normal-mode keys, each with the key it presses there (d:alt-d: d in normal mode does what alt-d does, and
# types a d while filtering), and the fzf action that quits (default abort; fzf-lua's keeps the query for ;; to
# reopen). The keys
# are nvim's: in normal mode j/k move, g/G go to the first/last line, ctrl+d/ctrl+u half a page, q quits, /
# starts typing a filter; while typing, jj goes back to normal mode and keeps the filter, so j/k move through
# what it matched. Esc clears the filter and goes back to the mode the picker opened in; in that mode with no
# filter, it quits. The input stays on screen in both modes, so the list doesn't jump when typing starts or
# stops; the prompt says which mode, as zsh's does: "❯ " while typing, "❮ " in normal mode, where the empty
# input shows "/ to filter" in grey. Events get their actions with :+, after any the caller
# binds (fzf-lua binds start and result too).
# ? in normal mode lists the keys, as ? does in nvim (;?) and tmux: by default it swaps the footer for
# picker_help and back, the input's label (not shown: the input has no border) saying which is up; [help] is
# another fzf action for it (nvim's pickers open fzf-lua's list, which has their own keys too). While typing,
# ? is a character, so the footer says "? keys" in normal mode only. The keys line goes in fzf actions as
# change-footer~…~, so it can hold ( and ), but no ~ or '.
function picker_modes() {
  local name=$1 start=$2 quit=${4:-abort} line=$6
  local typing='❯ ' normal='❮ ' keys="k,g,G,ctrl-d,ctrl-u,q,/,?"
  local foot_typing=$line foot_normal=${line:+$line · }'? keys'
  # the action that draws each mode's footer: the fixed line, or the keys command's line ahead of it
  local set_typing="change-footer~$foot_typing~" set_normal="change-footer~$foot_normal~"
  if [[ -n $7 ]]; then
    set_typing="transform-footer~echo \"\$($7)${foot_typing:+ · $foot_typing}\"~"
    set_normal="transform-footer~echo \"\$($7) · $foot_normal\"~"
    foot_typing="$(eval $7)${foot_typing:+ · $foot_typing}" foot_normal="$(eval $7) · $foot_normal"
  fi
  local help=${5:-"transform:[ \"\$FZF_INPUT_LABEL\" = ' help ' ] &&
    echo '$set_normal+change-input-label()' || echo 'change-footer~$picker_help~+change-input-label( help )'"}
  local ghost='/ to filter'
  local to_normal="change-prompt($normal)+change-ghost($ghost)+$set_normal+change-input-label()+rebind($keys)"
  local to_insert="change-prompt($typing)+change-ghost()+$set_typing+change-input-label()+unbind($keys)"
  # j can't be unbound while typing, as the first j of jj has to be told apart from a j in the filter, so
  # it asks fzf which mode it's in. fzf has no timeout for the second j, unlike nvim: jj always leaves.
  local j="case \$FZF_PROMPT in
    '$normal') echo down ;;
    *) case \$FZF_QUERY in
         *j) echo 'backward-delete-char+$to_normal' ;;
         *) echo 'put(j)' ;;
       esac ;;
  esac"
  # back to the mode it opened in
  local home=$typing back=$to_insert
  [[ $start == normal ]] && home=$normal back=$to_normal
  local esc="if [ -n \"\$FZF_QUERY\" ]; then echo 'change-query()+$back'
    elif [ \"\$FZF_PROMPT\" != '$home' ]; then echo '$back'; else echo '$quit'; fi"
  reply=(--bind "j:transform:$j" --bind "k:up,g:first,G:last,ctrl-d:half-page-down,ctrl-u:half-page-up,q:$quit"
    --bind "/:$to_insert" --bind "?:$help" --bind "esc:transform:$esc"
    --border-label " $name " --footer-border=none)
  # asking fzf the mode, not unbinding: fzf-lua binds the keys of actions that reload again after each reload
  local pair
  for pair in ${(s:,:)3}; do
    reply+=(--bind "${pair%%:*}:transform:[ \"\$FZF_PROMPT\" = '$normal' ] && echo 'trigger(${pair#*:})' || echo 'put(${pair%%:*})'")
  done
  # a new list may have other keys: the footer again, for the mode fzf is in (and no longer the help)
  [[ -z $7 ]] || reply+=(--bind "load:+transform:[ \"\$FZF_PROMPT\" = '$normal' ] &&
    echo '$set_normal+change-input-label()' || echo '$set_typing+change-input-label()'")
  if [[ $start == normal ]]; then
    reply+=(--prompt $normal --ghost $ghost --footer $foot_normal)
  else
    reply+=(--prompt $typing --bind "start:+unbind($keys)")
    if [[ -n $foot_typing ]]; then reply+=(--footer $foot_typing); fi
  fi
}
