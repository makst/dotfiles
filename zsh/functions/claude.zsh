#!/usr/bin/env zsh
# Shell functions for Claude Code on this Mac: the claude wrapper and Claude Code as a tool of the agent layer
# (config/claude, docs/claude.md; the layer itself is in agent.zsh). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does.

# claude [args…]: Claude Code with this Mac's settings on top of the shared config/claude/settings.json,
# passed with --settings so they never land in the repo:
# - this shell's SSH agent socket is allowed in the sandbox, so commits get signed there (git signs through
#   SSH_AUTH_SOCK, which zsh/.exports points at Secretive; the path differs per machine)
# - ~/.config/dotfiles/claude.json (setup_machine): plugins, marketplaces and anything else only this Mac uses
# - the project's .claude/settings.local.json enabledPlugins on top, because --settings outranks that file:
#   without this a project couldn't switch off a plugin that claude.json turns on
# - with --read-only (first; agent_ask's read-only child, _agent_claude_ask): it can't change the project's
#   files: the edit tools denied, Bash's sandbox denied writing the checkout and its .git, no command run
#   outside the sandbox (allowUnsandboxedCommands; an allowed `git diff --output=<file>` would write anywhere,
#   so that is denied too), and the default permission mode instead of auto mode. MCP tools and the network
#   aren't covered: it is read-only for files, not cut off
# Before it starts, claude_settings_merge brings ~/.claude/settings.json up to the repo's settings, and
# link_agent_skills links any skill added to config/agent/skills since the last start.
function claude() {
  claude_settings_merge
  link_agent_skills ~/.claude/skills
  local read_only=0
  [[ $1 == --read-only ]] && { read_only=1; shift }
  local machine=~/.config/dotfiles/claude.json settings='{}' merged
  local root=${"$(git rev-parse --show-toplevel 2> /dev/null)":-$PWD}
  local project=$root/.claude/settings.local.json
  [[ -S $SSH_AUTH_SOCK ]] &&
    settings=$(jq -nc --arg sock $SSH_AUTH_SOCK '{sandbox: {network: {allowUnixSockets: [$sock]}}}')
  if [[ -r $machine ]]; then
    merged=$(jq -c --argjson base $settings '$base * .' $machine) && settings=$merged ||
      print -u2 "$machine isn't valid JSON, starting without it"
  fi
  if [[ -r $project ]]; then
    merged=$(jq -c --argjson base $settings '$base * {enabledPlugins: (.enabledPlugins // {})}' $project) &&
      settings=$merged || print -u2 "$project isn't valid JSON, its plugins aren't applied"
  fi
  if (( read_only )); then
    local common=${"$(git rev-parse --path-format=absolute --git-common-dir 2> /dev/null)":-$root}
    settings=$(jq -c --arg root $root --arg common $common '.permissions.defaultMode = "default"
      | .permissions.deny = (.permissions.deny // []) + ["Edit", "Write", "NotebookEdit", "Bash(git * --output*)"]
      | .sandbox.allowUnsandboxedCommands = false
      | .sandbox.filesystem.denyWrite = (.sandbox.filesystem.denyWrite // []) + ([$root, $common] | unique)' \
      <<< $settings) || { print -u2 "claude --read-only: couldn't build its settings"; return 1 }
  fi
  # what it was started with, for reload_claude: a restart that resumes it can't give back other options
  local -a started=("$@")
  (( read_only )) && started=(--read-only "$@")
  [[ -n $TMUX_PANE ]] && tmux set -p -t $TMUX_PANE @agent-args "${(j: :)${(@q-)started}}" 2> /dev/null
  command claude --settings "$settings" "$@"
}

# reload_claude: restarts each Claude Code in a tmux pane that is idle or done (@agent, tmux-state.sh) with
# nothing typed in its prompt, resuming the same conversation (`claude -r <id>`, @agent-session), so it runs
# with the settings, hooks, skills and instructions as they are now: Claude Code reads them when it starts.
# reload_dotfiles runs it after a pull that changed them. It leaves alone and lists one that is working,
# waits for an answer, has background work running or a draft in its prompt, or was started with options a
# resume would drop (a review, agent_ask's --read-only; plain `claude`, -c, -r and -n restart). The
# restarts run in the background, a few seconds each (_claude_restart).
function reload_claude() {
  (( $+commands[tmux] )) && tmux list-sessions &> /dev/null || return 0
  local line pane state session args where
  local -a restarted left fields
  for line in ${(f)"$(tmux list-panes -a -f '#{@agent-session}' \
    -F $'#{pane_id}\t#{@agent}\t#{@agent-session}\t#{@agent-args}\t#S:#I')"}; do
    # not read with IFS=tab: it joins the tabs around an empty field, as it does spaces
    fields=("${(@ps:\t:)line}")
    pane=$fields[1] state=$fields[2] session=$fields[3] args=$fields[4] where=$fields[5]
    if [[ $state != (idle|done) ]]; then
      left+="$where: ${state:-starting}"
    elif ! _claude_plain_args ${(Q)${(z)args}}; then
      left+="$where: started with options ($args)"
    elif [[ $(tmux capture-pane -p -t $pane 2> /dev/null) == *' still running'* ]]; then
      left+="$where: has background work running"
    elif ! _claude_prompt_empty $pane; then
      left+="$where: has a draft"
    else
      _claude_restart $pane $session < /dev/null > /dev/null 2>&1 &!
      restarted+=$where
    fi
  done
  (( $#restarted )) && print -P "%F{blue}claude:%f restarting ${(j:, :)restarted}"
  (( $#left )) && print -P "%F{blue}claude:%f not restarted, \`reload_claude\` when they're free:" &&
    print -rl -- "  - "$^left
  return 0
}

# _claude_plain_args [args…]: succeeds when args are only what a resume can stand in for: -c/--continue,
# -r/--resume [id], -n/--name <name>.
function _claude_plain_args() {
  while (( $# )); do
    case $1 in
      -c|--continue) shift ;;
      -r|--resume) shift; if (( $# )) && [[ $1 != -* ]]; then shift; fi ;;
      -n|--name) shift 2 ;;
      *) return 1 ;;
    esac
  done
}

# _claude_prompt_empty <pane>: succeeds when Claude Code's prompt in <pane> has nothing typed in it: the
# lines between the last two rules (lines of ─) hold only the ❯, spaces and dim text (the placeholder,
# `Try "…"`, is drawn dim; what you type isn't). Anything else fails, so the pane is left alone.
function _claude_prompt_empty() {
  setopt local_options extended_glob
  local esc=$'\e' line box
  local -a lines=("${(@f)$(tmux capture-pane -p -e -t $1 2> /dev/null)}") rules
  local -i i
  for (( i = 1; i <= $#lines; i++ )); do
    line=${lines[i]//$esc\[[0-9;]#m}
    [[ $line == [[:space:]]#─##[[:space:]]# ]] && rules+=$i
  done
  (( $#rules >= 2 )) || return 1
  box=${(j::)lines[rules[-2]+1,rules[-1]-1]}
  box=${box//$esc\[2m[^$esc]#$esc\[(0|22)m}
  box=${box//$esc\[[0-9;]#m}
  [[ -z ${box//[❯[:space:]$' ']} ]]
}

# _claude_restart <pane> <session id>: quits the Claude Code in <pane> with /exit (in vim mode's insert mode
# first) and, once the pane's shell is back, types `claude -r <session id>` there (plain `claude` when the
# session has no conversation yet). When /exit asks first (work that would stop with it), it cancels that
# and leaves Claude running; it gives up too after 20 s when Claude hasn't quit.
function _claude_restart() {
  setopt local_options extended_glob
  local pane=$1 session=$2 i
  [[ $(tmux capture-pane -p -t $pane) == *'-- NORMAL --'* ]] && tmux send-keys -t $pane i
  tmux send-keys -t $pane -l /exit && sleep 0.3 && tmux send-keys -t $pane Enter
  for i in {1..100}; do
    sleep 0.2
    [[ $(tmux display -p -t $pane '#{pane_current_command}' 2> /dev/null) == zsh ]] && break
    # /exit asks first when something would stop with it (background shells, agents): stay
    if [[ $(tmux capture-pane -p -t $pane 2> /dev/null) == *'Esc to cancel'* ]]; then
      tmux send-keys -t $pane Escape
      return 1
    fi
    (( i == 100 )) && return 1
  done
  # the shell may reload itself first (reload_zsh); what's typed waits in the terminal for it
  sleep 0.5
  # a session without a message has no conversation to resume: a new one then
  local -a resume=(-r $session)
  [[ -n ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/*/$session.jsonl(#qN) ]] || resume=()
  tmux send-keys -t $pane -l "claude $resume" && tmux send-keys -t $pane Enter
}

# claude_settings_merge [repo local last]: merges the repo's settings (config/claude/settings.json) into
# Claude Code's own ~/.claude/settings.json, so what Claude Code writes there (/model, /plugin install, its own
# fields) stays out of the repo. The repo wins: every key it sets replaces the local value; a key only the
# local file has stays. A key the repo had last time (<last>, ~/.claude/settings.dotfiles.json, the repo's
# file as this last merged it) and has since dropped is dropped locally too, unless it was changed locally.
# Arrays are replaced whole. Each local value it replaces or drops is printed, and the file before the merge
# is kept as <local>.prev. A <local> that is still a link (into the repo, from before) becomes a real file.
# The arguments are for trying it on other files.
function claude_settings_merge() {
  local repo=${1:-$real_script_dir/config/claude/settings.json} local_file=${2:-~/.claude/settings.json}
  local last=${3:-~/.claude/settings.dotfiles.json} current='{}' previous='{}' out
  jq -e 'type == "object"' $repo > /dev/null 2>&1 ||
    { print -u2 "claude_settings_merge: $repo isn't a JSON object, $local_file left as it is"; return 1 }
  if [[ -e $local_file ]]; then
    current=$(jq -c . $local_file 2> /dev/null) && [[ $current == \{* ]] ||
      { print -u2 "claude_settings_merge: $local_file isn't a JSON object, fix it by hand"; return 1 }
  fi
  [[ -r $last ]] && previous=$(jq -c . $last 2> /dev/null) && [[ $previous == \{* ]] || previous='{}'
  # paths to every value that isn't an object, through object keys only (an array is one value)
  out=$(jq -c --argjson local $current --argjson last $previous '
    def leaves: [paths(type != "object") | select(all(.[]; type == "string"))];
    def at($p): try getpath($p) catch null;
    def show: if . == null then "(dropped)" else tojson | .[:60] end;
    leaves as $now
    | [$last | leaves | .[] | select(. as $p | any($now[]; . == $p) | not)
       | select(. as $p | ($local | at($p)) == ($last | at($p)))] as $dropped
    | (($local | delpaths($dropped)) * .) as $merged
    | {merged: $merged,
       changes: [$local | leaves | .[] | . as $p | select(($merged | at($p)) != ($local | at($p)))
         | "\(join(".")): \($local | at($p) | show) → \($merged | at($p) | show)"]}
    ' $repo) || { print -u2 "claude_settings_merge: couldn't merge $repo into $local_file"; return 1 }
  local -a changes=(${(f)"$(jq -r '.changes[]' <<< $out)"})
  if (( $#changes )) && [[ -e $local_file ]]; then
    cp $local_file $local_file.prev
    print -u2 "claude: the repo's settings replaced these in $local_file (before: $local_file.prev):"
    print -u2 -l -- "  "$^changes
  fi
  mkdir -p ${local_file:h} &&
    jq '.merged' <<< $out > $local_file.tmp.$$ && mv -f $local_file.tmp.$$ $local_file &&
    jq . $repo > $last.tmp.$$ && mv -f $last.tmp.$$ $last
}

# claude_tokens [days]: what Claude Code used in the last <days> days (default 7), read from the conversations
# in ~/.claude/projects, subagents included: per model, per project and the costliest sessions, in tokens and
# in dollars at API prices. On a plan nothing is billed, but the dollars put every model, cache read and write
# on one scale, so they show where the usage goes and whether a change cut it. Each request is logged once per
# content block with the same usage, so it is counted once per requestId. Requests Claude Code makes outside
# the conversation (titles, summaries) aren't logged and so aren't counted.
function claude_tokens() {
  setopt local_options bare_glob_qual
  local days=${1:-7}
  [[ $days == <-> ]] || { print -u2 "usage: claude_tokens [days]"; return 1 }
  local -a files=(~/.claude/projects/*/*.jsonl(N.m-$days) ~/.claude/projects/*/*/subagents/*.jsonl(N.m-$days))
  (( $#files )) || { print "No conversations in the last $days days"; return 0 }
  # $ per million tokens: input, output, cache read; a cache write is 1.25× input for 5 minutes, 2× for an hour
  # (API prices of 2026-10, claude-api skill)
  local prices='{"claude-opus-5-5": [4, 20, 0.2], "claude-sonnet-5-5": [2, 10, 0.2],
    "claude-haiku-5-5": [0.1, 0.5, 0.01], "claude-fable-5-1": [10, 50, 0.25]}'
  local since=$(( EPOCHSECONDS - days * 86400 ))
  jq -c --argjson since $since 'select(.type == "assistant" and .message.usage and .requestId
      and (.timestamp | sub("\\.[0-9]+"; "") | fromdateiso8601) >= $since)
    | .message.usage as $u
    | {r: .requestId, t: .timestamp, m: .message.model, s: .sessionId,
       p: (.cwd | sub("/\\.claude/worktrees/.*"; "")),
       in: ($u.input_tokens // 0), out: ($u.output_tokens // 0), read: ($u.cache_read_input_tokens // 0),
       w5: ($u.cache_creation.ephemeral_5m_input_tokens // 0),
       w1: ($u.cache_creation.ephemeral_1h_input_tokens // ($u.cache_creation_input_tokens // 0))}' \
    $files 2> /dev/null | jq -rs --argjson prices $prices --arg home $HOME '
    def tokens: if . < 1000 then tostring elif . < 999500 then "\(. / 1000 | round)k"
      else "\(. / 100000 | round / 10)M" end;
    # the cost of a group, with a + when some of its requests are on a model without a price, ? when all are
    def dollars: if .unpriced and .cost == 0 then "?"
      else "$\(.cost * 100 | round / 100)\(if .unpriced then "+" else "" end)" end;
    def cost: $prices[.m] as $p | if $p == null then null else
      (.in * $p[0] + .out * $p[1] + .read * $p[2] + .w5 * $p[0] * 1.25 + .w1 * $p[0] * 2) / 1e6 end;
    def total: {n: length, in: (map(.in) | add), w: (map(.w5 + .w1) | add), read: (map(.read) | add),
      out: (map(.out) | add), cost: (map(.cost // 0) | add), unpriced: any(.cost == null)};
    def row($name): [$name, (.n | tostring), (.in | tokens), (.w | tokens), (.read | tokens), (.out | tokens),
      dollars] | @tsv;
    def table($title; key; $limit):
      "\n\($title)\trequests\tinput\tcache write\tcache read\toutput\tcost",
      (group_by(key) | map({k: (.[0] | key), t: total}) | sort_by(-.t.cost) | .[:$limit][]
        | . as $g | $g.t | row($g.k // "?"));
    # a session belongs to the directory it started in, though Claude may cd elsewhere in it
    unique_by(.r) | map(. + {cost: cost}) | group_by(.s)
    | map((min_by(.t).p | sub("^" + $home; "~")) as $start | map(.p = $start)[])
    | (table("model"; .m; 20), table("project"; .p; 10), table("session"; "\(.s) \(.p)"; 5),
       "\n" + (total | row("all")))' | column -t -s $'\t'
}


# The agent layer's interface for Claude Code (zsh/functions/agent.zsh lists it), the first tool of the layer.

# _agent_claude_start [args…]: starts Claude Code, with a prompt and/or its own flags. It goes through the
# claude wrapper above: send-keys types the command into an interactive zsh, which has it.
function _agent_claude_start() { reply=(claude "$@") }

# _agent_claude_resume <transcript>: resumes the conversation whose transcript file is <transcript>
function _agent_claude_resume() { reply=(claude -r ${1:t:r}) }

# _agent_claude_model <model>: the flags that start Claude Code on <model> (an alias like sonnet, or a full id)
function _agent_claude_model() { reply=(--model $1) }

# _agent_claude_review <name> <branch> <default> [args…]: /code-review of <branch> in a conversation named
# "review <name>", with the edit tools taken away. The prompt goes first: --disallowedTools takes every word
# after it. <default> isn't needed: /code-review finds the base itself.
function _agent_claude_review() {
  local name=$1 branch=$2
  shift 3
  reply=(claude "/code-review $branch" -n "review $name" "$@" --disallowedTools Edit Write NotebookEdit)
}

# _agent_claude_ask read|edit [model]: Claude Code for agent_ask (zsh/bin/agent_ask), with the word {prompt}
# where the prompt goes. read: the wrapper's --read-only. Not plan mode: on a task-like prompt it stops at a
# question or ExitPlanMode and never ends its turn. edit: as set up, in the worktree agent_ask made. The prompt
# goes after --, so no option takes it for a value.
function _agent_claude_ask() {
  reply=(claude)
  [[ $1 == read ]] && reply+=(--read-only)
  [[ -n $2 ]] && reply+=(--model $2)
  reply+=(-- '{prompt}')
}

# _agent_claude_sessions <main>: the Claude Code conversations of the agents of the repo at <main>, newest
# first, one per line: transcript<tab>name<tab>last active<tab>title. Claude Code keeps a transcript per
# directory under ~/.claude/projects: a new agent's stays in its worktree's folder; it moves to the main
# checkout's only for agents started with `claude -w`, which removes the worktree itself on exit. Both are
# searched for conversations that ran in $_agent_worktrees/.
# A reviewer's conversation (agent_review, its first prompt is /code-review) is left out: it isn't the agent's.
function _agent_claude_sessions() {
  setopt local_options bare_glob_qual
  local root=$1/$_agent_worktrees f name title
  local -a dirs=(~/.claude/projects/${1//[^A-Za-z0-9]/-}*(N/))
  (( $#dirs )) || return 0  # rg without a path would wait for stdin
  local -a files=(${(f)"$(rg -l --sortr modified -F "\"cwd\":\"$root/" -- $dirs 2> /dev/null)"})
  for f in $files; do
    # the agent's name from the first worktree path it ran in (none for a reviewer); the title Claude gave it,
    # else the last prompt
    IFS=$'\t' read -r name title < <(jq -rn --arg root $root/ '[inputs] as $e | [
      if $e | map(select(.type == "user" and (.isMeta | not)) | .message.content | strings) | first // ""
        | test("^(<command-name>)?/code-review") then "" else
      ($e | map(.cwd? // "" | select(startswith($root))) | first | ltrimstr($root) | split("/")[0]) end,
      (($e | map(select(.type == "ai-title")) | last.aiTitle)
        // ($e | map(select(.type == "last-prompt")) | last.lastPrompt) // "" | gsub("\\s+"; " ") | .[0:70])
    ] | join("\t")' $f)
    [[ -n $name ]] && print -r -- "$f"$'\t'"$name"$'\t'"$(date -r $f '+%Y-%m-%d %H:%M')"$'\t'"$title"
  done
}


# _agent_claude_search <text>: the conversations in ~/.claude/projects, of any project, where the user or Claude
# said <text> (agent.zsh has the row format). rg picks the lines that contain it, skipping the subagents'
# transcripts and any line over 200 KB (tool results are most of those); jq then looks only at the text of
# user and assistant messages, not at tool results or the context Claude Code injects (text starting with <).
function _agent_claude_search() {
  [[ -d ~/.claude/projects ]] || return 0
  local -a reply
  _agent_search_terms $1
  rg -iF -H -N --max-columns 200000 --field-match-separator $'\t' --glob '*.jsonl' --glob '!**/subagents/**' \
    -- $reply[1] ~/.claude/projects 2> /dev/null |
    jq -rR --arg re $reply[2] "$_agent_search_defs"'
      index("\t") as $i | .[:$i] as $f | (.[$i + 1:] | fromjson? // empty) as $e
      | select($e.type == "user" or $e.type == "assistant") | select($e.isMeta | not)
      | first($e.message.content | if type == "string" then [.] else map(select(.type == "text") | .text) end
          | .[] | select(startswith("<") | not) | select(test($re; "i")) | snip($re)) as $s
      | [$f, $e.cwd, ($e.timestamp | when), $s] | join("\t")' |
    awk -F '\t' '!seen[$1]++'
}

# _agent_claude_preview: the glob of Claude Code's transcripts and the jq filter that prints a conversation's
# prompts (bold) and Claude's replies, without tool calls, for agent_resume's preview
function _agent_claude_preview() {
  reply=('*/.claude/projects/*' 'select(.type == "user" or .type == "assistant") | select(.isMeta | not) | .type as $t
      | .message.content | if type == "string" then [.] else map(select(.type == "text") | .text) end
      | map(select(startswith("<") | not)) | .[]
      | if $t == "user" then "\u001b[1m❯ " + . + "\u001b[0m" else "⏺ " + . end, ""')
}

# _agent_claude_hooks: the file that wires Claude Code's hooks, for the checks
function _agent_claude_hooks() { print config/claude/settings.json }

# setup_claude: merges config/claude/settings.json into ~/.claude/settings.json (claude_settings_merge) and
# links config/claude's CLAUDE.md and status line, and the shared config/agent's hooks, AGENTS.md and skills,
# into ~/.claude; a real file Claude Code made in a link's place goes to the Trash first.
# It refuses to run inside Claude Code (CLAUDECODE is set): a running session removes a ~/.claude/hooks that
# wasn't there when it started, so the hooks would be gone again after the next command.
function setup_claude() {
  if [[ -n $CLAUDECODE ]]; then
    print -u2 "setup_claude: run it in a plain terminal with Claude Code closed; a running session removes ~/.claude/hooks"
    return 1
  fi
  mkdir -p ~/.claude
  local item
  # settings.json is a real file Claude Code may write to, with the repo's settings merged in
  claude_settings_merge || return
  for item in CLAUDE.md statusline.sh; do
    # a copy Claude Code made itself goes to the Trash; the repo's version replaces it
    keep_real ~/.claude/$item && ln -sfn "$real_script_dir/config/claude/$item" ~/.claude/$item || return
  done
  # the hook scripts are shared by every agent tool (docs/agent.md)
  keep_real ~/.claude/hooks && ln -sfn "$real_script_dir/config/agent/hooks" ~/.claude/hooks || return
  # the instructions every tool shares; CLAUDE.md imports them (@~/.claude/AGENTS.md)
  keep_real ~/.claude/AGENTS.md && ln -sfn "$real_script_dir/config/agent/AGENTS.md" ~/.claude/AGENTS.md || return
  link_agent_skills ~/.claude/skills
}
