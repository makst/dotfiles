#!/bin/zsh
# Usage: runs.sh start [tool]   (UserPromptSubmit)
#        runs.sh stop [tool]    (Stop)
#        runs.sh end [tool]     (SessionEnd)
#        the hook's JSON on stdin for all three; tool is claude (the default) or codex
# The run log (docs/agent.md, "Looking back at runs"): one record per agent session, in every tool, kept up to
# date as the session goes, so a run that never reaches SessionEnd (a closed pane, a crash) is still there.
# agent_resume --runs (zsh/functions/agent.zsh) lists them; they are also the data for comparing runs later.
# start notes when the turn began, and on the session's first prompt the task (that prompt), the directory and
# HEAD; stop adds the turn's time, the model the transcript names last and the commits made since the first
# HEAD; end marks the session ended. A turn that a hook kept going (the check gate's block) counts from the last
# stop; Codex's Interrupt runs stop too. Claude Code has no hook for an interrupted turn: its time is lost, and
# the next prompt starts a new turn. Does nothing for the lesson reviewer (AGENT_REVIEW) or without a session
# id; an agent_ask child is recorded with kind "ask".
# State: ${XDG_STATE_HOME:-~/.local/state}/agent/runs/<session>.json, one JSON object, rewritten whole:
#   session, tool, kind (agent|ask), task (the first prompt, at most 300 characters), cwd, repo (the main
#   checkout of cwd's repo, empty outside git), branch, head (HEAD at the first prompt), commits (made since),
#   model, transcript, started and updated (epoch seconds), turns, active (seconds spent in turns),
#   turn_start (epoch seconds of the turn going on, null between turns), ended (true after SessionEnd).
# Nothing is ever removed. The check gate's result isn't copied in: it runs at the same Stop, so
# agent_resume --runs reads it from gate.sh's own state (agent-gate/<session>/checked).

mode=$1 tool=${2:-claude}
[[ $mode == (start|stop|end) && -z ${AGENT_REVIEW:-} ]] || exit 0
input=$(cat)
session=$(print -r -- $input | jq -r '.session_id // empty' 2> /dev/null)
[[ -n $session && $session != *[^A-Za-z0-9_-]* ]] || exit 0
dir=${XDG_STATE_HOME:-$HOME/.local/state}/agent/runs
mkdir -p $dir || exit 0
f=$dir/$session.json
[[ $mode == end && ! -e $f ]] && exit 0     # a session without a prompt isn't a run
now=$(date +%s)

# the record so far, or a new one
if [[ -r $f ]]; then
  run=$(<$f)
else
  cwd=$(print -r -- $input | jq -r '.cwd // empty' 2> /dev/null)
  [[ -d $cwd ]] || cwd=$PWD
  repo=${"$(git -C $cwd worktree list --porcelain 2> /dev/null | head -1)"#worktree }
  run=$(jq -n --arg s $session --arg t $tool --arg k "${AGENT_ASK_DIR:+ask}" --arg c $cwd --arg r "$repo" \
    --arg h "$(git -C $cwd rev-parse -q --verify HEAD 2> /dev/null)" --argjson n $now \
    '{session: $s, tool: $t, kind: ($k | if . == "" then "agent" else . end), task: "", cwd: $c, repo: $r,
      branch: "", head: $h, commits: 0, model: "", transcript: "", started: $n, updated: $n, turns: 0,
      active: 0, turn_start: null, ended: false}')
fi
cwd=$(print -r -- $run | jq -r .cwd)
transcript=$(print -r -- $input | jq -r '.transcript_path // empty' 2> /dev/null)

case $mode in
  start)
    prompt=$(print -r -- $input | jq -r '.prompt // empty' 2> /dev/null)
    run=$(print -r -- $run | jq --arg p "$prompt" --argjson n $now '
      .turn_start = $n
      | if .task == "" then .task = ($p | gsub("\\s+"; " ") | ltrimstr(" ") | .[0:300]) else . end') ;;
  stop)
    model=
    [[ -r $transcript ]] && model=$(tail -n 400 $transcript | jq -r '
      if .type == "assistant" then .message.model // empty
      elif .type == "turn_context" then .payload.model // empty else empty end' 2> /dev/null | tail -1)
    # a tool that left the prompt out of UserPromptSubmit: the transcript's first prompt
    task=$(print -r -- $run | jq -r .task)
    [[ -z $task && -r $transcript ]] && task=$(head -n 200 $transcript | jq -r '
      if .type == "user" and (.message.content | type) == "string" then .message.content
      elif .type == "response_item" and .payload.role == "user" then .payload.content[]? | .text? // empty
      else empty end | select(startswith("<") or startswith("# AGENTS") | not)' 2> /dev/null | head -1)
    run=$(print -r -- $run | jq --arg p "$task" '.task = ($p | gsub("\\s+"; " ") | ltrimstr(" ") | .[0:300])')
    head=$(print -r -- $run | jq -r .head)
    typeset -i commits=0
    [[ -n $head ]] && commits=$(git -C $cwd rev-list --count $head..HEAD 2> /dev/null || print 0)
    branch=$(git -C $cwd branch --show-current 2> /dev/null)
    run=$(print -r -- $run | jq --arg m "$model" --arg b "$branch" --argjson c $commits --argjson n $now '
      .active += ($n - (.turn_start // .updated)) | .turns += 1 | .turn_start = null | .commits = $c
      | if $m != "" then .model = $m else . end | if $b != "" then .branch = $b else . end') ;;
  end)
    run=$(print -r -- $run | jq '.ended = true | .turn_start = null') ;;
esac

# rewritten whole through a temporary file, so a reader never sees half a record
print -r -- $run | jq --arg tr "$transcript" --argjson n $now \
  '.updated = $n | if $tr != "" then .transcript = $tr else . end' > $f.$$ 2> /dev/null && mv $f.$$ $f
rm -f $f.$$
exit 0
