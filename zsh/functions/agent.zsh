#!/usr/bin/env zsh
# Shell functions for the agent layer (docs/agent.md): a coding agent in a git worktree and tmux window of its
# own, whichever tool runs in it. Sourced by .zshrc with the rest of zsh/functions/*.zsh; each function's
# comment says what it does. Used by: the commands below, config/github/inbox (agent_ci), nvim's review
# comments (config/nvim/lua/user/codetour/review.lua), the inbox agent of mail's and Slack's todo views
# (agent_inbox, config/nvim/lua/user/messages/tasks.lua) and the tmux marks through each tool's hooks.
#
# The tool is `--tool <t>`, else `git config agent.tool`, else claude. A tool <t> is a set of functions in
# zsh/functions/<t>.zsh; the layer finds the tools as the functions _agent_*_start. All nine are required (the
# consistency check "every agent tool has the whole interface"):
#   _agent_<t>_start [args…]             sets `reply` to the command line that starts the tool interactively in
#                                        the current directory; args are a prompt and/or the tool's own flags
#   _agent_<t>_resume <transcript>       sets `reply` to the command line that resumes that conversation
#   _agent_<t>_model <model>             sets `reply` to the flags that pick <model>, put before the args of
#                                        _agent_<t>_start and _agent_<t>_review (a role's model, _agent_model)
#   _agent_<t>_review <name> <branch> <default> [args…]
#                                        sets `reply` to a command line that reviews <branch>'s commits against
#                                        <default> without editing
#   _agent_<t>_sessions <main>           prints the tool's conversations that ran in
#                                        <main>/$_agent_worktrees/<name>, newest first, one per line:
#                                        transcript<tab>name<tab>YYYY-MM-DD HH:MM<tab>title; reviews left out
#   _agent_<t>_preview                   sets reply=(<glob of its transcripts> <jq filter>): the filter prints a
#                                        transcript's prompts (bold, "❯ ") and replies ("⏺ ") for the
#                                        resume preview
#   _agent_<t>_search <text>             prints the tool's conversations, of any project, in which <text> was said
#                                        by the user or the tool (not in tool output), case-insensitive, one
#                                        row per conversation for its first such message:
#                                        transcript<tab>cwd<tab>YYYY-MM-DD HH:MM<tab>the text around the match
#                                        (_agent_search_terms and _agent_search_defs below help with it)
#   _agent_<t>_hooks                     prints the repo path of the file that wires the tool's hooks
#   _agent_<t>_ask read|edit [model]     sets `reply` to the command line that starts the tool interactively for
#                                        agent_ask (zsh/bin/agent_ask), with the word {prompt} where the prompt
#                                        goes: read can't change files, edit works in the worktree agent_ask made.
#                                        Its answer comes back through answer.sh, which the tool's hooks file
#                                        runs at Stop (a tool without hooks writes $AGENT_ASK_DIR/answer.<n> and
#                                        turn itself)

# The directory every tool's worktrees live in, relative to the main checkout. Kept from `claude -w` so existing
# agents and their conversations are still found; the reason is in docs/agent.md, Decisions.
typeset -g _agent_worktrees=.claude/worktrees

# _agent_tools: the known tools, one per line: those with an _agent_<t>_start function
function _agent_tools() {
  print -rl -- ${${${(k)functions[(I)_agent_*_start]}#_agent_}%_start}
}

# _agent_tool [tool]: the tool to use: the argument, else `git config agent.tool`, else claude. Fails with the
# known tools when there is no _agent_<t>_start for it.
function _agent_tool() {
  local tool=${1:-${"$(git config agent.tool 2> /dev/null)":-claude}}
  (( $+functions[_agent_${tool}_start] )) || {
    print -u2 "unknown agent tool $tool; known: ${(j:, :)${(f)"$(_agent_tools)"}}"
    return 1
  }
  print -r -- $tool
}

# agent [--tool <t>] [--role <r>] [--check <command>] <name> [args…]: the tool (_agent_tool) in its own git
# worktree, $_agent_worktrees/<name> on a branch worktree-<name> made from the default branch (not from the
# current checkout's HEAD), and, inside tmux, in a new window named after the task. A name that has a worktree
# reuses it; the window stays a shell once the tool exits. The worktree is made here (_agent_worktree --new), so
# any tool runs in it the same way; args are passed to the tool's start. --role runs it on that role's model
# (_agent_model; without it the tool's default, and none when args name a --model). It writes the task's record
# (_agent_task_new): the goal is the first arg when it isn't a flag; --check is the command that says the task
# is done, which the check gate and agent_land then run instead of `git config agent.check`.
#   agent fix-login
#   agent fix-login "the login form rejects valid emails"
#   agent --tool codex --role code fix-login "…"
#   agent --check 'npm test -- login' fix-login "…"
function agent() {
  local opt tool main role= check=
  local usage='usage: agent [--tool <tool>] [--role <role>] [--check <command>] <name> [args...]'
  while [[ $1 == --(tool|role|check) ]]; do
    [[ -n $2 ]] || { print -ru2 -- $usage; return 1 }
    case $1 in
      --tool) opt=$2 ;;
      --role) role=$2 ;;
      --check) check=$2 ;;
    esac
    shift 2
  done
  local name=${1:?$usage}
  shift
  tool=$(_agent_tool $opt) || return
  local -a reply flags
  local REPLY=
  if (( ! ${@[(I)--model]} )); then
    _agent_model $tool agent "$role" || return
    flags=($reply)
  fi
  local chosen=$REPLY goal=
  main=$(_agent_main) || return
  _agent_worktree --new $main $name || return
  [[ $1 != -* ]] && goal=$1
  _agent_task_new $main $name agent $tool "${chosen% *}" "${chosen#* }" "$goal" "$check"
  _agent_${tool}_start $flags "$@"
  _agent_window $name $main/$_agent_worktrees/$name $reply
}

# agent_inbox [--tool <t>] [file]: the inbox agent, which drafts answers to mail's and Slack's tasks, handed
# <file> (a prompt nvim's p in a todo view wrote, user/messages/tasks.lua). It works in
# ${XDG_STATE_HOME:-~/.local/state}/inbox-tasks/agent (mode 700), not in a repo, and writes its drafts to
# drafts/ there; it sends nothing. When a pane already runs an agent there, the line asking it to read <file> is
# pasted into that pane's prompt, not sent, and the pane focused, as nvim's review comments are (you read it and
# press Enter); else the tool starts in a new tmux window named inbox, told to read <file>. Without a file, just
# goes there or starts it. --say <text> pastes <text> into the running agent's prompt instead, for a follow-up
# you finish typing (nvim's P: "About <task>: "); with no agent there it starts none and returns 3. Needs tmux.
#   agent_inbox ~/.local/state/inbox-tasks/agent/ask-20261130-140000.md
#   agent_inbox --say 'About mail-gmail-3fa2c1d0e9b84a77: '
function agent_inbox() {
  local opt tool pane say
  [[ $1 == --tool ]] && { opt=${2:?usage: agent_inbox [--tool <tool>] [file | --say <text>]}; shift 2 }
  [[ $1 == --say ]] && { say=${2:?usage: agent_inbox --say <text>}; shift 2 }
  local file=${1:-} dir=${XDG_STATE_HOME:-$HOME/.local/state}/inbox-tasks/agent
  [[ -n $TMUX ]] || { print -u2 "agent_inbox: needs tmux"; return 1 }
  [[ -z $file || -r $file ]] || { print -u2 "agent_inbox: can't read $file"; return 1 }
  tool=$(_agent_tool $opt) || return
  mkdir -p -m 700 $dir/drafts || return
  # tmux names a pane's directory with the links resolved
  dir=${dir:A}
  local ask=${say:-${file:+"Read ${file:t} in this folder and do what it asks: draft answers to the tasks in it."}}
  pane=$(tmux list-panes -a -f '#{E:@agent-pane}' -F $'#{pane_id}\t#{pane_current_path}' |
    awk -F '\t' -v dir=$dir '$2 == dir { print $1; exit }')
  [[ -z $pane && -n $say ]] && { print -u2 "agent_inbox: no inbox agent is running"; return 3 }
  if [[ -n $pane ]]; then
    [[ -n $ask ]] && { tmux set-buffer -b inbox -- $ask && tmux paste-buffer -p -b inbox -t $pane || return }
    tmux select-window -t $pane \; select-pane -t $pane
    tmux switch-client -t $pane 2> /dev/null
    return 0
  fi
  local -a reply
  _agent_${tool}_start ${ask:+$ask}
  _agent_window inbox $dir $reply
}

# agent_ci [--tool <t>] [--role <r>] <number>: an agent that fixes the failing checks of pull request <number>
# of this repo, on the model of the role code unless --role names another (_agent_model),
# from the GitHub picker's f (cmd+g, config/github/inbox) or by hand in a clone of the repo. It makes the worktree
# ci-<number> on a branch worktree-ci-<number> at the pull request's head (not on the pull request's own
# branch, which is often checked out in the clone already, and git checks a branch out in one place only), then
# starts the tool in a window as `agent` does, told which checks failed and how to read their logs with gh, to
# commit a fix without pushing, or say the failure looks flaky. You push it with
# `git push origin HEAD:<branch>`; agent_done ci-<number> cleans up as for any agent. Pull requests from forks
# are refused: their branch isn't on origin.
#   agent_ci 15607
function agent_ci() {
  local opt tool role=
  local usage='usage: agent_ci [--tool <tool>] [--role <role>] <pull request number>'
  while [[ $1 == --(tool|role) ]]; do
    [[ -n $2 ]] || { print -ru2 -- $usage; return 1 }
    [[ $1 == --tool ]] && opt=$2 || role=$2
    shift 2
  done
  local number=${1:?$usage}
  tool=$(_agent_tool $opt) || return
  local -a reply flags
  local REPLY=
  _agent_model $tool agent_ci "$role" || return
  flags=($reply)
  local chosen=$REPLY
  local main
  main=$(_agent_main) || return
  local name=ci-$number wt=$main/$_agent_worktrees/ci-$number
  if [[ -d $wt ]]; then
    print -u2 "$name exists: agent_resume $name goes back to it, agent_done $name removes it"
    return 1
  fi
  local pr
  pr=$(cd $main && gh pr view $number --json title,url,headRefName,isCrossRepository \
    --jq '[.title, .url, .headRefName, .isCrossRepository] | @tsv') || return
  local -a fields=("${(@ps:\t:)pr}")
  local title=$fields[1] url=$fields[2] branch=$fields[3]
  [[ $fields[4] == false ]] || { print -u2 "#$number comes from a fork: its branch isn't on origin"; return 1 }
  # the failing checks, each with how to read its log: GitHub Actions' links name the run. One line: the prompt
  # is typed into the agent's window, where a newline would be Enter
  local checks
  checks=$(cd $main && gh pr checks $number --json name,bucket,link --jq '[.[] | select(.bucket == "fail")
    | ((.link | capture("/actions/runs/(?<run>[0-9]+)").run) // null) as $run
    | "\(.name) (" + (if $run then "gh run view \($run) --log-failed" else .link end) + ")"] | join("; ")' \
    2> /dev/null)
  [[ -n $checks ]] || { print -u2 "#$number has no failing checks"; return 1 }

  print "=> fetching #$number's head"
  git -C $main fetch -q origin pull/$number/head && git -C $main worktree add -q -b worktree-$name $wt FETCH_HEAD ||
    return
  local prompt="CI failed on pull request #$number ($title, $url). This worktree is at its head, on a local \
branch worktree-$name; the pull request's branch on origin is $branch. The failing checks, each with the \
command that prints its log (long: read the end first): $checks. Find the cause and fix it, and run the \
same check locally if the repo lets you. Commit the fix but don't push: I review it, and you end by telling \
me to push it with git push origin HEAD:$branch. If the failure looks flaky or has nothing to do with this \
pull request, say so instead of changing code."
  print "=> $name: when its fix is in, push it with: git -C $wt push origin HEAD:$branch"
  _agent_task_new $main $name ci $tool "${chosen% *}" "${chosen#* }" "fix the failing checks of #$number ($title)" ""
  _agent_${tool}_start $flags $prompt
  _agent_window $name $wt $reply
}

# _agent_window [--pane] <name> <dir> <command...>: runs the command in <dir>, inside tmux in a new window named
# <name> that stays a shell once the command exits, outside tmux right here. With --pane it splits the window
# that already has a pane in <dir> instead (the agent's own, in any session) and goes there; a new window when
# none has. Shared by agent, agent_ci, agent_resume and agent_review.
function _agent_window() {
  local split=0
  [[ $1 == --pane ]] && { split=1; shift }
  local name=$1 dir=$2
  shift 2
  if [[ -z $TMUX ]]; then
    (cd $dir && "$@")
    return
  fi
  local pane window
  (( split )) && window=$(tmux list-panes -a -F $'#{window_id}\t#{pane_current_path}' |
    awk -F '\t' -v dir=$dir '$2 == dir || index($2, dir "/") == 1 { print $1; exit }')
  if [[ -n $window ]]; then
    pane=$(tmux split-window -h -P -F '#{pane_id}' -t "$window" -c "$dir") || return
    tmux switch-client -t "$pane"
  else
    pane=$(tmux new-window -P -F '#{pane_id}' -n "$name" -c "$dir") || return
  fi
  tmux send-keys -t "$pane" "${(j: :)${(q)@}}" Enter
}

# _agent_main: the repo's main checkout, where $_agent_worktrees/ lives, from anywhere in the repo or a worktree
function _agent_main() {
  local main=${"$(git worktree list --porcelain 2> /dev/null | head -1)"#worktree }
  [[ -n $main ]] || { print -u2 "not in a git repo"; return 1 }
  print -r -- $main
}

# _agent_sessions <main>: the conversations of the agents of the repo at <main>, every tool's, newest first, one
# per line: transcript<tab>name<tab>last active<tab>title<tab>tool (each tool's _agent_<t>_sessions rows with
# its name added)
function _agent_sessions() {
  local tool
  for tool in ${(f)"$(_agent_tools)"}; do
    _agent_${tool}_sessions $1 | awk -v t=$tool '{ print $0 "\t" t }'
  done | sort -t $'\t' -k3,3r -s
}

# _agent_worktree [--new] <main> <name>: makes sure the agent's worktree exists. Without --new it re-creates
# one agent_done removed: on its branch if that's still there, else on a new worktree-<name> from what
# agent_done saved in refs/agents/<name>, or from the default branch once that holds the saved work (it was
# merged). With --new (`agent`: a new task) an existing worktree is reused, an existing branch worktree-<name>
# is checked out, else worktree-<name> starts from the default branch, never from refs/agents/<name>: a reused
# name starts fresh.
function _agent_worktree() {
  local fresh=0
  [[ $1 == --new ]] && { fresh=1; shift }
  local main=$1 name=$2 wt=$1/$_agent_worktrees/$2 branch=worktree-$2 saved=refs/agents/$2
  [[ -d $wt ]] && return
  if git -C $main rev-parse -q --verify refs/heads/$branch > /dev/null; then
    git -C $main worktree add -q $wt $branch || return
  else
    local base=$(_agent_default $main)
    if (( ! fresh )) && git -C $main rev-parse -q --verify $saved > /dev/null &&
      ! git -C $main merge-base --is-ancestor $saved $base; then
      base=$saved
    fi
    git -C $main worktree add -q -b $branch $wt $base || return
    print "made $name's worktree on $branch from ${base#refs/}"
  fi
  # an ended task brought back is open again (a new task, --new, gets its record from its caller)
  (( fresh )) || _agent_task_state $wt open "brought back"
}

# _agent_default <main>: the default branch: origin's, else main or master when there is one, else the one
# checked out in <main> (a repo without a remote, where any branch may be out)
function _agent_default() {
  local default=${"$(git -C $1 symbolic-ref --short refs/remotes/origin/HEAD 2> /dev/null)"#origin/} b
  if [[ -z $default ]]; then
    for b in main master; do
      git -C $1 rev-parse -q --verify refs/heads/$b > /dev/null && { default=$b; break }
    done
  fi
  print -r -- ${default:-"$(git -C $1 rev-parse --abbrev-ref HEAD)"}
}

# _agent_model <tool> <command> [role]: the model a command starts the tool on: the role's, else the command's
# default role's, from config/agent/models.json (docs/agent.md, "Tasks and roles"). Sets `reply` to the tool's
# flags for it (_agent_<t>_model) and REPLY to "<role> <model>", both empty when there is no role or the table
# doesn't list the tool (the tool's own default model then). Fails, saying why, for an unknown role and for one
# whose model for the tool is null.
function _agent_model() {
  local tool=$1 cmd=$2 role=$3 models=$real_script_dir/config/agent/models.json model
  reply=() REPLY=
  [[ -n $role ]] || role=$(jq -r --arg c "$cmd" '.defaults[$c] // empty' $models 2> /dev/null)
  [[ -n $role ]] || return 0
  if ! jq -e --arg r "$role" '.roles | has($r)' $models > /dev/null 2>&1; then
    print -u2 "unknown role $role; known: $(jq -r '.roles | keys | join(", ")' $models 2> /dev/null) ($models)"
    return 1
  fi
  model=$(jq -r --arg r "$role" --arg t "$tool" \
    '.roles[$r] | if has($t) then .[$t] // "null" else "" end' $models)
  [[ -n $model ]] || return 0
  [[ $model != null ]] || { print -u2 "$tool has no model for the role $role ($models): use another tool"; return 1 }
  _agent_${tool}_model $model
  REPLY="$role $model"
}

# The task record (docs/agent.md, "Tasks and roles"): what an agent was asked to do and how it went, across its
# sessions, its review and its landing. One per agent, keyed by its worktree's path, so the check gate
# (config/agent/hooks/gate.sh) finds it from the directory alone. Written by agent, agent_ci, agent_review,
# agent_land, agent_done, _agent_worktree and agent_ask_edit; read by gate.sh and agent_resume --tasks.
# State: ${XDG_STATE_HOME:-~/.local/state}/agent/tasks/<the worktree's path with / as ->.json, one JSON object,
# rewritten whole:
#   name, repo (the main checkout), worktree, kind (agent|ci|ask), goal (the prompt it was started with, at
#   most 300 characters; empty without one), check (the command that says it's done; empty: git config
#   agent.check), tool, role and model (as last started; empty: the tool's default), state
#   (open|review|landed|dropped), result (how it ended), created and updated (epoch seconds), history (one
#   {at, state, note} per change). The sessions aren't copied in: the run log's records that ran in the
#   worktree are its sessions.
# A name used again after its task ended starts a new record; the old one stays as <key>.<created>.json.

# _agent_task_file <worktree>: the path of that worktree's task record
function _agent_task_file() {
  print -r -- ${XDG_STATE_HOME:-$HOME/.local/state}/agent/tasks/${${1:A}//\//-}.json
}

# _agent_task <worktree> <jq filter> [jq options…]: applies the filter to the worktree's record ({} when there's
# none, $now is the time) and writes the result back whole, with updated set
function _agent_task() {
  local f=$(_agent_task_file $1) filter=$2 old='{}'
  shift 2
  mkdir -p ${f:h} || return
  [[ -r $f ]] && old=$(<$f)
  if print -r -- $old | jq --argjson now $(date +%s) "$@" "$filter | .updated = \$now" > $f.$$ 2> /dev/null; then
    mv $f.$$ $f
  else
    rm -f $f.$$
    return 1
  fi
}

# _agent_task_new <main> <name> <kind> <tool> <role> <model> <goal> <check>: the record of a task started on
# the agent <name>: a new one, or the open one with this start's tool, role and model (its goal and check kept
# unless given anew). One whose task ended is set aside as <key>.<created>.json first.
function _agent_task_new() {
  local wt=$1/$_agent_worktrees/$2 f
  f=$(_agent_task_file $wt)
  [[ -r $f && $(jq -r .state $f 2> /dev/null) == (landed|dropped) ]] &&
    mv $f ${f%.json}.$(jq -r .created $f).json
  _agent_task $wt '
    (if .name then . else {name: $name, repo: $repo, worktree: $wt, kind: $kind, goal: "", check: "",
      state: "open", result: "", created: $now, history: [{at: $now, state: "open", note: "started"}]} end)
    | .tool = $tool | .role = $role | .model = $model
    | if $goal != "" then .goal = ($goal | gsub("\\s+"; " ") | ltrimstr(" ") | .[0:300]) else . end
    | if $check != "" then .check = $check else . end' \
    --arg name "$2" --arg repo "$1" --arg wt "${wt:A}" --arg kind "$3" --arg tool "$4" --arg role "$5" \
    --arg model "$6" --arg goal "$7" --arg check "$8"
}

# _agent_task_state <worktree> <state> <note>: moves the worktree's task to <state> (open, review, landed or
# dropped), with <note> in its history and, when it ends, as its result. Nothing without a record (an agent from
# before the records); nothing when it's in that state already, unless it's review (each review is noted).
function _agent_task_state() {
  local f=$(_agent_task_file $1)
  [[ -r $f ]] || return 0
  [[ $2 != review && $(jq -r .state $f 2> /dev/null) == $2 ]] && return 0
  _agent_task $1 '.state = $s | .history += [{at: $now, state: $s, note: $n}]
    | .result = (if $s == "landed" or $s == "dropped" then $n else "" end)' --arg s "$2" --arg n "$3"
}

# _agent_task_check <worktree> <main>: the command that says the worktree's task is done: the record's check,
# else `git config agent.check` of the repo; empty when neither is set
function _agent_task_check() {
  local f=$(_agent_task_file $1) cmd=
  [[ -r $f ]] && cmd=$(jq -r '.check // empty' $f 2> /dev/null)
  print -r -- ${cmd:-"$(git -C $2 config agent.check)"}
}

# _agent_preview_cmd: the fzf preview command for a list of conversations whose first field is the transcript:
# each tool's _agent_<t>_preview, picked by where the transcript is
function _agent_preview_cmd() {
  local tool preview=
  for tool in ${(f)"$(_agent_tools)"}; do
    local -a reply
    _agent_${tool}_preview
    preview+="${reply[1]}) jq -r ${(q)reply[2]} {1} ;; "
  done
  print -r -- "case {1} in $preview esac"
}

# agent_resume [name | session id | --search [text] | --runs [--all]]: go back to an agent's conversation,
# also after agent_done removed its worktree. Without an argument, an fzf list of the repo's agent
# conversations, newest first, with the end of each in the preview; keys as in the cmd+shift+j agents popup
# (j/k, g/G, ctrl+d/u, / filters, jj, q quits). With a name, that agent's newest conversation; with a session
# id, that one. It resumes it with the tool that had it (_agent_<t>_resume) in the agent's worktree,
# re-created first if agent_done removed it (_agent_worktree), in a new window like `agent`. Piped, it
# prints the list instead.
# --search [text] finds a conversation by what was said in it instead (_agent_resume_search).
# --runs [--all] lists the run log instead: each session with its model, time, checks and commits
# (_agent_resume_runs). --tasks [--all] lists the tasks: each agent's goal, state and sessions
# (_agent_resume_tasks).
function agent_resume() {
  [[ $1 == --search ]] && { _agent_resume_search "${(@)argv[2,-1]}"; return }
  [[ $1 == --tasks ]] && { _agent_resume_tasks "${(@)argv[2,-1]}"; return }
  [[ $1 == --runs ]] && { _agent_resume_runs "${(@)argv[2,-1]}"; return }
  local main
  main=$(_agent_main) || return
  local -a rows=(${(f)"$(_agent_sessions $main)"})
  (( $#rows )) || { print -u2 "no agent conversations for $main"; return 1 }
  local row
  if [[ -n $1 ]]; then
    # by name (rows are newest first), else by session id (in the transcript's file name)
    row=${${(M)rows:#*$'\t'${(b)1}$'\t'*}[1]}
    [[ -n $row ]] || for row in $rows; do [[ ${row%%$'\t'*} == *${(b)1}* ]] && break || row=; done
    [[ -n $row ]] || { print -u2 "no agent conversation $1 (agent_resume lists them)"; return 1 }
  else
    local -a shown
    for row in $rows; do
      local -a cols=("${(@ps:\t:)row}")
      shown+="$cols[1]"$'\t'"${(r:16:)cols[2]} ${(r:6:)cols[5]} $cols[3]  $cols[4]  (${cols[1]:t:r})"
    done
    if [[ ! -t 1 ]]; then
      print -rl -- ${shown#*$'\t'}
      return
    fi
    # keys as in every picker (config/tmux/picker.zsh): opens in normal mode, / filters, jj back to j/k
    source $_fzf_picker
    row=$(print -rl -- $shown | picker resume \
      --header 'Enter resumes' \
      --preview "$(_agent_preview_cmd)" --preview-window "$picker_preview,wrap,follow") || return 0
    row=${(M)rows:#${(b)row%%$'\t'*}$'\t'*}
  fi
  local -a cols=("${(@ps:\t:)row}")
  local f=$cols[1] name=$cols[2]
  local -a reply
  _agent_worktree $main $name || return
  _agent_${cols[5]}_resume $f
  _agent_window $name $main/$_agent_worktrees/$name $reply
}

# jq definitions for the tools' _agent_<t>_search: snip($re) is the text around the first (case-insensitive)
# match of the regex, whitespace squashed; `when` turns a message's ISO timestamp into local YYYY-MM-DD HH:MM
typeset -g _agent_search_defs='def snip($re): match($re; "i") as $m
    | .[([$m.offset - 30, 0] | max):$m.offset + $m.length + 70] | gsub("\\s+"; " ");
  def when: .[0:19] + "Z" | fromdateiso8601 | strflocaltime("%Y-%m-%d %H:%M");
'

# _agent_search_terms <text>: sets reply=(<text as JSON writes it inside a string> <text as a regex>) for a
# tool's _agent_<t>_search: rg -F looks for the first in the transcripts' JSON lines, jq checks the second
# against the message's own text
function _agent_search_terms() {
  reply=("${(@f)$(jq -rn --arg q $1 '($q | tojson | .[1:-1]), ($q | gsub("(?<c>[^A-Za-z0-9 _])"; "\\" + .c))')}")
}

# _agent_search <text>: the conversations of every tool, of any project, in which <text> was said (at least two
# characters, case-insensitive, taken as one phrase), newest first, at most 100, one per line:
# transcript<tab>what fzf shows<tab>cwd<tab>tool. What it shows: when, the tool, the project (repo/agent for
# an agent's worktree) and the text around the match. Reads the transcripts only.
function _agent_search() {
  (( $#1 >= 2 )) || return 0
  local tool
  for tool in ${(f)"$(_agent_tools)"}; do
    _agent_${tool}_search $1 | awk -v t=$tool '{ print $0 "\t" t }'
  done | sort -t $'\t' -k3,3r -s | head -100 | awk -F '\t' '{
    proj = $2
    if (match($2, /\/[^\/]+\/\.claude\/worktrees\/[^\/]+/)) {
      proj = substr($2, RSTART + 1, RLENGTH - 1); sub(/\/\.claude\/worktrees\//, "/", proj)
    } else { n = split($2, p, "/"); proj = p[n] }
    printf "%s\t%s %-6s %-24.24s  %s\t%s\t%s\n", $1, $3, $5, proj, $4, $2, $5 }'
}

# _agent_resume_search [text]: agent_resume --search. A picker that searches as you type (rg and jq over the
# transcripts, a moment after the last key) with the conversation's preview; Enter resumes it with its tool in
# the directory it ran in (an agent's worktree that agent_done removed is made again). Piped, it prints the
# matches of <text>. The picker's own filter is off, the typed text is the search: `jj` leaves typing to move
# with j/k, Esc clears the text.
function _agent_resume_search() {
  local text="$*" row
  if [[ ! -t 1 ]]; then
    [[ -n $text ]] || { print -u2 "usage: agent_resume --search <text>"; return 1 }
    _agent_search $text | cut -f2
    return
  fi
  # fzf runs the search in a shell of its own, which has none of these functions: a bare zsh that sources the
  # files the layer and its tools are defined in
  zmodload zsh/parameter
  local -a files=($functions_source[_agent_search])
  local tool
  for tool in ${(f)"$(_agent_tools)"}; do files+=$functions_source[_agent_${tool}_start]; done
  local script='for f in "${@[1,-2]}"; do source $f; done; _agent_search "${@[-1]}"'
  local reload="sleep 0.1; zsh -f -c ${(q)script} _ ${(j: :)${(@q)files}} {q}"
  source $_fzf_picker
  row=$(picker search --insert --disabled --query "$text" \
    --bind "start:+reload:$reload" --bind "change:reload:$reload" \
    --header 'type to search · Enter resumes · jj for j/k' \
    --preview "$(_agent_preview_cmd)" --preview-window "$picker_preview,wrap,follow") || return 0
  local -a cols=("${(@ps:\t:)row}")
  _agent_resume_at $cols[1] $cols[3] $cols[4]
}

# _agent_resume_at <transcript> <cwd> <tool>: resumes that conversation with its tool, in a new window in the
# directory it ran in; an agent's worktree that agent_done removed is made again first. For a list of
# conversations of any project (agent_resume --search and --runs).
function _agent_resume_at() {
  local transcript=$1 cwd=$2 tool=$3
  if [[ ! -d $cwd ]]; then
    [[ $cwd == */$_agent_worktrees/* ]] &&
      _agent_worktree ${cwd%%/$_agent_worktrees/*} ${${cwd#*/$_agent_worktrees/}%%/*}
    [[ -d $cwd ]] || { print -u2 "$cwd isn't there any more"; return 1 }
  fi
  local -a reply
  _agent_${tool}_resume $transcript
  _agent_window ${cwd:t} $cwd $reply
}

# _agent_resume_runs [--all]: agent_resume --runs, the run log (runs.sh in config/agent/hooks, docs/agent.md,
# "Looking back at runs"): the sessions of this repo and its agents' worktrees, every tool's, newest first
# (--all: of every project), one line each: when it was last active, the tool, the model, the time spent in
# turns, the turns, the check gate's last result (✓ passed, ✗ failed, · not run), the commits made, the
# project (repo/agent for an agent's worktree) and the task. A picker with the conversation in the preview;
# Enter resumes it (_agent_resume_at). Piped, it prints the lines. Reads runs.sh's records and gate.sh's
# state; changes nothing.
function _agent_resume_runs() {
  setopt local_options bare_glob_qual
  local state=${XDG_STATE_HOME:-$HOME/.local/state} repo= row g
  [[ $1 == --all ]] || { repo=$(_agent_main) || return }
  local -a files=($state/agent/runs/*.json(N))
  (( $#files )) || { print -u2 "no runs logged yet (runs.sh logs each agent session from its first prompt)"; return 1 }
  # the gate's last result per session: the second word of agent-gate/<session>/checked
  local gates=$(for g in $state/agent-gate/*/checked(N); do print -r -- "${g:h:t} ${"$(<$g)"##* }"; done |
    jq -Rn '[inputs | split(" ") | {(.[0]): .[1]}] | add // {}')
  local rows=$(jq -rs --arg repo "$repo" --arg wt "/$_agent_worktrees/" --argjson gates $gates '
    def pad($n): tostring | if length >= $n then .[0:$n] else . + " " * ($n - length) end;
    def took: if . >= 3600 then "\(. / 3600 | floor)h\(. % 3600 / 60 | floor)m"
      elif . >= 60 then "\(. / 60 | floor)m" else "\(.)s" end;
    map(select(.transcript != "" and ($repo == "" or .repo == $repo))) | sort_by(-.updated) | .[]
    | (.repo | if . == "" then null else split("/")[-1] end) as $proj
    | ((.cwd | index($wt)) as $i | if $i then .cwd[$i + ($wt | length):] | split("/")[0] else null end) as $agent
    | [.transcript,
       "\(.updated | strflocaltime("%Y-%m-%d %H:%M")) \(.tool | pad(6)) \(.model | ltrimstr("claude-") | pad(12)) \(.active | took | pad(6)) \(.turns | pad(3)) \({pass: "✓", fail: "✗"}[$gates[.session] // ""] // "·") \(if .commits > 0 then "+\(.commits)" else "" end | pad(4)) \([$proj // (.cwd | split("/")[-1]), $agent] | map(select(.)) | join("/") | pad(20)) \(if .kind == "ask" then "[ask] " else "" end)\(.task)",
       .cwd, .tool] | @tsv' $files)
  [[ -n $rows ]] || { print -u2 "no runs logged for $repo yet (agent_resume --runs --all lists every project's)"; return 1 }
  if [[ ! -t 1 ]]; then
    print -r -- $rows | cut -f2
    return
  fi
  source $_fzf_picker
  row=$(print -r -- $rows | picker runs \
    --header='when · tool · model · time in turns · turns · checks · commits · project · task' --header 'Enter resumes' \
    --preview "$(_agent_preview_cmd)" --preview-window "$picker_preview,wrap,follow") || return 0
  local -a cols=("${(@ps:\t:)row}")
  _agent_resume_at $cols[1] $cols[3] $cols[4]
}

# _agent_resume_tasks [--all]: agent_resume --tasks, the task records (_agent_task_new, docs/agent.md, "Tasks
# and roles") of this repo's agents, newest first (--all: of every project), one line each: when it last
# changed, its state, the tool, the model (the record's, else the one its last session ran on), its sessions in
# the run log and their time in turns, the check gate's last result in its last session (✓ ✗ ·), project/name
# and the goal ([ci] or [ask] in front for those kinds; the first session's prompt when it had none). A picker
# with the record in the preview; Enter resumes its last session (_agent_resume_at). Piped, it prints the lines.
# Reads the records, runs.sh's and gate.sh's state; changes nothing.
function _agent_resume_tasks() {
  setopt local_options bare_glob_qual
  local state=${XDG_STATE_HOME:-$HOME/.local/state} repo= row g
  [[ $1 == --all ]] || { repo=$(_agent_main) || return }
  local -a tasks=($state/agent/tasks/*.json(N)) runs=($state/agent/runs/*.json(N))
  (( $#tasks )) || { print -u2 "no tasks recorded yet (agent, agent_ci and agent_ask_edit record them)"; return 1 }
  local gates=$(for g in $state/agent-gate/*/checked(N); do print -r -- "${g:h:t} ${"$(<$g)"##* }"; done |
    jq -Rn '[inputs | split(" ") | {(.[0]): .[1]}] | add // {}')
  local rows=$(cat /dev/null $runs | jq -rn --arg repo "$repo" --argjson gates $gates --slurpfile tasks <(
    for g in $tasks; do jq -c --arg f $g '. + {file: $f}' $g; done) '
    def pad($n): tostring | if length >= $n then .[0:$n] else . + " " * ($n - length) end;
    def took: if . >= 3600 then "\(. / 3600 | floor)h\(. % 3600 / 60 | floor)m"
      elif . >= 60 then "\(. / 60 | floor)m" else "\(.)s" end;
    [inputs] as $runs
    | $tasks | map(select($repo == "" or .repo == $repo)) | sort_by(-.updated) | .[]
    | .worktree as $w
    | ([$runs[] | select(.cwd == $w or (.cwd | startswith($w + "/")))] | sort_by(.started)) as $rs
    | ($rs | last) as $last
    | [.file,
       "\(.updated | strflocaltime("%Y-%m-%d %H:%M")) \(.state | pad(7)) \(.tool | pad(6)) \(if .model != "" then .model else ($last.model // "" | ltrimstr("claude-")) end | pad(12)) \($rs | length | pad(3)) \([$rs[].active] | add // 0 | took | pad(6)) \({pass: "✓", fail: "✗"}[$gates[$last.session // ""] // ""] // "·") \("\(.repo | split("/")[-1])/\(.name)" | pad(24)) \(if .kind != "agent" then "[\(.kind)] " else "" end)\(if .goal != "" then .goal else ($rs[0].task // "") end)",
       ($last.transcript // ""), $w, ($last.tool // .tool)] | @tsv')
  [[ -n $rows ]] || { print -u2 "no tasks recorded for $repo yet (agent_resume --tasks --all lists every project's)"; return 1 }
  if [[ ! -t 1 ]]; then
    print -r -- $rows | cut -f2
    return
  fi
  local preview='jq -r '\''"\(.name): \(.state)\(if .result != "" then " — \(.result)" else "" end)",
    "goal:  \(if .goal != "" then .goal else "(none given)" end)",
    "check: \(if .check != "" then .check else "git config agent.check" end)",
    "tool:  \(.tool)\(if .model != "" then " on \(.model) (role \(.role))" else ", its default model" end)",
    "", (.history[] | "\(.at | strflocaltime("%Y-%m-%d %H:%M"))  \(.state)  \(.note)")'\'' {1}'
  source $_fzf_picker
  row=$(print -r -- $rows | picker tasks \
    --header 'changed · state · tool · model · sessions · time in turns · checks · project/name · goal — Enter resumes · / filters · q quits' \
    --preview $preview --preview-window "$picker_preview,wrap") || return 0
  local -a cols=("${(@ps:\t:)row}")
  [[ -n $cols[3] ]] || { print -u2 "$(jq -r .name $cols[1]): no session logged for it yet"; return 1 }
  _agent_resume_at $cols[3] $cols[4] $cols[5]
}

# agent_lessons: the lessons the lesson review proposed at the end of earlier sessions (review.sh in
# config/agent/hooks, docs/agent.md, "Lessons from a session") in nvim's lessons reader (:Lessons,
# config/nvim/lua/user/lessons): the list on the left, the lesson under the cursor on the right; a adds it to
# its file, cc rewords it first, dd drops it, u takes the last one back. Taken and dropped lessons stay in
# review.sh's done.jsonl. Piped, it prints the list instead.
# agent_lessons backfill [n]: reviews the n (default 10) newest sessions of this project that were never
# reviewed (from before the hook, or ended without it), one after another, and then shows their lessons.
function agent_lessons() {
  local review=$real_script_dir/config/agent/hooks/review.sh
  if [[ $1 == backfill ]]; then
    $review backfill $PWD ${2:-10} || return
    [[ -t 1 ]] || return 0
  elif [[ ! -t 1 ]]; then
    $review list | cut -f2-
    return
  fi
  [[ -n $($review list) ]] || { print "no lessons waiting"; return 0 }
  nvim +Lessons
}

# agent_done [--force] [name]: finish an agent started with `agent`. Without a name, lists the repo's agent
# worktrees: their branch, whether it's merged and whether there are uncommitted changes. With one, removes the
# worktree, deletes its branch and closes its tmux window, but only if nothing would be lost: no uncommitted
# changes and the branch merged into the default branch. --force deletes an unmerged branch too (uncommitted
# changes still stop it). Merged means in the local default branch or in origin's: an agent that pushed its
# work straight to origin leaves the local branch behind. A worktree with ignored files (.env, node_modules),
# which are in no commit, goes to the Trash whole instead of being removed.
function agent_done() {
  setopt local_options bare_glob_qual
  local force=0
  [[ $1 == --force ]] && { force=1; shift }
  local main
  main=$(_agent_main) || return
  local root=$main/$_agent_worktrees default=$(_agent_default $main)
  local -a merged_into=($default)
  git -C $main rev-parse -q --verify refs/remotes/origin/$default > /dev/null && merged_into+=origin/$default
  _agent_merged() {
    local ref
    for ref in $merged_into; do git -C $main merge-base --is-ancestor $1 $ref && return; done
    return 1
  }

  if [[ -z $1 ]]; then
    local wt branch tip state
    for wt in $root/*(N/); do
      branch=$(git -C $wt branch --show-current) tip=$(git -C $wt rev-parse HEAD)
      if _agent_merged $tip; then state="merged"
      else
        local ahead=$(git -C $main rev-list --count $default..$tip)
        state="$ahead commit${${ahead:#1}:+s} not in $default"
      fi
      [[ -n $(git -C $wt status --porcelain) ]] && state+=", uncommitted changes"
      print "${wt:t}  (${branch:-detached}: $state)"
    done
    return
  fi

  local name=$1 wt=$root/$1
  [[ -d $wt ]] || { print -u2 "no agent worktree $wt"; return 1 }
  local branch=$(git -C $wt branch --show-current) tip=$(git -C $wt rev-parse HEAD)
  if [[ -n $(git -C $wt status --porcelain) ]]; then
    print -u2 "$name has uncommitted changes; commit or discard them first:"
    git -C $wt status --short >&2
    return 1
  fi
  if ! _agent_merged $tip && (( ! force )); then
    print -u2 "${branch:-$name} isn't merged into $default; merge it, or agent_done --force $name to drop it:"
    git -C $main log --oneline $default..$tip >&2
    return 1
  fi
  # the task ends here, unless agent_land already said how
  if _agent_merged $tip; then
    _agent_task_state $wt landed "merged into $default"
  else
    _agent_task_state $wt dropped "dropped unmerged at ${tip[1,8]}, kept in refs/agents/$name"
  fi

  # the window `agent` opened, unless it's the one running this. It goes first: closing it ends the tool,
  # and one that locks its worktree (claude -w did) holds the lock for as long as it runs
  if [[ -n $TMUX ]]; then
    local window=$(tmux list-windows -F '#{window_id} #{window_name}' | awk -v n=$name '$2 == n { print $1; exit }')
    [[ -n $window && $window != $(tmux display-message -p '#{window_id}') ]] && tmux kill-window -t $window
  fi
  # wait up to 2 s for the tool to unlock; a lock whose tool no longer runs (pid in the reason) is lifted
  local lock i
  for i in {1..20}; do
    lock=$(git -C $main worktree list --porcelain | awk -v wt=$wt '
      $1 == "worktree" { here = ($2 == wt) } here && $1 == "locked" { print; exit }')
    [[ -z $lock ]] && break
    sleep 0.1
  done
  if [[ -n $lock ]]; then
    local pid=${${lock#*pid }%% *}
    if [[ $pid == <-> ]] && kill -0 $pid 2> /dev/null; then
      print -u2 "$name is still locked by a running tool (pid $pid); quit it first"
      return 1
    fi
    git -C $main worktree unlock $wt
  fi

  [[ $PWD == $wt(|/*) ]] && cd $main
  # git removes a worktree's ignored files (.env, node_modules) with it, and those are in no commit: a
  # worktree that has any goes to the Trash whole. Where the Trash can't be written (Claude Code's sandbox),
  # git removes it and this says what went.
  local -a ignored=(${(f)"$(git -C $wt status --porcelain --ignored)"})
  ignored=(${${(M)ignored:#'!! '*}#'!! '})
  if (( $#ignored )) && mkdir -p ~/.Trash && mv $wt ~/.Trash/agent-$name-$(date +%s) 2> /dev/null; then
    git -C $main worktree prune
    print "$name's worktree is in the Trash, with its ignored files: ${(j:, :)ignored}"
  else
    git -C $main worktree remove $wt || return
    (( $#ignored )) &&
      print -u2 "removed for good with the worktree (the Trash can't be written): ${(j:, :)ignored}"
  fi
  # the work is kept in refs/agents/<name>, which agent_resume re-creates the worktree from; the conversation
  # stays in the tool's own store
  git -C $main update-ref -m "agent_done $name" refs/agents/$name $tip
  [[ -n $branch ]] && git -C $main branch -D $branch
  print "kept $name's work and conversation: agent_resume $name brings it back"
  return 0
}

# _agent_not_behind <repo> <default>: fails, saying to pull, when the local default branch is behind origin's
# (what agent_land and gland (zsh/functions/git.zsh) land on is pushed afterwards, so it must contain origin's)
function _agent_not_behind() {
  if git -C $1 rev-parse -q --verify refs/remotes/origin/$2 > /dev/null &&
    ! git -C $1 merge-base --is-ancestor origin/$2 $2; then
    print -u2 "$2 is behind origin/$2; pull it first"
    return 1
  fi
}

# _agent_rebase_check <dir> <branch> <default> [command]: the steps agent_land and gland share, in <dir>
# where <branch> is checked out: rebase it onto <default> and run <command> (the repo's agent.check, none
# when empty) there. Returns 0 when both passed, 2 after a conflict (names the files on stderr, and the rebase
# is aborted, so the branch is as it was), 3 when the command failed (the caller says so in its own words, it
# knows the hint to give), 1 for any other rebase failure (git's own message).
function _agent_rebase_check() {
  local dir=$1 branch=$2 default=$3 cmd=$4 out
  if ! out=$(git -C $dir rebase -q $default 2>&1); then
    local conflicts=$(git -C $dir diff --name-only --diff-filter=U)
    git -C $dir rebase --abort 2> /dev/null
    [[ -n $conflicts ]] || { print -ru2 -- $out; return 1 }
    print -u2 "$branch conflicts with $default in:\n$conflicts"
    return 2
  fi
  [[ -z $cmd ]] && return 0
  print "checking $branch: $cmd"
  (cd $dir && eval $cmd) || return 3
}

# agent_land [--no-check] <name>: lands a finished agent on the default branch and finishes it, in one go
# instead of rebase, checks, merge and agent_done by hand. Stops at the first step that fails and says why:
# 1. the agent's work is committed (ask it to, in its window) and the local default branch isn't behind
#    origin's, since you push it afterwards
# 2. the agent's branch is rebased onto the default branch, in its worktree; a conflict undoes the rebase and
#    leaves it to the agent, who knows the change
# 3. the checks run in the worktree on the rebased branch: the task's own check (agent --check), else the
#    command in `git config agent.check`, set once per clone so nothing lands in the project; without either it
#    stops, --no-check lands unchecked
# 4. the default branch is fast-forwarded to the branch, the task is marked landed with what landed, then
#    agent_done removes the worktree, branch and window
# It never pushes: that stays yours.
function agent_land() {
  local check=1
  [[ $1 == --no-check ]] && { check=0; shift }
  local name=${1:?usage: agent_land [--no-check] <name>}
  local main
  main=$(_agent_main) || return
  local wt=$main/$_agent_worktrees/$name default=$(_agent_default $main) cmd
  [[ -d $wt ]] || { print -u2 "no agent worktree $wt"; return 1 }
  local branch=$(git -C $wt branch --show-current)
  [[ -n $branch ]] || { print -u2 "$name's worktree isn't on a branch (a rebase in progress?)"; return 1 }
  if [[ -n $(git -C $wt status --porcelain) ]]; then
    print -u2 "$name has uncommitted changes; ask it to commit them:"
    git -C $wt status --short >&2
    return 1
  fi
  _agent_not_behind $main $default || return
  if (( check )); then
    cmd=$(_agent_task_check $wt $main)
    [[ -n $cmd ]] || {
      print -u2 "no checks set for this repo or task: git config agent.check '<command>', or agent_land --no-check $name"
      return 1
    }
  fi
  if git -C $main merge-base --is-ancestor $branch $default; then
    print "$branch is already in $default"
    agent_done $name
    return
  fi

  _agent_rebase_check $wt $branch $default "$cmd"
  case $? in
    0) ;;
    2) print -u2 "ask $name to rebase onto $default, then land again"; return 1 ;;
    3) print -u2 "checks failed on $branch (rebased onto $default); fix them in $name, then land again"; return 1 ;;
    *) return 1 ;;
  esac
  local count=$(git -C $main rev-list --count $default..$branch)
  # the main checkout has the default branch out: merge there, so its files move too; else move the branch alone
  if [[ $(git -C $main branch --show-current) == $default ]]; then
    git -C $main merge -q --ff-only $branch || return
  else
    git -C $main fetch -q . $branch:$default || return
  fi
  print "landed $count commit${${count:#1}:+s} from $branch on $default; push it when you're ready"
  local how="landed $count commit${${count:#1}:+s} on $default at $(git -C $main rev-parse --short $default)"
  (( check )) && how+=", checked with $cmd" || how+=", unchecked"
  _agent_task_state $wt landed $how
  agent_done $name
}

# agent_review [--tool <t>] [--role <r>] <name> [args…]: a second agent that reviews an agent's committed branch
# while the agent is still there to fix what it finds, in the agent's worktree, in a pane beside the agent's own
# (a new window when it has none). How it reviews and keeps from editing is the tool's (_agent_<t>_review). It
# runs on the model of the role code, or of --role (judge for a review that mustn't miss anything,
# _agent_model); args go to the tool, and a --model there wins over the role. The task is marked in review.
function agent_review() {
  local opt tool role=
  local usage='usage: agent_review [--tool <tool>] [--role <role>] <name> [args...]'
  while [[ $1 == --(tool|role) ]]; do
    [[ -n $2 ]] || { print -ru2 -- $usage; return 1 }
    [[ $1 == --tool ]] && opt=$2 || role=$2
    shift 2
  done
  local name=${1:?$usage}
  shift
  tool=$(_agent_tool $opt) || return
  local -a reply flags
  local REPLY=
  if (( ! ${@[(I)--model]} )); then
    _agent_model $tool agent_review "$role" || return
    flags=($reply)
  fi
  local chosen=$REPLY
  local main
  main=$(_agent_main) || return
  local wt=$main/$_agent_worktrees/$name
  [[ -d $wt ]] || { print -u2 "no agent worktree $wt"; return 1 }
  local branch=$(git -C $wt branch --show-current)
  [[ -n $branch ]] || { print -u2 "$name's worktree isn't on a branch"; return 1 }
  [[ -n $(git -C $wt status --porcelain) ]] &&
    print -u2 "$name has uncommitted changes; only its commits are reviewed (ask it to commit first)"
  _agent_task_state $wt review "reviewed by $tool${chosen:+ (${chosen#* })}"
  _agent_${tool}_review $name $branch $(_agent_default $main) $flags "$@"
  _agent_window --pane $name $wt $reply
}

# _agent_resume: completion; agent_resume offers the agents with a conversation (with its title), agent_done
# the worktrees
function _agent_resume() {
  local main=$(_agent_main 2> /dev/null) row name
  [[ -n $main ]] || return 1
  local -a entries
  local -A seen
  for row in ${(f)"$(_agent_sessions $main)"}; do
    local -a f=("${(@ps:\t:)row}")
    (( $+seen[$f[2]] )) && continue
    seen[$f[2]]=1
    entries+="${f[2]//:/\\:}:$f[3]  $f[4]"
  done
  _describe agent entries
}

# _agent_done: completion for agent_done, agent_land and agent_review: the agents' worktrees and each one's flag
function _agent_done() {
  setopt local_options bare_glob_qual
  local main=$(_agent_main 2> /dev/null)
  [[ -n $main ]] || return 1
  local -a flag
  case $service in
    agent_done) flag=('--force[drop an unmerged branch]') ;;
    agent_land) flag=('--no-check[land without the checks]') ;;
    agent_review)
      local roles=$(jq -r '.roles | keys | join(" ")' $real_script_dir/config/agent/models.json 2> /dev/null)
      flag=("--tool[the reviewing tool]:tool:(${(f)$(_agent_tools)})" "--role[the role whose model reviews]:role:($roles)") ;;
  esac
  _arguments $flag "1:agent:($main/$_agent_worktrees/*(N/:t))"
}
# only once completion is set up (compdef exists before compinit has made _comps, e.g. in a script)
if (( $+functions[compdef] && $+_comps )); then
  compdef _agent_resume agent_resume
  compdef _agent_done agent_done agent_land agent_review
fi

# setup_agent: links zsh/bin/agent_ask as ~/.local/bin/agent_ask and agent_ask_edit (the same script, which
# reads its name), on PATH, so every agent tool's shell can run them: they don't load .zshrc, so they have none
# of these functions. A real file in their place goes to the Trash.
function setup_agent() {
  mkdir -p ~/.local/bin
  local name
  for name in agent_ask agent_ask_edit; do
    keep_real ~/.local/bin/$name && ln -sfn "$real_script_dir/zsh/bin/agent_ask" ~/.local/bin/$name || return
  done
}

# link_agent_skills <dir>: links each skill in config/agent/skills into <dir>, where a tool looks for skills
# (~/.claude/skills for Claude Code), and removes the links of skills the repo no longer has, also those that
# point into where the skills were before they moved to config/agent. <dir> may also hold skills the tool
# syncs itself (claude.ai's), so it stays a real directory and the skills are linked one by one; a real copy
# in a skill's place goes to the Trash. The claude wrapper runs it on every start, so a skill added here,
# pulled or not yet committed, is there without a setup step; with nothing to do it starts no process.
function link_agent_skills() {
  setopt local_options bare_glob_qual
  local dir=$1 skill link
  [[ -d $dir ]] || mkdir -p $dir
  for skill in $real_script_dir/config/agent/skills/*(N/); do
    link=$dir/${skill:t}
    [[ -L $link && $link -ef $skill ]] && continue
    keep_real $link && ln -sfn $skill $dir/${skill:t}
  done
  # (-@): links whose target is gone; only the ones into this repo, the rest aren't ours to remove
  for link in $dir/*(N-@); do
    [[ $(readlink $link) == $real_script_dir/config/(agent|claude)/skills/* ]] && rm $link
  done
  return 0
}

