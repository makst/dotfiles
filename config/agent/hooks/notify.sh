#!/bin/zsh
# Usage: notify.sh [tool name]               an agent waits for you: the hook's JSON on stdin
#        notify.sh --say <title> <message>   a notification of your own, e.g. for a long command's end
# The hook form is for PermissionRequest and Notification on elicitation_dialog; the tool name (default Claude
# Code) is the notification's title. --say takes the title and the message ready-made and reads no JSON, for
# a caller that isn't an agent's hook, such as a shell hook that tells you a long command has ended.
# Sends a macOS notification when the agent waits for you (or, with --say, when asked), unless you're looking
# at it: its tmux window is the active one of an attached session and that client's terminal app is the
# frontmost app.
# With terminal-notifier, clicking it switches the client you used last to the agent's pane and brings its
# terminal to the front; without it, or with its notifications turned off, osascript shows one that clicking
# doesn't jump from. Outside tmux or off macOS it does nothing.

name=${1:-Claude Code}
[[ $OSTYPE == darwin* && -n $TMUX_PANE ]] && (( $+commands[tmux] && $+commands[lsappinfo] )) || exit 0

if [[ $1 == --say ]]; then
  name=$2 message=$3
  [[ -n $name && -n $message ]] || exit 0
else
  # event, tool and detail, one per line; a tool_input that isn't an object, or a field that isn't a string,
  # still gives the three lines, so a permission request always notifies
  input=$(jq -r '[.hook_event_name // "", .tool_name // "", (.tool_input | objects | .description // .command) // ""]
    | map(tostring | gsub("\\s+"; " ")) | join("\n")' 2> /dev/null) || exit 0
  fields=("${(@f)input}")
  event=$fields[1] tool=$fields[2] detail=$fields[3]

  # only these two notify. Stop doesn't: finishing a turn shows the bell and the green mark, and a
  # notification each time was too much. The settings no longer send Stop here, but a Mac whose hook config is
  # older still does, so keep Stop out of this list even though nothing current reaches it.
  case $event in
    PermissionRequest) message="wants to use $tool${detail:+: $detail}" ;;
    Notification) message='has a question for you' ;;
    *) exit 0 ;;
  esac
fi
(( $#message > 200 )) && message="${message[1,199]}…"

# app_of <pid>: the pid and path of the .app that <pid> runs in, e.g. Ghostty for a tmux client
app_of() {
  local pid=$1 comm
  while (( pid > 1 )); do
    comm=$(ps -o comm= -p $pid) || return 1
    [[ $comm == */*.app/Contents/MacOS/* ]] && { print -r -- "$pid ${comm%%.app/*}.app"; return }
    pid=${"$(ps -o ppid= -p $pid)"// } || return 1
  done
  return 1
}

# notify: sends the notification, unless the agent's window is on screen in the frontmost app
notify() {
  local front pane_info client app line newest=0
  front=$(lsappinfo info -only pid "$(lsappinfo front)") && front=${front##*=}
  pane_info=$(tmux display -p -t "$TMUX_PANE" '#{window_active}'$'\t''#S:#W'$'\t''#{s/^✳ //:pane_title}') || return
  local active=${pane_info%%$'\t'*} where=${${pane_info#*$'\t'}%%$'\t'*} title=${pane_info##*$'\t'}
  # on screen: the window is active in a session that a client in the frontmost app shows
  if (( active )); then
    for line in ${(f)"$(tmux list-clients -t "$TMUX_PANE" -F '#{client_pid}' 2> /dev/null)"}; do
      [[ $(app_of $line) == "$front "* ]] && return
    done
  fi

  [[ -z $title || $title == ($name|$HOST) ]] && title=$where || title="$title — $where"

  if (( $+commands[terminal-notifier] )); then
    # the client you used last, and its terminal app, are where a click takes you
    for line in ${(f)"$(tmux list-clients -F '#{client_activity} #{client_name} #{client_pid}')"}; do
      (( ${line%% *} > newest )) && newest=${line%% *} client=${${line#* }% *} app=$(app_of ${line##* })
    done
    local click=()
    [[ -n $client ]] && click=(-execute "${(q)commands[tmux]} -S ${(q)$(tmux display -p '#{socket_path}')} \
switch-client -c ${(q)client} -t ${(q)TMUX_PANE}${app:+; open -a ${(q)${app#* }}}")
    # it can't read a message that starts with one of these unless it's escaped
    [[ $message == [-\[\(\{\"\']* ]] && message="\\$message"
    terminal-notifier -title "$name" -subtitle "$title" -message "$message" \
      -group "claude-${TMUX%%,*}-$TMUX_PANE" $click && return
    message=${message#\\}
  fi
  # terminal-notifier is missing, or its notifications are turned off
  osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title (item 3 of argv) subtitle (item 2 of argv)' \
    -e 'end run' "$message" "$title" "$name"
}

# in the background, with its output closed, so Claude Code doesn't wait for it
notify < /dev/null > /dev/null 2>&1 &!
exit 0
