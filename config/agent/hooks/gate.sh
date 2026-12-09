#!/bin/zsh
# Usage: gate.sh start   (UserPromptSubmit)    gate.sh stop   (Stop; the hook's JSON on stdin for both)
# The check gate: a turn that changed the repo can't end while the repo's checks fail. At the start of a turn
# it notes a fingerprint of the working tree (HEAD, the diff against it, the untracked files). At the end, if
# the tree is no longer what it was and not what was last checked, it runs the task's check (agent --check, in
# the worktree's task record, docs/agent.md, "Tasks and roles"), else the command in `git config agent.check`
# (the one agent_land runs, "Once per project"), in the repo's top directory. When
# that fails it tells the tool to carry on, with the check's last lines as the reason: {"decision":"block"},
# which Claude Code and Codex both read as "keep going with this as the next prompt". The agent can then fix it,
# or end the turn without changing anything more, which is let through with a warning: the failure may not be
# its own. After 3 blocks in a row it lets the turn end with a warning, so a check that can't pass never loops.
# Does nothing outside a git repo, without a check, with `git config agent.gate false`, and for a child of
# agent_ask (AGENT_ASK_DIR): answer.sh has already handed that turn's answer back when Stop runs.
# State, per session: ${XDG_STATE_HOME:-~/.local/state}/agent-gate/<session id>/ holds start (the fingerprint
# at the turn's start), checked ("<fingerprint> pass|fail" of the last check) and blocks (blocks in a row).

mode=$1
[[ $mode == (start|stop) && -z ${AGENT_ASK_DIR:-} ]] || exit 0
input=$(cat)
session=$(print -r -- $input | jq -r '.session_id // empty' 2> /dev/null)
cwd=$(print -r -- $input | jq -r '.cwd // empty' 2> /dev/null)
[[ -n $session && $session != *[^A-Za-z0-9_-]* && -d ${cwd:-$PWD} ]] || exit 0
top=$(git -C ${cwd:-$PWD} rev-parse --show-toplevel 2> /dev/null) || exit 0
# the task's own check, in the record agent wrote for this worktree (zsh/functions/agent.zsh, _agent_task_file),
# else the repo's
task=${XDG_STATE_HOME:-$HOME/.local/state}/agent/tasks/${${top:A}//\//-}.json
cmd=
[[ -r $task ]] && cmd=$(jq -r '.check // empty' $task 2> /dev/null)
[[ -n $cmd ]] || cmd=$(git -C $top config agent.check)
[[ -n $cmd && $(git -C $top config --type=bool agent.gate 2> /dev/null) != false ]] || exit 0

dir=${XDG_STATE_HOME:-$HOME/.local/state}/agent-gate/$session
mkdir -p $dir || exit 0

# fingerprint: one hash of HEAD, the diff of the tracked files against it and the untracked files' contents
fingerprint() {
  {
    git -C $top rev-parse -q --verify HEAD
    git -C $top -c core.fsmonitor=false diff HEAD --binary 2> /dev/null
    (cd $top && git -c core.fsmonitor=false ls-files -o --exclude-standard -z | xargs -0 git hash-object --)
  } 2> /dev/null | git hash-object --stdin
}

# block_count <n>: writes the number of blocks in a row
block_count() { print $1 > $dir/blocks }

# say <message>: lets the turn end, with a message for the user
say() { jq -n --arg m "$1" '{systemMessage: $m}' }

now=$(fingerprint)
if [[ $mode == start ]]; then
  # a prompt that Codex makes from a block isn't a new turn: keep the start of the one being fixed
  [[ -r $dir/blocks && $(<$dir/blocks) != 0 ]] || print -r -- $now > $dir/start
  exit 0
fi

[[ -r $dir/start && $(<$dir/start) == $now ]] && exit 0     # the turn changed nothing
typeset -a last=(${="$(cat $dir/checked 2> /dev/null)"})
if [[ $last[1] == $now ]]; then                             # nothing new since the last check
  block_count 0
  [[ $last[2] == fail ]] && say "The checks still fail ($cmd); the agent ended its turn without fixing them."
  exit 0
fi

out=$(cd $top && zsh -c "$cmd" 2>&1 < /dev/null)
rc=$?
if (( rc == 0 )); then
  print -r -- "$now pass" > $dir/checked
  block_count 0
  exit 0
fi
print -r -- "$now fail" > $dir/checked
typeset -i blocks=$(( $(cat $dir/blocks 2> /dev/null || print 0) + 1 ))
if (( blocks > 3 )); then
  block_count 0
  say "The checks still fail ($cmd) after 3 tries to fix them; the turn ends anyway."
  exit 0
fi
block_count $blocks
typeset -a lines=("${(@f)out}")
tail=${(F)lines[$(( $#lines > 60 ? $#lines - 59 : 1 )),-1]}
jq -n --arg r "The repo's checks failed after your changes (\`$cmd\`, exit $rc). Fix what they report and \
end your turn again; if the failure isn't from your change, say so and end your turn without changing more. \
The last lines:

$tail" '{decision: "block", reason: $r}'
exit 0
