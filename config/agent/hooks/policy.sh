#!/bin/zsh
# Usage: policy.sh                     the tool's PreToolUse JSON on stdin; prints a deny decision, or nothing
#        policy.sh --test <command>    prints why it refuses the command line, or nothing (to try it on its own)
#
# PreToolUse on Bash, in every agent tool: refuses what the agent policy forbids and tells the agent why, so the
# rules hold the same in Claude Code and Codex. Two kinds:
# - a delete that can't be undone (rm -r, find -delete, git clean -f): the agent is pointed to the Trash, so
#   whatever an agent deletes can be put back;
# - each command under commands.deny in config/agent/policy.json (read-only AWS and Google Cloud, no force
#   push), refused with the "why" written there. A match is the command's words, `*` any text, and also covers
#   the command with more words after it. AGENT_POLICY names another policy file (the checks use it).
# The command line is split into words by zsh's own parser, so a command is found as any command of a list,
# pipeline or later line, after its other options (rm -f -r, git -C dir clean -fd), behind a path (/bin/rm,
# \rm), an assignment (X=1 aws …) or a wrapper (sudo, env, xargs, nice, time, command, find -exec), and inside
# $(…), `…`, sh -c '…' and eval. Text that only mentions it passes: echo "rm -rf", a comment, a here-document,
# git rm -r, git clean -n. The cases it must get right are in the dotfiles' checks/policy-hook.cases.

setopt extended_glob

# the policy's deny rules: each match pattern, and the why of its rule at the same index. A policy file that is
# there but can't be read refuses every command (broken), rather than let the denied ones through unnoticed;
# with no file at all (a tool home without config/agent) only the deletes are refused.
policy=${AGENT_POLICY:-${0:A:h:h}/policy.json}
typeset -a deny_match deny_why
broken=
if [[ -e $policy ]]; then
  if rules=$(jq -er '.commands.deny[] | .why as $why | .match[] | [$why, .] | @tsv' $policy 2> /dev/null); then
    while IFS=$'\t' read -r why match; do
      deny_why+=$why
      deny_match+=$match
    done <<< $rules
  else
    broken="The agent policy $policy can't be read (not valid JSON, or no commands.deny), so every command is \
refused until it's fixed: correct the file with the Edit tool, or ask the user."
  fi
fi

rm_reason="Deletes that cannot be undone (rm -r, find -delete, git clean -f) are blocked. Move it to the trash \
instead: \`trash <path>\` on macOS, \`gio trash <path>\` on Linux; for untracked files in git, \`git stash -u\` \
keeps them."

# wrappers that run the command after them, and their options that take a value
typeset -A wrappers=(
  sudo 'u g h p C D R T U r t' doas 'u C' env 'u S P C' nice 'n' xargs 'I J L P R S E d n s'
  timeout '' caffeinate 't w' nohup '' time '' command '' builtin '' exec 'a' noglob '' nocorrect ''
)

# denied <command words…>: succeeds, with the rule's why in REPLY, when the policy denies the command; the
# words are unquoted, the first one is the command's bare name
denied() {
  local line="$*"
  local -i k
  for (( k = 1; k <= $#deny_match; k++ )); do
    if [[ $line == ${~deny_match[k]} || $line == ${~deny_match[k]}' '* ]]; then
      REPLY="The agent policy (config/agent/policy.json) refuses this: ${deny_why[k]}. It matched \`${deny_match[k]}\`."
      return 0
    fi
  done
  return 1
}

# refused <command line>: succeeds, with the reason in REPLY, when the command line runs rm with -r, -R or
# --recursive, find with -delete, git clean with -f and without -n, or a command the policy denies
refused() {
  local line delim word name inner
  local -a lines words cmd
  local -i j
  [[ -n $broken ]] && { REPLY=$broken; return 0 }
  # a here-document's lines are data, not commands
  for line in "${(@f)1}"; do
    if [[ -n $delim ]]; then
      [[ ${line##$'\t'#} == $delim ]] && delim=
      continue
    fi
    lines+=$line
    [[ $line == (#b)*'<<'(-|)[[:space:]]#[\'\"]#([A-Za-z0-9_]##)* && $line != *'<<<'* ]] && delim=$match[2]
  done
  words=(${(Z+C+)${(F)lines}})

  local -i i=1 start=1
  while (( i <= $#words )); do
    word=$words[i]
    # what $(…), `…` and <(…) run
    if [[ $word == *(\$\(|\<\(|\>\()* ]]; then
      inner=${word#*(\$|\<|\>)\(}
      refused "${inner%\)*}" && return 0
    fi
    if [[ $word == *\`*\`* ]]; then
      inner=${word#*\`}
      refused "${inner%\`*}" && return 0
    fi
    if [[ $word == (\;|\;\;|\&|\&\&|\||\|\||\|\&|\(|\)|\{|\}|\!|if|then|else|elif|while|until|do) ]]; then
      start=1
    elif (( start )); then
      name=${${(Q)word}#\\}
      name=${name:t}
      if [[ $name == [A-Za-z_][A-Za-z0-9_]#=* ]]; then
        # an assignment before the command
      elif (( $+wrappers[$name] )); then
        # the wrapper's options, and the value of those that take one; timeout's duration
        while [[ $words[i+1] == -* ]]; do
          (( i++ ))
          [[ $words[i] == -[a-zA-Z] && " $wrappers[$name] " == *" ${words[i]#-} "* ]] && (( i++ ))
        done
        [[ $name == timeout ]] && (( i++ ))
      else
        start=0
        # the command's words, up to the end of this command
        cmd=($name)
        for (( j = i + 1; j <= $#words; j++ )); do
          [[ $words[j] == (\;|\;\;|\&|\&\&|\||\|\||\|\&|\)|\}) ]] && break
          cmd+=${(Q)words[j]}
        done
        denied $cmd && return 0
        case $name in
          (rm)
            while (( ++i <= $#words )); do
              [[ $words[i] == (\;|\;\;|\&|\&\&|\||\|\||\|\&|\)|--) ]] && break
              [[ ${(Q)words[i]} == (-[a-zA-Z]#[rR][a-zA-Z]#|--recursive) ]] && { REPLY=$rm_reason; return 0 }
            done
            continue
            ;;
          (find)
            # -delete deletes what it finds; -exec runs the words after it, up to \; or +
            while (( ++i <= $#words )); do
              [[ $words[i] == (\;|\&\&|\|\||\||\)) ]] && break
              [[ $words[i] == -delete ]] && { REPLY=$rm_reason; return 0 }
              if [[ $words[i] == -(exec|execdir|ok|okdir) ]]; then
                local -a run=()
                while (( ++i <= $#words )) && [[ $words[i] != (\\\;|\'\;\'|+) ]]; do run+=$words[i]; done
                refused "${(j: :)run}" && return 0
              fi
            done
            continue
            ;;
          (git)
            # git's own options before the subcommand; -C and -c take a value
            while [[ $words[i+1] == -* ]]; do
              (( i++ ))
              [[ $words[i] == -[Cc] ]] && (( i++ ))
            done
            [[ ${(Q)words[i+1]} == clean ]] || continue
            (( i++ ))
            # git clean deletes only with -f (clean.requireForce), and nothing with -n
            local -i force=0 dry=0
            while (( ++i <= $#words )); do
              [[ $words[i] == (\;|\;\;|\&|\&\&|\||\|\||\|\&|\)|--) ]] && break
              case ${(Q)words[i]} in
                (--force) force=1 ;;
                (--dry-run) dry=1 ;;
                (-[a-zA-Z]##)
                  [[ ${(Q)words[i]} == *f* ]] && force=1
                  [[ ${(Q)words[i]} == *n* ]] && dry=1
                  ;;
              esac
            done
            (( force && !dry )) && { REPLY=$rm_reason; return 0 }
            continue
            ;;
          (sh|bash|zsh|dash|ksh)
            [[ $words[i+1] == -[a-z]#c[a-z]# ]] && refused "${(Q)words[i+2]}" && return 0
            ;;
          (eval)
            refused "${(Q)${(j: :)words[i+1,-1]}}" && return 0
            ;;
        esac
      fi
    fi
    (( i++ ))
  done
  return 1
}

if [[ $1 == --test ]]; then
  refused "$2" && print -r -- $REPLY
  exit 0
fi
command=$(jq -r '.tool_input.command // empty')
if refused "$command"; then
  jq -n --arg reason "$REPLY" '{hookSpecificOutput: {
    hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
fi
exit 0
