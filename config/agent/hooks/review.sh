#!/bin/zsh
# Usage: review.sh                 (SessionEnd, PreCompact; the hook's JSON on stdin) starts a lesson review
#        review.sh notice          (SessionStart) says how many lessons are waiting
#        review.sh list            the waiting lessons, "<key><tab><place><tab><title>", newest first
#        review.sh json            the waiting lessons as one JSON array, newest first, for nvim's lessons reader
#                                  (config/nvim/lua/user/lessons): each lesson with its key, title, place
#                                  (where it goes, in a word or two), meaning (what that place does), file (the
#                                  target, ~ for $HOME) and body (the text without a memory's frontmatter)
#        review.sh take <key> [<text file>]
#                                  adds the lesson's text (or the file's, reworded) to its target file; prints
#                                  "<line> <file>" to open
#        review.sh drop <key>      sets a lesson aside without using it
#        review.sh undo <key>      takes back the last take or drop of that lesson: the lesson waits again, and
#                                  what take wrote comes out of its files, when they haven't changed since (a file
#                                  take made is removed: its text is the lesson's, waiting again)
#        review.sh --dry <transcript> [cwd]   prints what a review of that transcript proposes; saves nothing
#        review.sh backfill [<dir>] [<n>]
#                                  reviews the n (default 10) newest Claude Code sessions of the project at dir
#                                  (default .) and its worktrees that were never reviewed, in the foreground, one
#                                  after another: for sessions from before the hook, or ended without it
# The lesson review (docs/agent.md, "Lessons from a session"). Before a session's context is lost (/clear, exit,
# compaction) a second model, Claude Sonnet without tools or hooks (`claude -p --safe-mode --tools ""`), reads
# the part of the transcript not reviewed yet and proposes what is worth keeping: a check or hook first, then a
# line for AGENTS.md / CLAUDE.md, then a memory. It writes nothing but its proposals; agent_lessons
# (zsh/functions/agent.zsh) shows them, and you take or drop each one. The review runs detached, so the hook
# returns at once. Model: `git config agent.reviewModel` (default claude-sonnet-5-5).
# Does nothing for a session of fewer than 5 prompts or without a tool call, for an agent_ask child
# (AGENT_ASK_DIR), for the reviewer itself (AGENT_REVIEW), with `git config agent.review false`, or without
# `claude` on PATH.
# State: ${XDG_STATE_HOME:-~/.local/state}/agent/lessons/
#   pending/<session>.<n>.jsonl  the lessons of one review, one JSON object per line, waiting
#   done.jsonl                   each decision, the lesson with "key" and "outcome" (taken, dropped, undone);
#                                a take also records the sizes of the files it wrote, before and after, for
#                                undo. Nothing is deleted: an undo is a line of its own
#   reviewed/<session>           how many lines of the session's transcript have been reviewed
#   log                          what the reviews printed, for when one proposes nothing

setopt local_options bare_glob_qual extended_glob
mode=${1:-start}
state=${XDG_STATE_HOME:-$HOME/.local/state}/agent/lessons
here=${0:A:h}
umask 077

# lesson_file <key>: the pending file a key ("<file name>#<id>") is in, when the key is well formed
lesson_file() {
  local name=${1%%\#*}
  [[ $name == [A-Za-z0-9_-]##.[0-9]##.jsonl && -f $state/pending/$name ]] || return 1
  print -r -- $state/pending/$name
}

# lesson <key>: the lesson's JSON
lesson() {
  local f
  f=$(lesson_file $1) || return 1
  jq -c --arg id ${1#*\#} 'select(.id == $id)' $f | grep .
}

# set_aside <key> <outcome> [<json>]: moves the lesson from pending to done.jsonl with its key, its outcome and
# the fields of json; an empty pending file is removed (its lessons are all in done.jsonl)
set_aside() {
  local f l
  f=$(lesson_file $1) && l=$(lesson $1) || return 1
  print -r -- $l | jq -c --arg k $1 --arg o $2 --arg d "$(date '+%Y-%m-%d %H:%M')" --argjson x ${3:-'{}'} \
    '. + {key: $k, outcome: $o, decided: $d} + $x' >> $state/done.jsonl
  jq -c --arg id ${1#*\#} 'select(.id != $id)' $f > $f.tmp && mv $f.tmp $f
  [[ -s $f ]] || rm -f $f
}

# size <file>: its size in bytes, -1 when there is none
size() { [[ -f $1 ]] && print ${"$(wc -c < $1)"// } || print -- -1 }

# cut_back <file> <size before>: undoes an append: the file back to its old size, or removed when the append
# made it (-1: it holds only the lesson's text, which goes back to pending, so nothing is lost)
cut_back() {
  if (( $2 < 0 )); then
    rm -f $1
  elif (( $2 == 0 )); then
    : > $1
  else
    local tmp=$1.undo.$$
    head -c $2 $1 > $tmp && cat $tmp > $1; rm -f $tmp
  fi
}

# unchanged <file> <size>: true when the file is still the size take left it; says so when it isn't
unchanged() {
  [[ $(size $1) == $2 ]] || { print -u2 "review.sh: $1 changed since; take the lesson out by hand"; return 1 }
}

# jq definitions for list and json: a lesson's title (the reviewer's, or else a memory's description or the
# text's first line), where it goes in a word or two, what that place does, and the text without frontmatter
describe='def title: .title // (if (.text | startswith("---")) then (.text | capture("description: *\"?(?<d>[^\"\n]*)").d)
    else (.text | split("\n") | map(select(test("\\S"))) | .[0]) end) // "";
  def file: .target | sub("^" + env.HOME; "~");
  def place: {memory: (if .action == "add" then "new memory" else "memory" end), agents: "AGENTS.md",
    "claude-md": (.target | split("/") | last), check: "check", hook: "hook", skill: "skill"}[.kind] // .kind;
  def meaning: {memory: "a memory: Claude Code recalls it in later sessions of this repository",
    agents: "a rule every agent reads, in every project", "claude-md": "a rule for this project",
    check: "a check that enforces it", hook: "a hook that stops or fixes it while an agent works",
    skill: "a skill: a procedure an agent can follow"}[.kind] // .kind;
  def body: .text | sub("^---\n[\\s\\S]*?\n---\n+"; "") | sub("\n+$"; "");
  def described($f): . + {key: ($f + "#" + .id), title: title, place: place, meaning: meaning, file: file,
    body: body};'

# all: every waiting lesson, described, as one JSON array, newest first
all() {
  local f
  for f in $state/pending/*.jsonl(N); do jq -c --arg f ${f:t} "$describe"'described($f)' $f; done |
    jq -s 'sort_by(.date, .key) | reverse'
}

case $mode in
  notice)
    typeset -i n=0
    for f in $state/pending/*.jsonl(N); do n+=$(grep -c . $f); done
    (( n )) && jq -n --arg m "$n lesson(s) from earlier sessions are waiting: run agent_lessons" '{systemMessage: $m}'
    exit 0 ;;
  list)
    all | jq -r '.[] | [.key, .place, .title] | join("\t")'
    exit 0 ;;
  json)
    all
    exit 0 ;;
  drop)
    set_aside $2 dropped
    exit ;;
  take)
    # the target must be absolute and in a directory that exists: the reviewer named it, not you
    l=$(lesson $2) || { print -u2 "review.sh: no lesson $2"; exit 1 }
    if [[ -n $3 ]]; then
      [[ -r $3 ]] || { print -u2 "review.sh: can't read $3"; exit 1 }
      l=$(print -r -- $l | jq -c --rawfile t $3 '.text = ($t | sub("\n+$"; ""))')
    fi
    target=$(print -r -- $l | jq -r .target)
    [[ $target == /* && $target != *..* && -d ${target:h} ]] ||
      { print -u2 "review.sh: the target $target isn't in a directory that exists"; exit 1 }
    before=$(size $target) memory=${target:h}/MEMORY.md
    typeset -i line=1
    [[ -s $target ]] && line=$(( $(wc -l < $target) + 2 ))
    { [[ -s $target ]] && print; print -r -- $l | jq -r .text } >> $target
    # a new memory gets its line in that directory's MEMORY.md too
    index=$(print -r -- $l | jq -r '.index // empty') index_before=-1
    if [[ -n $index && -f $memory ]]; then
      index_before=$(size $memory)
      print -r -- $index >> $memory
    fi
    # the lesson as taken (its text reworded, if it was), with what undo needs
    f=$(lesson_file $2) && jq -c --arg id ${2#*\#} --argjson l $l 'if .id == $id then $l else . end' $f > $f.tmp &&
      mv $f.tmp $f
    set_aside $2 taken "$(jq -nc --argjson b $before --argjson a $(size $target) --argjson ib $index_before \
      --argjson ia $(( index_before < 0 ? -1 : $(size $memory) )) \
      '{size_before: $b, size_after: $a, index_before: $ib, index_after: $ia}')"
    print -r -- "$line $target"
    exit 0 ;;
  undo)
    d=$(jq -c --arg k "$2" 'select(.key == $k)' $state/done.jsonl 2> /dev/null | tail -1)
    [[ -n $d && $(print -r -- $d | jq -r .outcome) != undone ]] ||
      { print -u2 "review.sh: nothing to undo for $2"; exit 1 }
    name=${2%%\#*}
    [[ $name == [A-Za-z0-9_-]##.[0-9]##.jsonl ]] || exit 1
    if [[ $(print -r -- $d | jq -r .outcome) == taken ]]; then
      # both files checked before either is cut, so an undo happens whole or not at all
      target=$(print -r -- $d | jq -r .target) memory=${target:h}/MEMORY.md
      sizes=($(print -r -- $d | jq -r '.size_before, .size_after, .index_before, .index_after'))
      unchanged $target $sizes[2] && { (( sizes[4] < 0 )) || unchanged $memory $sizes[4] } || exit 1
      cut_back $target $sizes[1]
      (( sizes[4] < 0 )) || cut_back $memory $sizes[3]
    fi
    print -r -- $d | jq -c 'del(.key, .outcome, .decided, .size_before, .size_after, .index_before, .index_after)' \
      >> $state/pending/$name
    jq -nc --arg k $2 --arg d "$(date '+%Y-%m-%d %H:%M')" '{key: $k, outcome: "undone", decided: $d}' \
      >> $state/done.jsonl
    exit 0 ;;
  backfill)
    # Claude Code's sessions of the project, also those in its worktrees (one folder each), newest first; each
    # goes through this hook as its SessionEnd would, in the foreground, until n of them have been reviewed. A
    # session too short to review leaves no reviewed/ file and is looked at again next time, which is cheap
    dir=${2:-$PWD} max=${3:-10}
    [[ -d $dir && $max == [0-9]## ]] || { print -u2 "usage: review.sh backfill [<dir>] [<n>]"; exit 1 }
    (( $+commands[claude] )) || { print -u2 "review.sh: no claude on PATH"; exit 1 }
    root=${"$(git -C $dir rev-parse --path-format=absolute --git-common-dir 2> /dev/null)":h}
    [[ $root == /* ]] || root=${dir:A}
    name=${root//[^A-Za-z0-9]/-}
    mkdir -p $state/reviewed
    typeset -i count=0
    for t in ~/.claude/projects/(${name}|${name}--claude-worktrees-*)/*.jsonl(N.om); do
      (( count < max )) || break
      s=${t:t:r}
      [[ -e $state/reviewed/$s ]] && continue
      logged=$(size $state/log)
      jq -nc --arg s $s --arg t $t --arg c $root '{session_id: $s, transcript_path: $t, cwd: $c}' |
        AGENT_REVIEW_FOREGROUND=1 $0
      [[ -e $state/reviewed/$s ]] && count+=1
      # what the review logged: the session, then its lessons or why there are none
      (( logged < 0 )) && logged=0
      [[ -f $state/log ]] && tail -c +$(( logged + 1 )) $state/log
    done
    print "$count session(s) reviewed; agent_lessons shows what they proposed"
    exit 0 ;;
  start|--dry) ;;
  *) print -u2 "review.sh: unknown mode $mode"; exit 1 ;;
esac

[[ -z ${AGENT_REVIEW:-} && -z ${AGENT_ASK_DIR:-} ]] && (( $+commands[claude] )) || exit 0
if [[ $mode == --dry ]]; then
  transcript=$2 cwd=${3:-$PWD} session=dry
else
  input=$(cat)
  session=$(print -r -- $input | jq -r '.session_id // empty' 2> /dev/null)
  transcript=$(print -r -- $input | jq -r '.transcript_path // empty' 2> /dev/null)
  cwd=$(print -r -- $input | jq -r '.cwd // empty' 2> /dev/null)
fi
[[ -n $session && $session != *[^A-Za-z0-9_-]* && -r $transcript && -d ${cwd:-/nonexistent} ]] || exit 0
top=$(git -C $cwd rev-parse --show-toplevel 2> /dev/null)
[[ -n $top && $(git -C $top config --type=bool agent.review 2> /dev/null) == false ]] && exit 0
model=${"$(git -C $cwd config agent.reviewModel 2> /dev/null)":-claude-sonnet-5-5}

# the transcript, Claude Code's or Codex's, as lines: USER: and AGENT: text, one TOOL: line per call, its
# output cut short, failures (ERROR:) longer, since that is where most lessons are
filter='def clip($n): if length > $n then .[0:$n] + "…" else . end;
  def flat: if type == "string" then . elif type == "array" then map(.text? // "") | join("") else tostring end;
  def one: gsub("\\s+"; " ");
  def human: select(startswith("<") or startswith("# AGENTS") | not);
  if .type == "user" and (.isMeta | not) then
    .message.content | if type == "string" then human | "USER: " + . else .[] |
      if .type == "text" then .text | human | "USER: " + .
      elif .type == "tool_result" then (.content | flat) as $c
        | if .is_error == true then "ERROR: " + ($c | clip(800)) else "  → " + ($c | one | clip(150)) end
      else empty end end
  elif .type == "assistant" then .message.content[]? |
    if .type == "text" then "AGENT: " + .text
    elif .type == "tool_use" then "TOOL " + .name + ": "
      + ((.input.command // .input.file_path // .input.pattern // .input.description // .input) | tostring | one | clip(200))
    else empty end
  elif .type == "response_item" then .payload as $p |
    if $p.type == "message" and ($p.role == "user" or $p.role == "assistant") then
      $p.content | map(select(.type == "input_text" or .type == "output_text") | .text | human) | .[]
        | (if $p.role == "user" then "USER: " else "AGENT: " end) + .
    elif ($p.type | tostring | endswith("_call")) then
      "TOOL " + ($p.name // "") + ": " + (($p.input // $p.arguments // "") | tostring | one | clip(200))
    elif ($p.type | tostring | endswith("_call_output")) then ($p.output | flat) as $c
      | if ($c | test("exit(ed with)? code:? *[1-9]"; "i")) then "ERROR: " + ($c | clip(800))
        else "  → " + ($c | one | clip(150)) end
    else empty end
  else empty end'

# review: reviews the transcript from line from+1, prints the lessons as JSON lines
review() {
  local text
  text=$(tail -n +$(( from + 1 )) $transcript | jq -r $filter 2> /dev/null)
  local -a lines=(${(f)text})
  local -a prompts=(${(M)lines:#USER: *}) calls=(${(M)lines:#TOOL *})
  # too little to review: 2, so these lines stay unreviewed and count towards the next review
  (( $#prompts >= 5 && $#calls >= 1 )) || return 2
  # at most 100k characters: the start, for the task, and the end, for what happened
  (( $#text > 100000 )) && text="${text[1,20000]}
[… the middle of the session is left out …]
${text[-80000,-1]}"

  # what the setup says already, so the reviewer proposes only what is new, and the files it may target
  # Claude Code keeps one memory folder per repository, named for its main checkout, also for a session in a
  # worktree or a subfolder of it; outside a repository, for the folder itself
  local root=${"$(git -C $cwd rev-parse --path-format=absolute --git-common-dir 2> /dev/null)":h}
  [[ -n $top && $root == /* ]] || root=$cwd
  local memory=~/.claude/projects/${root//[^A-Za-z0-9]/-}/memory f
  local -a files=($here/../AGENTS.md(N:A))
  [[ -n $top ]] && files+=($top/{CLAUDE,AGENTS}.md(N))
  [[ -f $memory/MEMORY.md ]] && files+=($memory/MEMORY.md)
  local context=
  for f in $files; do context+="=== $f
$(<$f)

"; done
  local checks=
  [[ -n $top ]] && checks="The project's check command (git config agent.check): $(git -C $top config agent.check 2> /dev/null)
Its check files: $(git -C $top ls-files 'checks/*' 'check/*' 2> /dev/null | head -50 | sed "s|^|$top/|" | tr '\n' ' ')"

  local prompt="You review a finished session of a coding agent (Claude Code or Codex) and propose the lessons worth
keeping for later sessions: things the user corrected, a mistake that cost a detour, a fact about the project or
the tools that was hard to find, a way of working the user asked for or approved. Nothing that the files below
already say, nothing that only mattered to this task, nothing the code or git history already records.

Put each lesson where it does the most:
1. kind \"check\": a rule a check can enforce; target is a check file of the project (or a new file beside them);
   text is the check itself, in that file's language and style.
2. kind \"hook\": something to stop or fix automatically while an agent works; target a file in $here/.
3. kind \"agents\" or \"claude-md\": a line for every agent (target $here:h/AGENTS.md) or for this project
   (target its CLAUDE.md or AGENTS.md below); text is the line(s), in the file's style.
4. kind \"memory\": only what fits nowhere above${memory:+; target an existing file in $memory/ (action
   update, text the lines to add) or a new one there (action add, text the whole file with its frontmatter
   as the others have, and an \"index\" field: its line for MEMORY.md)}.
5. kind \"skill\": a repeatable procedure; target a SKILL.md in $here:h/skills/<name>/.

Most sessions have no lesson worth keeping: then answer []. Never more than 5.
Answer with a JSON array only, no prose around it, each element:
{\"kind\": \"…\", \"title\": \"the lesson in at most 10 plain words\", \"target\": \"<absolute path>\", \"action\": \"add|update\", \"text\": \"…\", \"why\": \"one sentence\",
 \"evidence\": \"a short quote from the session\"}

$checks

The files that hold the current rules and memories:
$context
The session (USER: the user, AGENT: the agent, TOOL: a call, → its output, ERROR: a failure):
$text"

  # no tools, no hooks, no CLAUDE.md, no saved session; out of tmux so nothing marks a pane
  local out
  out=$(print -r -- $prompt | (cd ${TMPDIR:-/tmp} && env -u TMUX -u TMUX_PANE AGENT_REVIEW=1 \
    claude -p --safe-mode --tools '' --no-session-persistence --model $model --output-format json)) ||
    { print -u2 "review.sh: claude failed: $out"; return 1 }
  out=$(print -r -- $out | jq -r '.result // empty')
  [[ $mode == --dry ]] && print -u2 -r -- "the reviewer's answer: $out"
  # the array, also when the model wrapped it in a fence
  out=${out#*\`\`\`json}; out=${out%\`\`\`*}
  local tool=claude
  [[ $transcript == */.codex/* ]] && tool=codex
  print -r -- $out | jq -c --arg s $session --arg c $cwd --arg d "$(date '+%Y-%m-%d %H:%M')" --arg t $tool \
    '.[]? | select(.kind and .target and .text) | . + {session: $s, cwd: $c, date: $d, tool: $t}' ||
    { print -u2 "review.sh: no JSON array in: $out"; return 1 }
}

if [[ $mode == --dry ]]; then
  from=0
  review
  exit
fi

# run: reviews what is new in the session's transcript and saves its lessons. One review per session at a time
# (PreCompact and then SessionEnd can come close together); each starts where the last one stopped.
run() {
  local lock=$state/reviewed/$session.lock rc
  local -i i got=0
  for i in {1..300}; do mkdir $lock 2> /dev/null && { got=1; break }; sleep 2; done
  (( got )) || return
  trap "rmdir $lock" EXIT
  from=$(cat $state/reviewed/$session 2> /dev/null || print 0)
  local to=${"$(wc -l < $transcript)"// } lessons
  (( to > from )) || return
  lessons=$(review)
  rc=$?
  (( rc == 2 )) && return
  print -r -- "$(date '+%Y-%m-%d %H:%M') $session lines $(( from + 1 ))-$to of $transcript"
  (( rc == 0 )) || return
  print -r -- $to > $state/reviewed/$session
  [[ -n $lessons ]] || { print "  nothing to keep"; return }
  typeset -i n=1
  while [[ -e $state/pending/$session.$n.jsonl ]]; do n+=1; done
  i=0
  for l in ${(f)lessons}; do i+=1; print -r -- $l | jq -c --arg id "$n.$i" '. + {id: $id}'; done \
    > $state/pending/$session.$n.jsonl.tmp && mv $state/pending/$session.$n.jsonl.tmp $state/pending/$session.$n.jsonl
  print "  $i lesson(s)"
}

# detached, so the hook returns at once and the review goes on after the session has ended; in the foreground
# with AGENT_REVIEW_FOREGROUND, for the checks
mkdir -p $state/{pending,reviewed} || exit 0
if [[ -n ${AGENT_REVIEW_FOREGROUND:-} ]]; then
  ( run ) < /dev/null >> $state/log 2>&1
else
  ( run ) < /dev/null >> $state/log 2>&1 &!
fi
exit 0
