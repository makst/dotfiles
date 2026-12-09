# Behaviour checks: the scripts that run on their own (zsh's start, Claude Code's hooks and status line) do what
# they should. Claude Code's run with only zsh, jq, git and gh on PATH besides the system's own tools, since
# config/claude must work on any machine with just those. Also the parts that could lose work or break the setup
# if rewritten from their edge, each tried on its own in a throwaway repo, HOME or tmux server: the agent
# functions (agent_done, _agent_worktree, agent_land), git's gland and gpush, the GitHub watcher with its inbox
# list, and the agents' state with the order agents and next-agent show it in. Those take a few hundred
# milliseconds each, so `early` starts them in the background and the checks collect them. Sourced by
# check_dotfiles.

mkdir -p $tmp/bin
for tool in zsh jq git gh; do
  (( $+commands[$tool] )) && ln -s $commands[$tool] $tmp/bin/$tool
done
minimal_path=$tmp/bin:/usr/bin:/bin:/usr/sbin:/sbin

# zsh: the repo's .zshrc starts an interactive zsh without an error. Without a terminal, zle can't start, and
# the widgets that need it say so; that's the only message allowed. On CI none of the Homebrew tools exist,
# which the config has to cope with too. TERM is set as in a terminal: CI may have none or a dumb one, where
# starship refuses to start.
check_zsh_start() {
  TERM=xterm-256color ZDOTDIR=$repo zsh -i -c exit < /dev/null > /dev/null 2> $tmp/zsh.err
  grep -v "can't change option: zle" $tmp/zsh.err
  return 0
}

# zsh's functions find the repo in a shell that has them without having read .zshrc: Claude Code's shell, a
# snapshot of the interactive one, keeps only exported variables. The child zsh stands in for it.
check_zsh_exports() {
  # without the variable it may already have (Claude Code's shell exports it), which would keep it exported
  # even if .zshrc stopped exporting it
  local got=$(env -u real_script_dir TERM=xterm-256color ZDOTDIR=$repo zsh -i -c \
    'zsh -fc "print -r -- \$real_script_dir"' < /dev/null 2> /dev/null)
  [[ $got == $repo ]] || print -r -- "a child shell doesn't get real_script_dir (got '$got'): export it in .zshrc"
  return 0
}

# policy.sh: every case in checks/policy-hook.cases, run in parallel through the hook as Claude Code calls it,
# with the real config/agent/policy.json
check_policy_hook() {
  local line i
  local -a want commands
  while IFS= read -r line; do
    [[ $line == (\#*|) ]] && continue
    want+=${line%% *}
    commands+=${${line#* }//\\n/$'\n'}
  done < checks/policy-hook.cases
  # each case's input as Claude Code sends it, all made by one jq
  i=0
  jq -nc '$ARGS.positional[] | {tool_input: {command: .}}' --args -- $commands | while IFS= read -r line; do
    print -r -- $line > $tmp/rm.in.$(( ++i ))
  done
  for i in {1..$#commands}; do
    PATH=$minimal_path config/agent/hooks/policy.sh < $tmp/rm.in.$i > $tmp/rm.$i 2>&1 &
  done
  wait
  local got out decision=
  local -i blocked=0
  for i in {1..$#commands}; do
    out=$(<$tmp/rm.$i)
    if [[ -z $out ]]; then
      got=allow
    elif [[ $out == *'"permissionDecision": "deny"'* ]]; then
      got=block
      blocked+=1
      [[ -n $decision ]] || decision=$out
    else
      print -r -- "${commands[i]//$'\n'/\\n}: the hook printed something other than its decision: $out"
      continue
    fi
    [[ $got == $want[i] ]] || print -r -- "should $want[i]: ${commands[i]//$'\n'/\\n}"
  done
  # the decision itself, in the shape Claude Code reads
  [[ -z $decision ]] ||
    jq -e '.hookSpecificOutput | .hookEventName == "PreToolUse" and .permissionDecision == "deny" and
      (.permissionDecisionReason | length > 0)' <<< $decision > /dev/null ||
    print -r -- "the hook's decision isn't what Claude Code expects: $decision"
  # a broken policy refuses everything; with no policy file only the deletes are refused
  local recursive=-r
  print -r -- '{"commands": {' > $tmp/policy.broken.json
  [[ -n $(AGENT_POLICY=$tmp/policy.broken.json PATH=$minimal_path config/agent/hooks/policy.sh --test ls) ]] ||
    print -r -- "a broken policy file lets commands through"
  [[ -z $(AGENT_POLICY=$tmp/no-such-policy.json PATH=$minimal_path config/agent/hooks/policy.sh --test 'git push -f') ]] ||
    print -r -- "with no policy file the hook still refuses a policy command"
  [[ -n $(AGENT_POLICY=$tmp/no-such-policy.json PATH=$minimal_path config/agent/hooks/policy.sh --test "rm $recursive x") ]] ||
    print -r -- "with no policy file the hook lets a recursive rm through"
  note="blocks $blocked, allows $(( $#commands - blocked ))"
}

# format: without a formatter on PATH, or in a project that doesn't configure one, the file stays as it is and
# the hook says nothing; with shfmt, a project's .editorconfig gets its shell scripts formatted, and only then
check_format_hook() {
  local project=$tmp/project file out
  local messy=$'if true; then\necho hi\nfi' json='{"a":1}'
  mkdir -p $project
  print -r -- $'[*]\nindent_style = space\nindent_size = 2' > $project/.editorconfig
  print -r -- $messy > $project/x.sh
  print -r -- $json > $project/x.json
  for file in x.sh x.json missing.txt; do
    out=$(jq -n --arg f $project/$file '{tool_input: {file_path: $f}}' |
      PATH=$minimal_path config/agent/hooks/format.sh 2>&1) || print -r -- "$file: the hook failed"
    [[ -n $out ]] && print -r -- "$file: $out"
  done
  [[ $(<$project/x.sh) == $messy ]] || print "x.sh changed with no formatter on PATH"
  out=$(jq -n --arg f $project/x.json '{tool_input: {file_path: $f}}' | config/agent/hooks/format.sh 2>&1)
  [[ -z $out && $(<$project/x.json) == $json ]] || print "x.json changed in a project without a prettier config"
  note="without formatters"
  (( $+commands[shfmt] )) || return 0
  mkdir -p $tmp/bare
  print -r -- $messy > $tmp/bare/x.sh
  jq -n --arg f $tmp/bare/x.sh '{tool_response: {filePath: $f}}' | config/agent/hooks/format.sh
  [[ $(<$tmp/bare/x.sh) == $messy ]] || print "shfmt formatted x.sh in a project without an .editorconfig"
  jq -n --arg f $project/x.sh '{tool_response: {filePath: $f}}' | config/agent/hooks/format.sh
  [[ $(<$project/x.sh) == $'if true; then\n  echo hi\nfi' ]] ||
    print "shfmt didn't format x.sh in a project with an .editorconfig"
  note+=" and with shfmt"
}

# bell: outside tmux, or for a pane tmux doesn't know, it does nothing and says nothing
check_bell_hook() {
  local out
  out=$(env -u TMUX_PANE PATH=$minimal_path config/agent/hooks/bell.sh < /dev/null 2>&1) ||
    print "outside tmux: the hook failed"
  [[ -n $out ]] && print -r -- "outside tmux: $out"
  out=$(TMUX_PANE=%999 PATH=$minimal_path config/agent/hooks/bell.sh < /dev/null 2>&1) ||
    print "in an unknown pane: the hook failed"
  [[ -n $out ]] && print -r -- "in an unknown pane: $out"
  note="outside tmux, unknown pane"
}

# notify: which events send a notification and what it says, with stand-ins for tmux, lsappinfo and
# terminal-notifier that write down what they're asked, so nothing is sent; the window is never on screen
check_notify_hook() {
  [[ $OSTYPE == darwin* ]] || { note="off macOS it does nothing"; return 0 }
  local bin=$tmp/notify-bin log=$tmp/notify.log input want got i
  mkdir -p $bin
  print -r -- $'#!/bin/zsh\ncase $1 in display) print -r -- "0\tsess:win\ttitle" ;; esac' > $bin/tmux
  print -r -- $'#!/bin/zsh\n[[ $1 == front ]] && print ASN:0x0 || print pid=1' > $bin/lsappinfo
  print -r -- $'#!/bin/zsh\nprint -r -- "${argv[argv[(i)-message]+1]}" >> '$log > $bin/terminal-notifier
  chmod +x $bin/*
  local -A cases=(
    '{hook_event_name: "Stop"}' ''
    '{hook_event_name: "SessionStart"}' ''
    '{hook_event_name: "Notification"}' 'has a question for you'
    '{hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: {command: "ls\n  -la"}}'
      'wants to use Bash: ls -la'
    '{hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: "oops"}' 'wants to use Bash'
    '{hook_event_name: "PermissionRequest", tool_name: "Edit", tool_input: {description: 7}}'
      'wants to use Edit: 7'
  )
  for input want in "${(@kv)cases}"; do
    : > $log
    jq -n $input | TMUX_PANE=%1 PATH=$bin:$minimal_path config/agent/hooks/notify.sh
    # it sends in the background: wait up to a second for it
    for i in {1..20}; do [[ -s $log || -z $want ]] && break; sleep 0.05; done
    got=$(<$log)
    [[ $got == $want ]] || print -r -- "$input: sent '${got:-nothing}', expected '${want:-nothing}'"
  done
  note="stand-ins for tmux and terminal-notifier"
}

# the long-command notice (_long_command_done, zsh/functions/zsh.zsh): inside tmux only; past the threshold
# the bell and notify.sh --say (a stand-in here) with the command's first words that aren't punctuation and
# "failed (exit 2) after 3m 12s"; below it, nothing
check_long_command() {
  local fake=$tmp/long/config/agent/hooks got i
  mkdir -p $fake
  print -r -- $'#!/bin/zsh\nprint -r -- "$*" >> ${0:h}/said' > $fake/notify.sh
  chmod +x $fake/notify.sh
  got=$(TMUX=/tmp/check,1,0 TERM=xterm-256color ZDOTDIR=$repo zsh -i -c "
    print -r -- \${precmd_functions[(I)_long_command_done]}
    real_script_dir=$tmp/long
    _long_command_start '(cd x && make test)'; _long_command_at=\$(( EPOCHSECONDS - 192 )); (exit 2)
    _long_command_done
    _long_command_start ls; (exit 0); _long_command_done" < /dev/null 2> /dev/null)
  [[ ${got%%$'\n'*} == <1-> ]] || print "inside tmux the hook isn't a precmd hook"
  [[ $got == *$'\a'* ]] || print "a long command doesn't ring the bell"
  for i in {1..20}; do [[ -s $fake/said ]] && break; sleep 0.05; done
  got=$(<$fake/said 2> /dev/null)
  [[ $got == '--say cd x make failed (exit 2) after 3m 12s' ]] ||
    print -r -- "notify.sh got '${got:-nothing}', expected '--say cd x make failed (exit 2) after 3m 12s'"
  got=$(env -u TMUX TERM=xterm-256color ZDOTDIR=$repo zsh -i -c \
    'print -r -- ${precmd_functions[(I)_long_command_done]}' < /dev/null 2> /dev/null)
  [[ $got == 0 ]] || print "outside tmux the long-command hook is on too"
  note="inside and outside tmux, long and short"
}

# notify --say (the shell's long-command notice, zsh/functions/zsh.zsh): its own title and message, sent
# unless you look at the pane: its window active and the terminal app of its client frontmost. A pane that is
# on screen in a terminal that isn't in front notifies. Stand-ins for tmux, ps (the client 4242 runs in
# Ghostty), lsappinfo (FRONT is the frontmost app's pid) and terminal-notifier.
check_notify_say() {
  [[ $OSTYPE == darwin* ]] || { note="off macOS it does nothing"; return 0 }
  local bin=$tmp/say-bin log=$tmp/say.log active front want got i
  mkdir -p $bin
  print -r -- $'#!/bin/zsh\ncase $1 in\n  display) print -r -- "$ACTIVE\tsess:win\ttitle" ;;
  list-clients) [[ $* == *client_activity* ]] && print -r -- "1 /dev/ttys1 4242" || print 4242 ;;\nesac' > $bin/tmux
  print -r -- $'#!/bin/zsh\n[[ $2 == ppid= ]] && print 1 || print -r -- /Applications/Ghostty.app/Contents/MacOS/ghostty' > $bin/ps
  print -r -- $'#!/bin/zsh\n[[ $1 == front ]] && print ASN:0x1 || print -r -- "\\"pid\\"=$FRONT"' > $bin/lsappinfo
  print -r -- $'#!/bin/zsh\nprint -r -- "${argv[argv[(i)-title]+1]}|${argv[argv[(i)-message]+1]}" >> '$log > $bin/terminal-notifier
  chmod +x $bin/*
  for active front want in 0 4242 'make test|done in 3m 12s' 1 4242 '' 1 999 'make test|done in 3m 12s'; do
    : > $log
    ACTIVE=$active FRONT=$front TMUX_PANE=%1 PATH=$bin:$minimal_path \
      config/agent/hooks/notify.sh --say 'make test' 'done in 3m 12s' < /dev/null
    for i in {1..20}; do [[ -s $log || -z $want ]] && break; sleep 0.05; done
    [[ -z $want ]] && sleep 0.2
    got=$(<$log)
    [[ $got == $want ]] ||
      print -r -- "window active $active, front app $front: sent '${got:-nothing}', expected '${want:-nothing}'"
  done
  note="not on screen, looking, on screen behind another app"
}

# status line: what it shows for a full session, a bare one and a heavy one (times relative to now, so the
# resets and the cache's expiry always read the same), and the colours of the warnings
check_statusline() {
  local name out plain
  local -A input expect
  input[full]='{workspace: {current_dir: "/tmp"}, model: {display_name: "Opus 5.5"}, effort: {level: "medium"},
    context_window: {used_percentage: 7.4, context_window_size: 1000000,
      current_usage: {input_tokens: 2, cache_creation_input_tokens: 250, cache_read_input_tokens: 69153}},
    rate_limits: {five_hour: {used_percentage: 3, resets_at: (now + 17327)},
      seven_day: {used_percentage: 24.6, resets_at: (now + 343727 | todate)}},
    prompt_cache: {warm: true, expires_at: (now + 3000)}}'
  expect[full]='/tmp  Opus 5.5 medium  ctx 7% 69k  cache 50m  5h 3% 5h  7d 24% 4d'
  input[bare]='{cwd: "/tmp", model: {display_name: "Sonnet 5.5"}}'
  expect[bare]='/tmp  Sonnet 5.5  ctx 0%'
  input[heavy]='{workspace: {current_dir: "/tmp"}, model: {display_name: "Opus 5.5"},
    context_window: {used_percentage: 82, context_window_size: 1500000},
    rate_limits: {five_hour: {used_percentage: 91, resets_at: (now + 1500)},
      seven_day: {used_percentage: 55, resets_at: (now + 7200)}},
    prompt_cache: {warm: false}}'
  expect[heavy]='/tmp  Opus 5.5  ctx 82% 1.2M  cache cold  5h 91% 25m  7d 55% 2h'
  for name in full bare heavy; do
    jq -n $input[$name] | PATH=$minimal_path config/claude/statusline.sh > $tmp/statusline.$name \
      2> $tmp/statusline.$name.err &
  done
  wait
  for name in full bare heavy; do
    out=$(<$tmp/statusline.$name)
    [[ -s $tmp/statusline.$name.err ]] && print -r -- "$name: $(<$tmp/statusline.$name.err)"
    plain=${out//$'\e'\[[0-9;]#m/}
    [[ $plain == $expect[$name] ]] || print -r -- "$name session: shows '$plain', should show '$expect[$name]'"
    [[ $name == heavy ]] || continue
    [[ $out == *$'\e[31m'"ctx 82%"* ]] || print "heavy session: a context over 80% isn't red"
    [[ $out == *$'\e[31m'"cache cold"* ]] || print "heavy session: a cold cache isn't red"
    [[ $out == *$'\e[33m'"7d 55%"* ]] || print "heavy session: a limit over 50% isn't yellow"
  done
  note="3 sessions"
}

# the git hooks and reload_dotfiles, in a throwaway repo with the hooks and zsh/functions, two commits and
# stand-ins for tmux, Ghostty and AeroSpace that log their calls: zsh functions in its HOME's .zshenv, which the
# hook's zsh reads too (macOS takes ~150 ms to first run a new executable). A change to tmux.conf and Ghostty's
# config reloads those two and not AeroSpace or Claude Code, a change to zsh/ marks the open shells to reload
# (reload_zsh, in the throwaway HOME), the Brewfile is listed as left to do, no change does nothing. The hooks
# do nothing while the HOME's .zshrc doesn't link into the repo, and reload after a switch and a merge once it
# does.
check_reload() {
  local t=$tmp/reload out
  mkdir -p $t/repo/{zsh,config/{tmux,ghostty,aerospace}} $t/home
  print -r -- "for c in tmux pgrep pkill aerospace; functions[\$c]='print -r -- \$0 \$* >> $t/calls'
ghostty() { print 'Ghostty 1.4.0' }" > $t/home/.zshenv
  cp -RP .githooks $t/repo/ && cp -R zsh/functions $t/repo/zsh/
  local -a git=(git -C $t/repo -c user.name=t -c user.email=t@t -c commit.gpgsign=false)
  {
    git init -q -b main $t/repo && $git config core.hooksPath .githooks &&
      touch $t/repo/{.zshrc,Brewfile,config/tmux/tmux.conf,config/ghostty/config,config/aerospace/aerospace.toml} &&
      $git add -A && $git commit -qm a &&
      print x | tee $t/repo/{.zshrc,Brewfile,config/tmux/tmux.conf,config/ghostty/config} > /dev/null &&
      print "# not a link: keep_real x && ln -sfn" >> $t/repo/zsh/functions/setup.zsh &&
      $git commit -qam b
  } > /dev/null 2>&1 || { print "couldn't make the test repo"; return }
  # XDG_STATE_HOME too: reload_zsh's mark outside the throwaway HOME would reload every open shell
  reload() { HOME=$t/home XDG_STATE_HOME=$t/home/.local/state zsh -c "real_script_dir=$t/repo; for f in $t/repo/zsh/functions/*.zsh; do source \$f; done; reload_dotfiles $1" }
  calls() { [[ -e $t/calls ]] && <$t/calls; rm -f $t/calls }

  out=$(reload HEAD~1)
  local log=$(calls)
  [[ $log == *'tmux source-file'* ]] || print "tmux.conf changed, but tmux wasn't reloaded"
  [[ $log == *'pkill -USR2 -x ghostty'* ]] || print "Ghostty's config changed, but Ghostty wasn't reloaded"
  [[ $log == *'aerospace reload-config'* ]] && print "AeroSpace was reloaded, but its config didn't change"
  [[ $log == *'list-panes'* ]] && print "Claude Code was restarted, but its config didn't change"
  [[ $(<$t/home/.local/state/dotfiles/zsh-reload) == 1 ]] 2> /dev/null ||
    print "zsh's config changed, but reload_zsh didn't mark it for the open shells"
  [[ $out == *'zsh (each shell'* ]] || print -r -- "it doesn't say the shells reload: $out"
  [[ $out == *setup_brew* ]] || print -r -- "the list of what's left misses the Brewfile: $out"
  [[ $out == *setup_dotfiles* ]] && print -r -- "no setup step links anything new, but it asks for setup_dotfiles: $out"
  out=$(reload HEAD)
  [[ -z $out$(calls) ]] || print -r -- "nothing changed, but it did something: $out"

  # the hooks: a switch back to the first commit, outside the live setup, then a switch and a merge inside it
  HOME=$t/home XDG_STATE_HOME=$t/home/.local/state $git switch -q -c old HEAD~1 > /dev/null 2>&1
  [[ -z $(calls) ]] || print "the hook acted in a checkout the setup doesn't link to"
  ln -s $t/repo/.zshrc $t/home/.zshrc
  HOME=$t/home XDG_STATE_HOME=$t/home/.local/state $git switch -q main > /dev/null 2>&1
  [[ $(calls) == *'tmux source-file'* ]] || print "a branch switch didn't reload tmux"
  HOME=$t/home XDG_STATE_HOME=$t/home/.local/state $git switch -q old > /dev/null 2>&1 && calls > /dev/null
  HOME=$t/home XDG_STATE_HOME=$t/home/.local/state $git merge -q --ff-only main > /dev/null 2>&1
  [[ $(calls) == *'tmux source-file'* ]] || print "a merge didn't reload tmux"
}

# reload_claude's choice, in a subshell with tmux a stand-in that lists six Claude Code panes and shows each
# one's screen, and _claude_restart one that logs: the idle one with an empty prompt and the done one with
# only the dim placeholder in it (started with -r) restart; one working, one with a draft, one with
# background work and a review (started with options a resume would drop) are listed instead.
check_reload_claude() {
  local t=$tmp/reload-claude out
  mkdir -p $t
  out=$(
    source zsh/functions/claude.zsh
    local rule=──────────── nbsp=$' ' e=$'\e'
    local empty="$rule"$'\n'"❯$nbsp"$'\n'"$rule"$'\n'"  status line"
    typeset -A screens=(
      %1 "earlier ❯ prompts"$'\n'$empty
      %2 "$rule"$'\n'"❯$nbsp${e}[2mTry \"how do I log an error?\"${e}[0m"$'\n'"$rule"
      %3 $empty
      %4 "$rule"$'\n'"❯ half a thought"$'\n'"$rule"
      %5 "✻ Cooked for 2s · 1 shell still running"$'\n'$empty
      %6 $empty)
    local panes=$'%1\tidle\ts1\t\ta:1\n%2\tdone\ts2\t-r s2\ta:2\n%3\tworking\ts3\t\ta:3
%4\tidle\ts4\t\ta:4\n%5\tidle\ts5\t\ta:5\n%6\tdone\ts6\t/code-review b --disallowedTools Edit\ta:6'
    tmux() {
      case $1 in
        list-sessions) return 0 ;;
        list-panes) print -r -- $panes ;;
        capture-pane) print -r -- "$screens[${@[-1]}]" ;;
      esac
    }
    _claude_restart() { print -r -- "$1 $2" >> $t/restarts }
    reload_claude
  )
  local i
  for i in {1..50}; do [[ -e $t/restarts && $(wc -l < $t/restarts) -ge 2 ]] && break; sleep 0.02; done
  local restarts=$(sort $t/restarts 2> /dev/null)
  [[ $restarts == $'%1 s1\n%2 s2' ]] ||
    print -r -- "restarted ${(j:, :)${(f)restarts}:-none}; should be the idle %1 and the done %2 with a placeholder"
  local want
  for want in 'a:3: working' 'a:4: has a draft' 'a:5: has background work' 'a:6: started with options'; do
    [[ $out == *"$want"* ]] || print -r -- "it doesn't list '$want': $out"
  done
  note="6 panes"
}

# link_agent_skills, in a throwaway HOME and repo with two skills: a skill gets linked, a real copy in its
# place goes to the Trash, the link of a skill the repo no longer has (or into where skills used to be)
# goes, and a dangling link to elsewhere (a skill of the user's own) stays.
check_skill_links() {
  local t=$tmp/skills s=$tmp/skills/home/.claude/skills
  mkdir -p $t/repo/config/agent/skills/{new,copied}/ $t/home/.Trash $s/copied
  ln -s $t/repo/config/claude/skills/gone $s/gone  # a link made before the skills moved to config/agent
  ln -s $t/home/moved $s/own
  HOME=$t/home zsh -c "real_script_dir=$t/repo; source zsh/functions/setup.zsh
    source zsh/functions/agent.zsh; link_agent_skills $s" > /dev/null ||
    print "link_agent_skills failed"
  [[ -L $s/new && $s/new -ef $t/repo/config/agent/skills/new ]] || print "a new skill wasn't linked"
  [[ -L $s/copied ]] || print "a real copy in a skill's place wasn't replaced by the link"
  [[ -n $(print $t/home/.Trash/copied-*(N)) ]] || print "the real copy didn't go to the Trash"
  [[ -L $s/gone ]] && print "the link of a skill the repo no longer has is still there"
  [[ -L $s/own ]] || print "a link that doesn't point into the repo, dangling, was removed"
  note="4 skills"
}

# claude_settings_merge, on throwaway files: the repo's value wins, a key only the local file has stays, a key
# the repo dropped goes unless it was changed locally, a second merge changes nothing and says nothing, and a
# link (how settings.json used to be set up) becomes a real file.
check_settings_merge() {
  local t=$tmp/settings-merge
  mkdir -p $t
  print '{"model":"opus","a":{"x":1,"y":2},"gone":1,"kept":1}' > $t/last.json
  print '{"model":"opus","a":{"x":1,"y":3},"new":1}' > $t/repo.json
  print '{"model":"haiku","a":{"x":1,"y":2},"gone":1,"kept":2,"mine":1}' > $t/local.json
  ln -s $t/repo.json $t/link.json
  zsh -fc "source zsh/functions/claude.zsh; claude_settings_merge $t/repo.json $t/local.json $t/last.json
    claude_settings_merge $t/repo.json $t/local.json $t/last.json 2> $t/second
    claude_settings_merge $t/repo.json $t/link.json $t/last2.json" 2> /dev/null || print "claude_settings_merge failed"
  [[ $(jq -cS . $t/local.json) == '{"a":{"x":1,"y":3},"kept":2,"mine":1,"model":"opus","new":1}' ]] ||
    print "the merge gave $(jq -cS . $t/local.json)"
  [[ -s $t/second ]] && print "a second merge reported changes: $(<$t/second)"
  [[ $(jq -c .model $t/local.json.prev) == '"haiku"' ]] || print "the file before the merge wasn't kept as .prev"
  [[ -f $t/link.json && ! -L $t/link.json ]] || print "a link wasn't replaced by a real file"
  note="6 cases"
}

# _usage_split (zsh/functions/zsh.zsh), the one reader of usage lines for Tab completion and `;?`: a line of a
# function and the two shapes of a script's are cut into spec, description and tail, and a line of another
# command is refused. What Tab then offers from the spec is looked at by hand (docs/zsh.md, "Completion").
check_usage_split() {
  local -a cases=(
    'gland|gland [--no-check] [branch]: lands your own branch|[--no-check] [branch]|lands your own branch'
    'agent|agent [--tool <t>] <name> [args…]: the tool in a worktree|[--tool <t>] <name> [args…]|the tool in a worktree'
    'review.sh|review.sh  what it does|\0|what it does'
    'timezsh|timezsh: how long start-up takes|\0|how long start-up takes'
    'agent_ask|agent_ask_edit <prompt>: another command|FAIL|'
  )
  local c f got
  for c in $cases; do
    f=("${(@s:|:)c}")
    got=$(zsh -fc 'source zsh/functions/zsh.zsh; _usage_split "$1" "$2" || { print FAIL; exit }
      print -r -- "${reply[1]}|${reply[2]}"' _ $f[1] $f[2])
    [[ $got == "${f[3]//\\0/}|$f[4]" || ( $f[3] == FAIL && $got == FAIL ) ]] ||
      print -r -- "'$f[2]' split into '$got', expected '${f[3]//\\0/}|$f[4]'"
  done
  note="${#cases} lines"
}

# prompt marks (zsh/.zshdefault, "Prompt marks"), which copy mode's [[ / ]] and C-a y rely on: inside tmux the
# prompt sends A after starship's leading newline, a command C before it and D with its exit code after it;
# outside tmux the shell sends none, as Ghostty's own shell integration does there
check_prompt_marks() {
  local code='print -r -- "<$PROMPT>"; print -rP -- "$PROMPT"; _prompt_mark_output; (exit 3); _prompt_mark_done'
  local got
  got=$(TMUX=/tmp/check,1,0 TERM=xterm-256color ZDOTDIR=$repo zsh -i -c $code < /dev/null 2> /dev/null)
  [[ $got == *'$_prompt_mark_a'* ]] || print "inside tmux the prompt has no A mark"
  if (( $+commands[starship] )); then
    [[ $got == *$'\n\e]133;A\e\\'* ]] || print "inside tmux the A mark isn't right after starship's newline"
  fi
  [[ $got == *$'\e]133;C\e\\'* ]] || print "inside tmux a command gets no C mark"
  [[ $got == *$'\e]133;D;3\e\\'* ]] || print "inside tmux a command's end gets no D mark with its exit code"
  got=$(env -u TMUX TERM=xterm-256color ZDOTDIR=$repo zsh -i -c $code < /dev/null 2> /dev/null)
  [[ $got == *(133|_prompt_mark)* ]] && print "outside tmux the shell sends marks too"
  note="inside and outside tmux"
}

# scrollback (config/tmux/scrollback), what C-a y copies: on a capture with tmux's line flags, the last
# command's output, from its O line to the line before the next prompt, a wrapped line joined with its
# spaces, trailing blank lines dropped, a command without output (no O line) skipped; a running command's
# output runs to the end; no O line at all fails
check_scrollback() {
  local nl=$'\n' got
  local done="- ${nl}PX ~/x${nl}X ❯ echo one${nl}O one${nl}- ${nl}PX ~/x${nl}X ❯ long${nl}OW aaaa ${nl}- bbbb  ${nl}- c${nl}- ${nl}- ${nl}PX ~/x${nl}X ❯ (exit 3)${nl}- ${nl}PX ~/x${nl}X ❯ "
  got=$(print -r -- $done | config/tmux/scrollback last; print .)
  [[ $got == "long${nl}aaaa bbbb${nl}c${nl}." ]] || print -r -- "a finished command: got '$got'"
  got=$(print -r -- "${done}run${nl}O r1${nl}- r2${nl}- ${nl}- " | config/tmux/scrollback last; print .)
  [[ $got == "run${nl}r1${nl}r2${nl}." ]] || print -r -- "a running command: got '$got'"
  print -r -- "PX ~/x${nl}X ❯ ls${nl}- a${nl}PX ~/x" | config/tmux/scrollback last > /dev/null &&
    print "no marked output: it didn't fail"
  # C-a v's text: the same lines without flags, blank ones kept but the last ones dropped; its marks are
  # where the last output starts, then each prompt's line
  got=$(print -r -- "$done${nl}- ${nl}- " | config/tmux/scrollback text $tmp/scrollback.txt)
  [[ ${got//$nl/ } == '8 2 6 12 15' ]] || print -r -- "text: marks '${got//$nl/ }', expected '8 2 6 12 15'"
  got=$(<$tmp/scrollback.txt; print .)
  [[ $got == "${nl}~/x${nl}❯ echo one${nl}one${nl}${nl}~/x${nl}❯ long${nl}aaaa bbbb${nl}c${nl}${nl}${nl}~/x${nl}❯ (exit 3)${nl}${nl}~/x${nl}❯${nl}." ]] ||
    print -r -- "text: wrote '$got'"
  note="finished, wrapped, no output, running, unmarked; the text C-a v opens"
}

# onscreen (config/tmux/onscreen), what C-a Y lists: on a screen's text, URLs, existing paths with their
# :line:col, hashes the repo knows; lowest line first, each once, trailing punctuation and quotes left out, a
# ( ) pair in a URL kept, a/ and --file= taken off, a path that doesn't exist and an unknown hash left out.
# Joining a wrapped line is tmux's (capture-pane -J), not the script's, so it isn't tried here.
check_onscreen() {
  local head=$(git rev-parse --short=9 HEAD) got
  local -a screen=(
    'see https://example.com/a?q=1&b=2, and (https://en.wikipedia.org/wiki/Foo_(bar)).'
    'error in config/tmux/popup:12:3, also "docs/tmux.md". missing: nowhere/nope.txt:4'
    "commit $head fixed it, not 0000000 nor 1234567z"
    'a/config/tmux/tree --file=checks/lib.zsh https://example.com/a?q=1&b=2'
  )
  local -a want=(path:config/tmux/tree path:checks/lib.zsh 'url:https://example.com/a?q=1&b=2' hash:$head
    path:config/tmux/popup:12:3 path:docs/tmux.md 'url:https://en.wikipedia.org/wiki/Foo_(bar)')
  got=$(print -rl -- $screen | config/tmux/onscreen --match $repo | cut -f1)
  [[ $got == ${(F)want} ]] || print -r -- "listed: ${(j:, :)${(f)got}}; expected: ${(j:, :)want}"
  note="URLs, paths, hashes, punctuation, order"
}

# early <name> <function>: runs the function in the background from now on, since the agent, GitHub and tmux
# checks below each set up their own repo, state or server and take a few hundred milliseconds. Its output and
# exit status wait in $tmp/early.<name>.* for early_result; disowned, so the `wait` of the checks above doesn't
# block on it.
early() {
  local name=$1 fn=$2
  (
    local started=$EPOCHREALTIME
    $fn > $tmp/early.$name 2>&1
    local rc=$?
    print -r -- "$(printf %.0f $(( (EPOCHREALTIME - started) * 1000 )))" > $tmp/early.$name.ms
    print -r -- $rc > $tmp/early.$name.rc.new && mv $tmp/early.$name.rc.new $tmp/early.$name.rc
  ) &!
}

# early_result <name> <what>: waits for the function early started, prints its problems and returns its status
# (2 skips the check); sets `note` of the check that calls it to <what> and how long the background run took
early_result() {
  local i
  for i in {1..1500}; do
    [[ -e $tmp/early.$1.rc ]] && break
    sleep 0.02
  done
  [[ -e $tmp/early.$1.rc ]] || { print "the background run of $1 never finished"; return 1 }
  cat $tmp/early.$1
  note="$2, $(<$tmp/early.$1.ms) ms in the background"
  return $(<$tmp/early.$1.rc)
}

# agent_helpers: writes $tmp/agent-helpers.zsh, what the agent checks' scripts source: HOME, git identity and the
# Trash in a throwaway $T/home, zsh/functions/agent.zsh, claude.zsh and codex.zsh, a repo $r (branch main,
# origin a bare repo with origin/HEAD set) and the way `agent` makes a worktree, so each case needs only its own
# few lines. A case's repo is its own, so the cases of a script run at the same time.
agent_helpers() {
  cat > $tmp/agent-helpers.zsh <<'EOF'
unsetopt bg_nice  # a sandbox (Claude Code's) can't lower the priority of background jobs
export HOME=$T/home XDG_STATE_HOME=$T/state
unset TMUX
mkdir -p $HOME/.Trash
print -r -- $'[user]\n\tname = t\n\temail = t@t\n[commit]\n\tgpgsign = false' > $HOME/.gitconfig
source $real_script_dir/zsh/functions/agent.zsh
source $real_script_dir/zsh/functions/claude.zsh
source $real_script_dir/zsh/functions/codex.zsh
source $real_script_dir/zsh/functions/git.zsh

# bad <problem>: one problem line, named for the case
bad() { print -r -- "$name: $*" }
# mkrepo: $r with one commit on main, pushed to $t/origin.git
mkrepo() {
  git init -q --bare -b main $t/origin.git && git init -q -b main $r || return
  print .env > $r/.gitignore
  git -C $r add .gitignore && git -C $r commit -qm first &&
    git -C $r remote add origin $t/origin.git && git -C $r push -q origin main &&
    git -C $r remote set-head origin main > /dev/null
}
# mkagent <name>: a worktree the way `agent` makes it (_agent_worktree --new): worktree-<name> from main
mkagent() { git -C $r worktree add -q -b worktree-$1 $r/.claude/worktrees/$1 main }
wt() { print -r -- $r/.claude/worktrees/$1 }
tip_of() { git -C $1 rev-parse HEAD }
# save <dir> <file> [text]: commits <file> in <dir> ("work on <file>")
save() { print -r -- ${3:-$2} > $1/$2; git -C $1 add $2 && git -C $1 commit -qm "work on $2" }
has_branch() { git -C $r rev-parse -q --verify refs/heads/worktree-$1 > /dev/null }
saved_ref() { git -C $r rev-parse -q --verify refs/agents/$1 }
# gone <agent>: problems if the agent's worktree, checkout or branch is still there
gone() {
  [[ -d $(wt $1) ]] && bad "the worktree's folder is still there"
  git -C $r worktree list --porcelain | grep -q "$(wt $1)\$" && bad "git still lists the worktree"
  has_branch $1 && bad "the branch is still there"
  return 0
}
# runcases <case…>: each case_<name> in a repo of its own, all at once; their problems in order
runcases() {
  local c
  for c in "$@"; do
    ( name=$c t=$T/$c r=$T/$c/repo; mkdir -p $t; mkrepo && cd $r && case_$c || bad "couldn't make the test repo" ) \
      > $T/out.$c 2>&1 &
  done
  wait
  for c in "$@"; do cat $T/out.$c; done
}
EOF
}

# agent_done (zsh/functions/agent.zsh): removes a worktree only when nothing would be lost
run_agent_done() {
  local t=$tmp/agent-done
  mkdir -p $t
  cat > $t/run.zsh <<'EOF'
source $H
case_dirty() {
  mkagent a; touch $(wt a)/new
  agent_done a > /dev/null 2>&1; rc=$?
  (( rc == 1 )) || bad "uncommitted changes: returns $rc, not 1"
  [[ -d $(wt a) ]] && has_branch a || bad "uncommitted changes: the worktree or its branch is gone"
  [[ -z $(git -C $r for-each-ref refs/agents) ]] || bad "uncommitted changes: refs/agents has an entry"
}
case_unmerged() {
  mkagent a; save $(wt a) a.txt
  err=$(agent_done a 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "an unmerged commit: returns $rc, not 1"
  [[ $err == *'work on a.txt'* ]] || bad "an unmerged commit: stderr doesn't show its subject: $err"
  [[ -d $(wt a) ]] && has_branch a || bad "an unmerged commit: the worktree or its branch is gone"
  [[ -z $(git -C $r for-each-ref refs/agents) ]] || bad "an unmerged commit: refs/agents has an entry"
}
case_forced() {
  mkagent a; save $(wt a) a.txt; tip=$(tip_of $(wt a))
  agent_done --force a > /dev/null 2>&1 || bad "--force on an unmerged commit: returns $?"
  gone a
  [[ $(saved_ref a) == $tip ]] || bad "--force: refs/agents/a isn't the old tip"
}
case_merged() {
  mkagent a; save $(wt a) a.txt; tip=$(tip_of $(wt a))
  git -C $r merge -q --ff-only worktree-a
  agent_done a > /dev/null 2>&1 || bad "a commit merged into main: returns $?"
  gone a
  [[ $(saved_ref a) == $tip ]] || bad "a merged commit: refs/agents/a isn't the tip"
}
case_pushed() {
  mkagent a; save $(wt a) a.txt; tip=$(tip_of $(wt a))
  git -C $(wt a) push -q origin HEAD:main
  git -C $r merge-base --is-ancestor $tip main && bad "setup: local main has the commit"
  agent_done a > /dev/null 2>&1 || bad "a commit only in origin/main: returns $?"
  gone a
  [[ $(saved_ref a) == $tip ]] || bad "a commit only in origin/main: refs/agents/a isn't the tip"
}
case_ignored() {
  mkagent a; print secret > $(wt a)/.env
  agent_done a > /dev/null 2>&1 || bad "a worktree with an ignored file: returns $?"
  gone a
  local -a kept=($HOME/.Trash/agent-a-*/.env(N))
  [[ $#kept == 1 && $(<$kept[1]) == secret ]] || bad "the worktree isn't in the Trash with its .env"
}
case_list() {
  mkagent fresh; mkagent dirty; touch $(wt dirty)/new
  mkagent two; save $(wt two) a.txt; save $(wt two) b.txt
  mkagent part; save $(wt part) c.txt; touch $(wt part)/new
  local -a lines=(${(f)"$(agent_done)"})
  local want
  for want in "fresh  (worktree-fresh: merged)" \
    "dirty  (worktree-dirty: merged, uncommitted changes)" \
    "two  (worktree-two: 2 commits not in main)" \
    "part  (worktree-part: 1 commit not in main, uncommitted changes)"; do
    (( $lines[(Ie)$want] )) || bad "the list lacks '$want'; it has: ${(j:; :)lines}"
  done
}
runcases dirty unmerged forced merged pushed ignored list
EOF
  H=$tmp/agent-helpers.zsh T=$t real_script_dir=$repo zsh -f $t/run.zsh
}

# _agent_worktree: brings back what agent_done left (docs/agent.md, "Going back to an agent")
run_agent_resume() {
  local t=$tmp/agent-resume
  mkdir -p $t
  cat > $t/run.zsh <<'EOF'
source $H
case_dropped() {
  mkagent a; save $(wt a) a.txt; tip=$(tip_of $(wt a))
  agent_done --force a > /dev/null 2>&1
  _agent_worktree $r a > /dev/null 2>&1 || bad "returns $?"
  [[ $(git -C $(wt a) branch --show-current 2> /dev/null) == worktree-a ]] || bad "not on worktree-a"
  [[ $(tip_of $(wt a) 2> /dev/null) == $tip ]] || bad "after --force: not at the saved tip"
}
case_merged() {
  mkagent a; save $(wt a) a.txt
  git -C $r merge -q --ff-only worktree-a
  agent_done a > /dev/null 2>&1
  save $r later.txt
  _agent_worktree $r a > /dev/null 2>&1 || bad "returns $?"
  [[ $(git -C $(wt a) branch --show-current 2> /dev/null) == worktree-a ]] || bad "not on worktree-a"
  [[ $(tip_of $(wt a) 2> /dev/null) == $(tip_of $r) ]] || bad "after a merge: not from main's tip"
}
case_kept() {
  mkagent a; save $(wt a) a.txt; tip=$(tip_of $(wt a))
  git -C $r worktree remove $(wt a)
  _agent_worktree $r a > /dev/null 2>&1 || bad "returns $?"
  [[ $(git -C $(wt a) branch --show-current 2> /dev/null) == worktree-a ]] || bad "not on worktree-a"
  [[ $(tip_of $(wt a) 2> /dev/null) == $tip ]] || bad "with its branch still there: not at the branch's tip"
}
case_new_is_fresh() {
  # a saved, unmerged commit under refs/agents/x, no worktree and no branch: --new starts from main, not from it
  mkagent x; save $(wt x) x.txt; saved=$(tip_of $(wt x))
  agent_done --force x > /dev/null 2>&1
  _agent_worktree --new $r x > /dev/null 2>&1 || bad "--new returns $?"
  [[ $(git -C $(wt x) branch --show-current 2> /dev/null) == worktree-x ]] || bad "--new: not on worktree-x"
  [[ $(tip_of $(wt x) 2> /dev/null) == $(tip_of $r) ]] || bad "--new: not at main's tip"
  [[ $(tip_of $(wt x) 2> /dev/null) != $saved ]] || bad "--new: started from the saved commit"
}
case_new_reuses() {
  _agent_worktree --new $r x > /dev/null 2>&1 || bad "--new returns $?"
  tip=$(tip_of $(wt x)); save $(wt x) x.txt
  _agent_worktree --new $r x > /dev/null 2>&1 || bad "--new on an existing worktree returns $?"
  [[ $(tip_of $(wt x)) != $tip ]] || bad "--new on an existing worktree: it was reset"
  (( $(git -C $r branch --list "worktree-*" | wc -l) == 1 )) || bad "--new on an existing worktree: new branch"
}
runcases dropped merged kept new_is_fresh new_reuses
EOF
  H=$tmp/agent-helpers.zsh T=$t real_script_dir=$repo zsh -f $t/run.zsh
}

# agent --tool: starts the tool it is told to, the one `git config agent.tool` names, and fails for an unknown
# one, in a new worktree. The tool is a stub that prints what it was started with (the interface of
# zsh/functions/agent.zsh); no real agent runs.
run_agent_start() {
  local t=$tmp/agent-start
  mkdir -p $t
  cat > $t/run.zsh <<'EOF'
source $H
_agent_stub_start() { reply=(print -r -- started "$@") }
case_flag() {
  out=$(agent --tool stub x hello 2>&1) || bad "--tool stub returns $?"
  [[ $out == *"started hello"* ]] || bad "--tool stub: the tool wasn't started with the prompt: $out"
  [[ $(git -C $(wt x) branch --show-current 2> /dev/null) == worktree-x ]] || bad "the worktree isn't on worktree-x"
}
case_unknown() {
  err=$(agent --tool nope y 2>&1 > /dev/null); rc=$?
  (( rc )) || bad "--tool nope succeeds"
  [[ $err == *stub* ]] || bad "--tool nope doesn't name the known tools: $err"
  [[ -d $(wt y) ]] && bad "--tool nope made a worktree"
  return 0
}
case_config() {
  git -C $r config agent.tool stub
  out=$(agent z 2>&1) || bad "with agent.tool: returns $?"
  [[ $out == *"started"* ]] || bad "agent.tool stub isn't used: $out"
}
runcases flag unknown config
EOF
  H=$tmp/agent-helpers.zsh T=$t real_script_dir=$repo zsh -f $t/run.zsh
}

# _agent_codex_sessions and _agent_codex_resume (zsh/functions/codex.zsh): from rollouts in a throwaway HOME, in
# the shape of Codex's (made-up content): one that ran in an agent's worktree is listed with its name and its
# first real prompt (not the injected context); one that ran elsewhere, one of a review and one of another
# repo's agent are not; resuming one names the id in its first line
run_agent_codex() {
  local t=$tmp/agent-codex
  mkdir -p $t
  cat > $t/run.zsh <<'EOF'
source $H
# rollout <id> <cwd> <source> <prompt>: a rollout in ~/.codex/sessions
rollout() {
  local d=$HOME/.codex/sessions/2026/11/18 id=$1
  mkdir -p $d
  {
    jq -nc --arg id $id --arg cwd $2 --arg src $3 '{type: "session_meta", payload: {id: $id, cwd: $cwd, source: $src}}'
    jq -nc '{type: "response_item", payload: {type: "message", role: "user", content: [{type: "input_text", text: "# AGENTS.md instructions for /x"}]}}'
    jq -nc '{type: "response_item", payload: {type: "message", role: "user", content: [{type: "input_text", text: "<environment_context>\n  <cwd>/x</cwd>\n</environment_context>"}]}}'
    jq -nc --arg p $4 '{type: "response_item", payload: {type: "message", role: "user", content: [{type: "input_text", text: $p}]}}'
    jq -nc '{type: "response_item", payload: {type: "message", role: "assistant", content: [{type: "output_text", text: "done"}]}}'
  } > $d/rollout-2026-11-18T10-00-00-$id.jsonl
}
case_sessions() {
  rollout 019a0000-0000-7000-8000-000000000001 $r/.claude/worktrees/x/sub cli "fix  the   login
form"
  rollout 019a0000-0000-7000-8000-000000000002 /elsewhere/.claude/worktrees/x cli "other repo"
  rollout 019a0000-0000-7000-8000-000000000004 $r/.claude/worktrees/rev review "review it"
  local -a rows=(${(f)"$(_agent_codex_sessions $r)"})
  (( $#rows == 1 )) || bad "$#rows rows, not 1: $rows"
  local -a cols=("${(@ps:\t:)rows[1]}")
  [[ $cols[2] == x && $cols[4] == "fix the login form" ]] || bad "the row has name '$cols[2]', title '$cols[4]'"
  _agent_codex_resume $cols[1]
  [[ $reply == "codex resume 019a0000-0000-7000-8000-000000000001" ]] || bad "resume: $reply"
  local -a all=(${(f)"$(_agent_sessions $r)"})
  [[ $all[1] == *$'\tcodex' ]] || bad "_agent_sessions doesn't tag the tool: $all[1]"
}
case_none() {
  [[ -z $(_agent_codex_sessions $r) ]] || bad "rows without ~/.codex/sessions"
}
runcases sessions none
EOF
  H=$tmp/agent-helpers.zsh T=$t real_script_dir=$repo zsh -f $t/run.zsh
}

# _agent_search and each tool's _agent_<t>_search (zsh/functions/agent.zsh, claude.zsh, codex.zsh): from
# transcripts in a throwaway HOME, in the shape of Claude Code's and Codex's (made-up content): what the user or
# the tool said is found, in any project, with the right cwd and a line that says tool, project and text; what
# only a tool result holds, a subagent's transcript, Codex's injected context and text that isn't there are not;
# case doesn't matter; a quote in the text is found; the rows of both tools come newest first
run_agent_search() {
  local t=$tmp/agent-search
  mkdir -p $t
  cat > $t/run.zsh <<'EOS'
source $H
# claude <id> <cwd> <timestamp> <user text> <assistant text> <tool result>: a transcript in ~/.claude/projects
claude() {
  local d=$HOME/.claude/projects/-proj-$1
  mkdir -p $d
  {
    jq -nc --arg c $2 --arg ts $3 --arg t $4 '{type: "user", cwd: $c, timestamp: $ts, message: {role: "user", content: $t}}'
    jq -nc --arg c $2 --arg ts $3 --arg t $5 '{type: "assistant", cwd: $c, timestamp: $ts, message: {role: "assistant", content: [{type: "text", text: $t}]}}'
    jq -nc --arg c $2 --arg ts $3 --arg t $6 '{type: "user", cwd: $c, timestamp: $ts, message: {role: "user", content: [{type: "tool_result", content: $t}]}}'
  } > $d/$1.jsonl
}
case_search() {
  claude c1 /work/app 2026-11-10T09:00:00.000Z "why does the Signing step flake" "it waits for the ssh agent" "toolresultonly-xyz in a log"
  claude c2 $r/.claude/worktrees/fix-ci 2026-11-12T09:00:00.000Z 'say "hello world" please' "done" "nothing"
  mkdir -p $HOME/.claude/projects/-proj-c1/c1/subagents
  jq -nc '{type: "user", cwd: "/sub", timestamp: "2026-11-13T09:00:00.000Z", message: {role: "user", content: "subagentonly-xyz"}}' \
    > $HOME/.claude/projects/-proj-c1/c1/subagents/agent-1.jsonl
  local d=$HOME/.codex/sessions/2026/11/14
  mkdir -p $d
  {
    jq -nc '{type: "session_meta", payload: {id: "x", cwd: "/work/other"}}'
    jq -nc '{type: "response_item", timestamp: "2026-11-14T09:00:00.000Z", payload: {type: "message", role: "user", content: [{type: "input_text", text: "<environment_context>signing in context</environment_context>"}]}}'
    jq -nc '{type: "response_item", timestamp: "2026-11-14T09:00:01.000Z", payload: {type: "message", role: "assistant", content: [{type: "output_text", text: "the signing key lives in Secretive"}]}}'
  } > $d/rollout-2026-11-14T09-00-00-x.jsonl

  local -a rows=(${(f)"$(_agent_claude_search 'signing STEP')"})
  (( $#rows == 1 )) || bad "claude: $#rows rows for the phrase, not 1: $rows"
  local -a cols=("${(@ps:\t:)rows[1]}")
  [[ $cols[1] == $HOME/.claude/projects/-proj-c1/c1.jsonl && $cols[2] == /work/app && $cols[4] == *"Signing step flake"* ]] ||
    bad "claude: the row is wrong: $rows[1]"
  [[ $cols[3] == 2026-11-10\ ??:?? ]] || bad "claude: the date is '$cols[3]'"
  [[ -z $(_agent_claude_search toolresultonly-xyz) ]] || bad "claude: found text that only a tool result holds"
  [[ -z $(_agent_claude_search subagentonly-xyz) ]] || bad "claude: found a subagent's transcript"
  [[ -z $(_agent_claude_search 'no such text') ]] || bad "claude: found text that isn't there"
  rows=(${(f)"$(_agent_claude_search 'say "hello')"})
  (( $#rows == 1 )) && [[ $rows[1] == *$'\t'$r/.claude/worktrees/fix-ci$'\t'* ]] || bad "claude: a quote in the text: $rows"

  rows=(${(f)"$(_agent_codex_search 'in secretive')"})
  (( $#rows == 1 )) || bad "codex: $#rows rows, not 1: $rows"
  cols=("${(@ps:\t:)rows[1]}")
  [[ $cols[2] == /work/other && $cols[4] == *"lives in Secretive"* ]] || bad "codex: the row is wrong: $rows[1]"
  [[ -z $(_agent_codex_search 'signing in') ]] || bad "codex: found the injected context"

  rows=(${(f)"$(_agent_search 'sign')"})
  (( $#rows == 2 )) || bad "_agent_search: $#rows rows for 'sign', not 2: $rows"
  [[ $rows[1] == *$'\tcodex' && $rows[2] == *$'\tclaude' ]] || bad "_agent_search: not newest first, or no tool tag: ${(j: | :)rows}"
  cols=("${(@ps:\t:)rows[2]}")
  [[ $cols[2] == "2026-11-10 "*" claude app "*"Signing step flake"* ]] || bad "_agent_search: the shown line is '$cols[2]'"
  [[ -z $(_agent_search s) ]] || bad "_agent_search: one character is searched"
  rows=(${(f)"$(_agent_search 'hello world')"})
  [[ $rows[1] == *" claude "*"repo/fix-ci"* ]] || bad "_agent_search: a worktree isn't shown as repo/agent: $rows[1]"
}
runcases search
EOS
  H=$tmp/agent-helpers.zsh T=$t real_script_dir=$repo zsh -f $t/run.zsh
}

# agent_land (zsh/functions/agent.zsh): lands only a clean, rebased, checked branch, and leaves the agent's
# branch as it was when it can't
run_agent_land() {
  local t=$tmp/agent-land
  mkdir -p $t
  cat > $t/run.zsh <<'EOF'
source $H
case_lands() {
  mkagent a; save $(wt a) f.txt; tip=$(tip_of $(wt a))
  agent_land --no-check a > /dev/null 2>&1 || bad "--no-check on a clean branch: returns $?"
  [[ $(tip_of $r) == $tip ]] || bad "main isn't fast-forwarded to the branch"
  [[ -e $r/f.txt ]] || bad "the main checkout's files didn't move"
  gone a
}
case_no_check_set() {
  mkagent a; save $(wt a) f.txt; main=$(tip_of $r)
  err=$(agent_land a 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "without agent.check: returns $rc, not 1"
  [[ $err == *agent.check* ]] || bad "without agent.check: stderr doesn't say how to set it: $err"
  [[ $(tip_of $r) == $main && -d $(wt a) ]] || bad "without agent.check: main moved or the worktree went"
}
case_check_fails() {
  mkagent a; save $(wt a) f.txt; main=$(tip_of $r); git -C $r config agent.check false
  agent_land a > /dev/null 2>&1; rc=$?
  (( rc == 1 )) || bad "with a failing agent.check: returns $rc, not 1"
  [[ $(tip_of $r) == $main && -d $(wt a) ]] || bad "with a failing agent.check: main moved or the worktree went"
}
case_check_runs_in_worktree() {
  mkagent a; save $(wt a) f.txt; tip=$(tip_of $(wt a)); git -C $r config agent.check 'test -f f.txt'
  agent_land a > /dev/null 2>&1 || bad "agent.check runs outside the agent's worktree: returns $?"
  [[ $(tip_of $r) == $tip ]] || bad "a passing agent.check: main isn't at the branch"
}
case_conflict() {
  mkagent a; save $(wt a) conf.txt theirs; tip=$(tip_of $(wt a)); save $r conf.txt ours
  err=$(agent_land --no-check a 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "a conflict: returns $rc, not 1"
  [[ $err == *conf.txt* ]] || bad "a conflict: stderr doesn't name the file: $err"
  [[ $(tip_of $(wt a)) == $tip ]] || bad "a conflict: the agent's branch moved"
  [[ -z $(git -C $(wt a) status --porcelain) ]] || bad "a conflict: the worktree isn't clean"
  local gd=$(git -C $(wt a) rev-parse --absolute-git-dir)
  [[ -e $gd/rebase-merge || -e $gd/rebase-apply ]] && bad "a conflict: the rebase is still in progress"
  [[ $(git -C $(wt a) branch --show-current) == worktree-a ]] || bad "a conflict: the worktree is off its branch"
}
case_behind() {
  mkagent p; save $(wt p) p.txt; git -C $(wt p) push -q origin HEAD:main
  mkagent a; save $(wt a) f.txt; main=$(tip_of $r)
  err=$(agent_land --no-check a 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "main behind origin/main: returns $rc, not 1"
  [[ $err == *pull* ]] || bad "main behind origin/main: stderr doesn't say to pull: $err"
  [[ $(tip_of $r) == $main && -d $(wt a) ]] || bad "main behind origin/main: main moved or the worktree went"
}
runcases lands no_check_set check_fails check_runs_in_worktree conflict behind
EOF
  H=$tmp/agent-helpers.zsh T=$t real_script_dir=$repo zsh -f $t/run.zsh
}

# gland and gpush (zsh/functions/git.zsh): gland lands only a clean, rebased, checked branch of your own on the
# default branch and deletes it; gpush pushes with -u the first time, plain after, and never a diverged default
# branch. Local bare origin, no network.
run_gland() {
  local t=$tmp/gland
  mkdir -p $t
  cat > $t/run.zsh <<'EOF'
source $H
case_lands() {
  git switch -q -c feat; save $r f.txt; tip=$(tip_of $r)
  out=$(gland --no-check 2>&1) || bad "--no-check on a clean branch: returns $?: $out"
  [[ $(tip_of $r) == $tip && $(git branch --show-current) == main ]] || bad "main isn't fast-forwarded and checked out"
  git rev-parse -q --verify refs/heads/feat > /dev/null && bad "the branch is still there"
  [[ $out == *gpush* ]] || bad "the last line doesn't point to gpush: $out"
  [[ $(git rev-parse origin/main) != $tip ]] || bad "gland pushed"
}
case_rebases() {
  git switch -q -c feat; save $r f.txt; git switch -q main; save $r m.txt; git switch -q feat
  gland --no-check > /dev/null 2>&1 || bad "a branch behind main: returns $?"
  [[ -e f.txt && -e m.txt ]] || bad "main lacks the branch's or its own work"
  [[ -z $(git rev-list --merges main) ]] || bad "a merge commit"
  git rev-parse -q --verify refs/heads/feat > /dev/null && bad "the branch is still there"
  return 0
}
case_named() {
  git switch -q -c feat; save $r f.txt; tip=$(tip_of $r); git switch -q main
  gland --no-check feat > /dev/null 2>&1 || bad "gland <branch> from main: returns $?"
  [[ $(tip_of $r) == $tip ]] || bad "gland <branch>: main isn't at the branch"
}
case_dirty() {
  git switch -q -c feat; save $r f.txt; main=$(git rev-parse main); touch new.txt; git add new.txt
  gland --no-check > /dev/null 2>&1; rc=$?
  (( rc == 1 )) || bad "uncommitted changes: returns $rc, not 1"
  [[ $(git rev-parse main) == $main && $(git branch --show-current) == feat ]] || bad "uncommitted changes: main moved or the branch was left"
}
case_no_check_set() {
  git switch -q -c feat; save $r f.txt; main=$(git rev-parse main)
  err=$(gland 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "without agent.check: returns $rc, not 1"
  [[ $err == *agent.check* ]] || bad "without agent.check: stderr doesn't say how to set it: $err"
  [[ $(git rev-parse main) == $main ]] || bad "without agent.check: main moved"
}
case_check_fails() {
  git switch -q -c feat; save $r f.txt; main=$(git rev-parse main); git config agent.check false
  gland > /dev/null 2>&1; rc=$?
  (( rc == 1 )) || bad "with a failing agent.check: returns $rc, not 1"
  [[ $(git rev-parse main) == $main && $(git branch --show-current) == feat ]] || bad "with a failing agent.check: main moved or the branch was left"
}
case_check_runs() {
  git switch -q -c feat; save $r f.txt; tip=$(tip_of $r); git config agent.check 'test -f f.txt'
  gland > /dev/null 2>&1 || bad "a passing agent.check: returns $?"
  [[ $(git rev-parse main) == $tip ]] || bad "a passing agent.check: main isn't at the branch"
}
case_conflict() {
  git switch -q -c feat; save $r conf.txt theirs; tip=$(tip_of $r); git switch -q main; save $r conf.txt ours
  main=$(git rev-parse main); git switch -q feat
  err=$(gland --no-check 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "a conflict: returns $rc, not 1"
  [[ $err == *conf.txt* ]] || bad "a conflict: stderr doesn't name the file: $err"
  [[ $(git rev-parse feat) == $tip && $(git rev-parse main) == $main ]] || bad "a conflict: a branch moved"
  [[ -z $(git status --porcelain) && $(git branch --show-current) == feat ]] || bad "a conflict: the checkout isn't clean on the branch"
  [[ -e $(git rev-parse --absolute-git-dir)/rebase-merge ]] && bad "a conflict: the rebase is still in progress"
  return 0
}
case_behind() {
  git clone -q $t/origin.git $t/other; save $t/other p.txt; git -C $t/other push -q origin main
  git fetch -q; git switch -q -c feat; save $r f.txt; main=$(git rev-parse main)
  err=$(gland --no-check 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "main behind origin/main: returns $rc, not 1"
  [[ $err == *pull* ]] || bad "main behind origin/main: stderr doesn't say to pull: $err"
  [[ $(git rev-parse main) == $main ]] || bad "main behind origin/main: main moved"
}
case_other_worktree() {
  git switch -q -c feat; save $r f.txt; git switch -q main
  git worktree add -q $t/wt feat; main=$(git rev-parse main)
  err=$(gland --no-check feat 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "a branch out in another worktree: returns $rc, not 1"
  [[ $err == *$t/wt* ]] || bad "a branch out in another worktree: stderr doesn't name it: $err"
  [[ $(git rev-parse main) == $main ]] || bad "a branch out in another worktree: main moved"
}
case_push_first() {
  git switch -q -c feat; save $r f.txt
  gpush > /dev/null 2>&1 || bad "the first gpush: returns $?"
  [[ $(git rev-parse --abbrev-ref feat@{upstream} 2> /dev/null) == origin/feat ]] || bad "the first gpush: no upstream origin/feat"
  [[ $(git rev-parse origin/feat) == $(tip_of $r) ]] || bad "the first gpush: origin lacks the commit"
  save $r g.txt
  gpush > /dev/null 2>&1 || bad "the second gpush: returns $?"
  [[ $(git -C $t/origin.git rev-parse feat) == $(tip_of $r) ]] || bad "the second gpush: origin lacks the commit"
}
case_push_main() {
  save $r m.txt
  gpush > /dev/null 2>&1 || bad "gpush on a main ahead of origin's: returns $?"
  [[ $(git -C $t/origin.git rev-parse main) == $(tip_of $r) ]] || bad "gpush on main: origin lacks the commit"
}
case_push_diverged() {
  git clone -q $t/origin.git $t/other; save $t/other p.txt; git -C $t/other push -q origin main
  git fetch -q; save $r m.txt; theirs=$(git -C $t/origin.git rev-parse main)
  err=$(gpush 2>&1 > /dev/null); rc=$?
  (( rc == 1 )) || bad "a diverged main: returns $rc, not 1"
  [[ $err == *pull* ]] || bad "a diverged main: stderr doesn't say to pull: $err"
  [[ $(git -C $t/origin.git rev-parse main) == $theirs ]] || bad "a diverged main: origin moved"
}
runcases lands rebases named dirty no_check_set check_fails check_runs conflict behind other_worktree push_first push_main push_diverged
EOF
  H=$tmp/agent-helpers.zsh T=$t real_script_dir=$repo zsh -f $t/run.zsh
}

# config/github/watch: notices what changed since its last run and nothing else, and keeps its last good state
# when GitHub can't be asked. gh is a stub that runs the --jq filter the watcher passes over a raw fixture, as
# gh does, so the filters are tested too; terminal-notifier is a stub that logs its arguments; no tmux.
run_github_watch() {
  local t=$tmp/watch out
  local state=$t/state/github/state.json
  mkdir -p $t/stubs $t/home
  cat > $t/stubs/gh <<'EOF'
#!/bin/sh
[ -e "$T/gh.fail" ] && { echo "gh: boom" >&2; exit 1; }
filter= prev=
for a in "$@"; do
  [ "$prev" = --jq ] && filter=$a
  prev=$a
done
case "$*" in
  *issueOrPullRequest*) cat "$T/states.json" 2> /dev/null ;;
  *graphql*) jq -c "$filter" "$T/graphql.json" ;;
  *notifications*) jq -c "$filter" "$T/notifications.json" ;;
  *) exit 1 ;;
esac
EOF
  print -r -- $'#!/bin/sh\necho "$*" >> "$T/notified"' > $t/stubs/terminal-notifier
  chmod +x $t/stubs/*
  # pr <number> <checks state> [review decision] [state]: a pull request as GitHub's GraphQL answers it
  pr() {
    jq -nc --arg n $1 --arg s $2 --arg r "${3:-}" --arg st "${4:-OPEN}" '{number: ($n | tonumber),
      title: "pr \($n)", url: "https://github.com/o/r/pull/\($n)", state: $st, isDraft: false,
      reviewDecision: (if $r == "" then null else $r end), headRefName: "b\($n)",
      repository: {nameWithOwner: "o/r"}, commits: {nodes: [{commit: {statusCheckRollup: {state: $s}}}]}}'
  }
  # note <id> <reason>: an unread notification on issue <id>, as the REST API answers it
  note() {
    jq -nc --arg id $1 --arg r $2 '{id: $id, reason: $r, updated_at: "2026-01-01T00:00:00Z",
      subject: {title: "thread \($id)", url: "https://api.github.com/repos/o/r/issues/\($id)"},
      repository: {full_name: "o/r", url: "https://api.github.com/repos/o/r"}}'
  }
  # fixtures <mine prs> <asked prs> <notes>: each a comma-separated list of the above
  fixtures() {
    jq -nc --argjson m "[$1]" --argjson a "[$2]" \
      '{data: {mine: {nodes: $m}, asked: {nodes: $a}}}' > $t/graphql.json
    print -r -- "[$3]" > $t/notifications.json
  }
  # run_watch: one run, as the LaunchAgent does it; only the stubs and the system's tools on PATH
  run_watch() { T=$t XDG_STATE_HOME=$t/state HOME=$t/home PATH=$t/stubs:$minimal_path config/github/watch }

  fixtures "$(pr 1 SUCCESS)" "$(pr 3 PENDING)" "$(note 7 comment)"
  run_watch || print "the first run exits $?, not 0"
  [[ -e $t/notified ]] && print "the first run only records what's there, but it notified: $(<$t/notified)"
  jq -e 'has("mine") and has("asked") and has("notes") and has("at")' $state > /dev/null 2>&1 ||
    print "the state file lacks mine, asked, notes or at"
  run_watch
  [[ -e $t/notified ]] && print "nothing changed, but it notified: $(<$t/notified)"

  fixtures "$(pr 1 FAILURE)" "$(pr 3 PENDING),$(pr 4 PENDING)" "$(note 7 comment),$(note 8 mention)"
  run_watch
  local -a sent=(${(f)"$(<$t/notified 2> /dev/null)"})
  (( $#sent == 3 )) ||
    print "a failed check, a new review request and a new note: $#sent notifications, not 3: ${(j: | :)sent}"
  (( ${#${(M)sent:#*'-subtitle o/r#1 -message checks failed: '*}} )) || print "no 'checks failed' for o/r#1"
  (( ${#${(M)sent:#*'-subtitle o/r#4 -message review requested: '*}} )) ||
    print "no 'review requested' for o/r#4"
  (( ${#${(M)sent:#*'-subtitle o/r#8 -message mentioned you: '*}} )) ||
    print "no 'mentioned you' for the new note o/r#8"

  cp $state $t/state.before
  touch $t/gh.fail
  run_watch
  (( $? == 1 )) || print "with gh failing, the run doesn't exit 1"
  [[ -s $t/state/github/error ]] || print "with gh failing, no error is left for check_mac"
  cmp -s $state $t/state.before || print "with gh failing, the state file changed"
  (( ${#${(f)"$(<$t/notified)"}} == 3 )) || print "with gh failing, it notified"
  rm $t/gh.fail
  run_watch
  [[ -e $t/state/github/error ]] && print "after a good run, the error is still there"

  # what the inbox lists from that state: failing checks, then asked of you, then notifications
  out=$(T=$t XDG_STATE_HOME=$t/state PATH=$minimal_path config/github/inbox --list 2>&1)
  local -a kinds=(${${(f)out}%%'|'*})
  [[ ${(j: :)kinds} == "mine asked asked note note" ]] ||
    print -r -- "inbox --list: the order isn't failing, asked, asked, notes: ${(j: :)kinds}"

  # closed: a pull request search still finds while its index lags, and a note's issue closed since
  fixtures "$(pr 1 FAILURE),$(pr 2 SUCCESS '' CLOSED)" "$(pr 3 PENDING),$(pr 4 PENDING)" \
    "$(note 7 comment),$(note 8 mention)"
  print -r -- '{"data": {"t7": {"issueOrPullRequest": {"state": "CLOSED"}}, "t8": null}}' > $t/states.json
  run_watch
  jq -e '.mine | map(.key) == ["o/r#1"]' $state > /dev/null || print "a closed pull request of yours is kept"
  jq -e '.notes | map(.closed) == [true, false]' $state > /dev/null ||
    print -r -- "notes 7 (closed) and 8 (unanswered) aren't marked closed, open: $(jq -c '.notes' $state)"
  out=$(T=$t XDG_STATE_HOME=$t/state PATH=$minimal_path config/github/inbox --list 2>&1)
  kinds=(${${(f)out}%%'|'*})
  [[ ${(j: :)kinds} == "mine asked asked note" ]] ||
    print -r -- "inbox --list: the closed note is still listed: ${(j: :)kinds}"
  (( ${#${(f)"$(<$t/notified)"}} == 3 )) || print "closing pull request 2 and issue 7 notified"
}

# the hook's state of a Claude Code pane, and the order the agents list and next-agent put them in, in a
# private tmux server pointed at with $TMUX (the scripts call plain `tmux`). @agent-pane and @listed are the
# lines of config/tmux/tmux.conf, so a change to them is tested too.
run_agent_state() {
  (( $+commands[tmux] )) || { print "tmux isn't installed"; return 2 }
  local t=$tmp/state sock=check-agents-$$ real=$commands[tmux] state pane got hidden
  local -a ids order expected
  mkdir -p $t/stubs
  p() { tmux -L $sock "$@" }
  grep -E '^set -g @(agent-pane|listed) ' config/tmux/tmux.conf > $t/tmux.conf
  [[ -s $t/tmux.conf ]] || { print "config/tmux/tmux.conf no longer sets @agent-pane and @listed"; return 1 }
  {
    p -f /dev/null new-session -d -s main 2> $t/err || {
      [[ -n $SANDBOX_RUNTIME ]] && { print "tmux can't make its socket in Claude Code's sandbox"; return 2 }
      print -r -- "couldn't start a tmux server: $(<$t/err)"
      return 1
    }
    p source-file $t/tmux.conf
    p new-session -d -s _hidden
    p split-window -d -t main: && p split-window -d -t main: && p split-window -d -t main:
    ids=(${(f)"$(p list-panes -t main -F '#{pane_id}')"})
    hidden=$(p list-panes -t _hidden -F '#{pane_id}')
    (( $#ids == 4 )) || { print "setup: $#ids panes, not 4"; return 1 }
    export TMUX=$(p display -p '#{socket_path}'),0,0

    for state in working waiting done idle off; do
      TMUX_PANE=$ids[1] config/agent/hooks/tmux-state.sh $state < /dev/null
      got=$(p display -p -t $ids[1] '#{@agent}')
      [[ $got == ${state/off/} ]] || print "tmux-state.sh $state: @agent is '$got'"
    done

    # Claude Code's SessionStart records its session for reload_claude, codex's doesn't, SessionEnd clears it
    print -r '{"session_id": "s-1", "hook_event_name": "SessionStart"}' |
      TMUX_PANE=$ids[1] config/agent/hooks/tmux-state.sh idle
    got=$(p display -p -t $ids[1] '#{@agent-session}')
    [[ $got == s-1 ]] || print "Claude Code's SessionStart: @agent-session is '$got', not s-1"
    print -r '{"session_id": "s-2"}' | TMUX_PANE=$ids[2] config/agent/hooks/tmux-state.sh idle codex
    got=$(p display -p -t $ids[2] '#{@agent-session}')
    [[ -z $got ]] || print "codex's SessionStart set @agent-session ($got): reload_claude would resume it as Claude"
    TMUX_PANE=$ids[1] config/agent/hooks/tmux-state.sh off < /dev/null
    got=$(p display -p -t $ids[1] '#{@agent-session}')
    [[ -z $got ]] || print "SessionEnd left @agent-session ($got)"

    # the order of the lists: waiting, done, working, then idle; a pane in a _ session isn't listed
    p set -p -t $ids[1] @agent idle
    p set -p -t $ids[2] @agent working
    p set -p -t $ids[3] @agent done
    p set -p -t $ids[4] @agent waiting
    p set -p -t $hidden @agent waiting
    order=(${(f)"$(config/tmux/agents --list 2>&1 | cut -f1)"})
    expected=($ids[4] $ids[3] $ids[2] $ids[1])
    [[ $order == $expected ]] ||
      print "agents --list: ${(j: :)order}; should be ${(j: :)expected} (waiting, done, working, idle)"

    # next-agent needs a client: a tmux that logs switch-client and display, and forwards the rest
    print -r -- "#!/bin/sh
case \"\$1\" in switch-client|display) echo \"\$*\" >> $t/calls; exit 0 ;; esac
exec $real -L $sock \"\$@\"" > $t/stubs/tmux
    chmod +x $t/stubs/tmux
    PATH=$t/stubs:$PATH config/tmux/next-agent c $ids[1]
    [[ $(<$t/calls) == "switch-client -c c -t $ids[4]" ]] ||
      print "next-agent from an idle pane: '$(<$t/calls)', should go to the waiting pane $ids[4]"
    : > $t/calls
    PATH=$t/stubs:$PATH config/tmux/next-agent c $ids[4]
    [[ $(<$t/calls) == "switch-client -c c -t $ids[3]" ]] ||
      print "next-agent from the waiting pane: '$(<$t/calls)', should go to the done pane $ids[3]"
    : > $t/calls
    for pane in $ids; do p set -p -t $pane @agent idle; done
    PATH=$t/stubs:$PATH config/tmux/next-agent c $ids[1]
    [[ $(<$t/calls) == "display -c c no agent needs you" ]] ||
      print "next-agent with none waiting or done: '$(<$t/calls)', should say 'no agent needs you'"
  } always {
    tmux_drop $sock
  }
}

# zsh's own reload (reload_zsh, zsh/functions/zsh.zsh) in a pane of a private tmux server: the repo's .zshrc,
# a throwaway state dir and the watch every 0.05 s. A shell waiting at an empty prompt reloads by itself (its
# command line goes from `zsh -i` to the `zsh` it execs; a variable set in it is gone); one with text on its
# line keeps it, runs it in the old shell and reloads after it. The shell writes what it sees to files.
run_zsh_reload() {
  (( $+commands[tmux] )) || { print "tmux isn't installed"; return 2 }
  local t=$tmp/zsh-reload sock=check-zsh-$$ shell i
  mkdir -p $t/zdot $t/state
  print -r -- "_zsh_reload_every=5; source $repo/.zshrc" > $t/zdot/.zshrc
  p() { tmux -L $sock "$@" }
  mark() { XDG_STATE_HOME=$t/state zsh -fc "source $repo/zsh/functions/zsh.zsh; reload_zsh" }
  # waits up to 5 s for the file <1>; with all the checks running at once a shell can take seconds to start
  wait_file() { for i in {1..250}; do [[ -s $1 ]] && return 0; sleep 0.02; done; return 1 }
  # waits up to 5 s for the shell to wait at its prompt: its watch (_zsh_reload_watch) runs then
  at_prompt() { for i in {1..250}; do pgrep -qP $shell && return 0; sleep 0.02; done; return 1 }
  # types <1> into the shell and Enter
  run() { p send-keys -l -- $1; p send-keys Enter }
  {
    p -f /dev/null new-session -d -x 120 -y 20 -e XDG_STATE_HOME=$t/state -e ZDOTDIR=$t/zdot \
      -e TERM=xterm-256color "zsh -i" 2> $t/err || {
      [[ -n $SANDBOX_RUNTIME ]] && { print "tmux can't make its socket in Claude Code's sandbox"; return 2 }
      print -r -- "couldn't start a tmux server: $(<$t/err)"
      return 1
    }
    shell=$(p display -p '#{pane_pid}')
    run "x=old; print ready > $t/ready"
    wait_file $t/ready && at_prompt || { print "the shell never came to a prompt with its watch"; return 1 }
    mark
    for i in {1..250}; do [[ $(ps -o command= -p $shell) == zsh ]] && break; sleep 0.02; done
    [[ $(ps -o command= -p $shell) == zsh ]] || { print "a shell at an empty prompt didn't reload in 5 s"; return 1 }
    at_prompt || { print "the reloaded shell never came to a prompt"; return 1 }
    run "print -r -- \${x:-none} > $t/idle"
    wait_file $t/idle && [[ $(<$t/idle) == none ]] ||
      print "after the idle reload x is '$(<$t/idle 2> /dev/null)', not unset"

    run "x=old; print ready > $t/ready2"
    wait_file $t/ready2 && at_prompt
    p send-keys -l -- "print -r -- \${x:-none} > $t/typed"
    sleep 0.1
    mark
    # the watch looks every 0.05 s: it has seen the mark, and left the typed line alone, long before this
    sleep 0.5
    p send-keys Enter
    wait_file $t/typed && [[ $(<$t/typed) == old ]] ||
      print "a line typed before the mark didn't run in the old shell: '$(<$t/typed 2> /dev/null)'"
    at_prompt
    run "print -r -- \${x:-none} > $t/after"
    wait_file $t/after && [[ $(<$t/after) == none ]] ||
      print "the shell didn't reload after running the typed line: x is '$(<$t/after 2> /dev/null)'"
  } always {
    tmux_drop $sock
  }
}

# reload_nvim on two nvims (--clean, without the config) in a private tmux server, their sockets in a
# throwaway dir: the one with nothing unsaved restarts (another process, v:startreason restart) with both its
# files back, the one with an unsaved change stays and is listed.
run_reload_nvim() {
  (( $+commands[tmux] && $+commands[nvim] )) || { print "tmux or nvim isn't installed"; return 2 }
  local t=$tmp/nvim-reload sock=check-nvim-$$ out got before i
  mkdir -p $t/s/a $t/s/b
  print one > $t/one.txt && print two > $t/two.txt
  p() { tmux -L $sock "$@" }
  {
    p -f /dev/null new-session -d -x 120 -y 20 "nvim --clean --listen $t/s/a/nvim.1.0 $t/one.txt $t/two.txt" \
      2> $t/err || {
      [[ -n $SANDBOX_RUNTIME ]] && { print "tmux can't make its socket in Claude Code's sandbox"; return 2 }
      print -r -- "couldn't start a tmux server: $(<$t/err)"
      return 1
    }
    p split-window -d "nvim --clean --listen $t/s/b/nvim.2.0 $t/two.txt"
    for i in {1..150}; do [[ -S $t/s/a/nvim.1.0 && -S $t/s/b/nvim.2.0 ]] && break; sleep 0.02; done
    # both attached: :restart needs the UI
    for i in {1..150}; do
      [[ $(nvim --server $t/s/b/nvim.2.0 --remote-expr 'len(nvim_list_uis())' 2> /dev/null) == 1 &&
        $(nvim --server $t/s/a/nvim.1.0 --remote-expr 'len(nvim_list_uis())' 2> /dev/null) == 1 ]] && break
      sleep 0.02
    done
    nvim --server $t/s/b/nvim.2.0 --remote-expr 'execute("normal! Ochanged")' > /dev/null 2>&1
    before=$(nvim --server $t/s/a/nvim.1.0 --remote-expr 'getpid()' 2> /dev/null)
    out=$(zsh -fc "source $repo/zsh/functions/nvim.zsh; reload_nvim $t/s")
    [[ $out == *restarted*one.txt* ]] || print -r -- "the nvim with nothing unsaved wasn't restarted: $out"
    [[ $out == *"two.txt: unsaved changes"* ]] || print -r -- "the nvim with an unsaved change isn't listed: $out"
    for i in {1..150}; do
      got=$(nvim --server $t/s/a/nvim.1.0 --remote-expr \
        'getpid() . " " . v:startreason . " " . len(getbufinfo({"buflisted": 1}))' 2> /dev/null)
      [[ -n $got && ${got%% *} != $before ]] && break
      sleep 0.02
    done
    [[ ${got%% *} != $before && ${got#* } == 'restart 2' ]] ||
      print -r -- "after reload_nvim: '$got'; should be a new nvim (not $before), started by restart, with 2 files"
  } always {
    tmux_drop $sock
  }
}

# agent_ask (zsh/bin/agent_ask) end to end, in a throwaway repo that has agent.zsh, agent_ask and stub tools
# (echo answers every prompt "echo <n>: <its last line>", a pasted one once its lines stop coming, quit exits
# with 3, slow never answers), inside a pane of a private tmux server, since agent_ask needs $TMUX and
# $TMUX_PANE: a script runs the cases there and leaves their outputs and exit codes in files, which this reads.
# The tools are zsh -fc stand-ins that write $AGENT_ASK_DIR/answer.<n> and turn the way
# config/agent/hooks/answer.sh does.
run_agent_ask() {
  (( $+commands[tmux] )) || { print "tmux isn't installed"; return 2 }
  local t=$tmp/ask sock=check-ask-$$ i
  local R=$t/repo O=$t/out
  mkdir -p $R/zsh/{functions,bin} $O $t/home $t/state
  : > $t/home/.zshrc  # an empty one: zsh -i in the windows would offer its new-user setup
  cp zsh/functions/agent.zsh $R/zsh/functions/
  cp zsh/bin/agent_ask $R/zsh/bin/
  cat > $R/zsh/functions/echo.zsh <<'STUB'
function _agent_echo_start() { reply=(true) }
function _agent_echo_ask() { reply=(zsh -fc 'n=0 p=$1; while :; do (( n++ )); l=(${(f)p}); print -r -- "echo $n: $l[-1]" > $AGENT_ASK_DIR/answer.$n; print $n > $AGENT_ASK_DIR/turn; read -r p || exit; while read -r -t 1 x; do p+=$'"'"'\n'"'"'$x; done; done' _ '{prompt}') }
function _agent_quit_start() { reply=(true) }
function _agent_quit_ask() { reply=(zsh -fc 'print "it broke"; exit 3' _ '{prompt}') }
function _agent_slow_start() { reply=(true) }
function _agent_slow_ask() { reply=(zsh -fc 'sleep 30' _ '{prompt}') }
STUB
  cat > $t/cases.zsh <<'CASES'
# the cases, run in a pane: each `run <name> <command…>` leaves $O/<name>.out and $O/<name>.rc
A=$R/zsh/bin/agent_ask
run() { local n=$1; shift; "$@" > $O/$n.out 2>&1 < /dev/null; print $? > $O/$n.rc }
run ask $A --tool echo --name e1 --timeout 20 "hello"$'\n'"the last line"
run to $A --to e1 --timeout 20 "second"
run list $A --list
run badmodel $A --tool echo --model 'x;rm' hi
run badtool $A --tool nope hi
run badopt $A --dangerously-x --tool echo hi
run depth env AGENT_ASK_DEPTH=1 $A --tool echo hi
run editflag $A --edit --tool echo hi
run keys $A --to e1 --timeout 20 $'x\x1b[Zy'
run quit $A --tool quit --name q1 --timeout 20 hi
run quitclose $A --close q1
run slow $A --tool slow --name s1 --timeout 2 hi
run slowclose $A --close s1
for n in e2 e3 e4; do run open$n $A --tool echo --name $n --timeout 20 hi; done
run fifth $A --tool echo --name e5 --timeout 20 hi
tmux list-windows -F '#{window_name}' > $O/windows.before
run close $A --close e1
tmux list-windows -F '#{window_name}' > $O/windows.after
touch $O/done
CASES
  p() { tmux -L $sock "$@" }
  {
    # the cases are the session's command, so the pane has $TMUX and $TMUX_PANE; the server's HOME and
    # XDG_STATE_HOME are the throwaway ones, which the windows agent_ask opens inherit
    HOME=$t/home XDG_STATE_HOME=$t/state p -f /dev/null new-session -d -s main -x 200 -y 50 \
      "R=$R O=$O zsh -f $t/cases.zsh" 2> $t/err || {
      [[ -n $SANDBOX_RUNTIME ]] && { print "tmux can't make its socket in Claude Code's sandbox"; return 2 }
      print -r -- "couldn't start a tmux server: $(<$t/err)"
      return 1
    }
    for i in {1..120}; do
      [[ -e $O/done ]] && break
      sleep 0.5
    done
    [[ -e $O/done ]] || { print "the cases didn't finish in 60 s"; return 1 }

    local out
    rc() { print -r -- $(<$O/$1.rc) }
    out() { print -r -- "$(<$O/$1.out)" }
    [[ $(rc ask) == 0 && $(out ask) == *"echo 1: the last line"* ]] ||
      print -r -- "ask: exit $(rc ask), '$(out ask)'"
    [[ $(rc to) == 0 && $(out to) == *"echo 2: second"* ]] || print -r -- "--to: exit $(rc to), '$(out to)'"
    [[ $(out list) == e1* ]] || print -r -- "--list doesn't show e1: '$(out list)'"
    [[ $(rc badmodel) == 1 && $(out badmodel) == *"bad model"* ]] || print -r -- "--model 'x;rm' wasn't refused"
    [[ $(rc badtool) == 1 && $(out badtool) == *"unknown agent tool"* ]] || print -r -- "--tool nope wasn't refused"
    [[ $(rc badopt) == 1 && $(out badopt) == *"unknown option"* ]] || print -r -- "an unknown option wasn't refused"
    [[ $(rc depth) == 1 && $(out depth) == *"can't ask further"* ]] || print -r -- "AGENT_ASK_DEPTH=1 wasn't refused"
    [[ $(rc editflag) == 1 && $(out editflag) == *agent_ask_edit* ]] || print -r -- "--edit wasn't refused for agent_ask_edit"
    [[ $(rc keys) == 0 && $(out keys) == *"echo 3: x[Zy"* ]] ||
      print -r -- "a follow-up's escape wasn't taken out: exit $(rc keys), '$(out keys)'"
    [[ $(rc quit) == 1 && $(out quit) == *"it broke"* ]] ||
      print -r -- "a tool that exits: exit $(rc quit), '$(out quit)' (should be 1 with the end of its window)"
    [[ $(rc slow) == 75 ]] || print -r -- "--timeout 2 on a tool that doesn't answer: exit $(rc slow), not 75"
    [[ $(rc opene4) == 0 && $(rc fifth) == 1 && $(out fifth) == *"at most 4"* ]] ||
      print -r -- "a 5th child: exit $(rc fifth), '$(out fifth)' (open e4: $(rc opene4))"
    [[ -e $t/state/agent-ask/e5 ]] && print "the refused 5th child left a state directory"
    [[ $(<$O/windows.before) == *ask-e1* ]] || print "ask-e1 has no window before --close"
    [[ $(<$O/windows.after) == *ask-e1* ]] && print "--close left the window ask-e1"
    return 0
  } always {
    tmux_drop $sock
  }
}

# config/agent/hooks/answer.sh: with AGENT_ASK_DIR in agent_ask's state directory it writes the Stop message of
# each turn to answer.<n> and n to turn; outside that directory, or without the variable, it writes nothing
run_agent_answer() {
  local t=$tmp/answer d got
  d=$t/state/agent-ask/c1
  mkdir -p $d $t/other/c1
  local hook=$PWD/config/agent/hooks/answer.sh
  print -r -- '{"last_assistant_message":"hi"}' | XDG_STATE_HOME=$t/state AGENT_ASK_DIR=$d PATH=$minimal_path $hook
  [[ $(<$d/answer.1 2> /dev/null) == hi && $(<$d/turn 2> /dev/null) == 1 ]] ||
    print "answer.sh: the first turn wrote answer.1 '$(<$d/answer.1 2> /dev/null)', turn '$(<$d/turn 2> /dev/null)'"
  print -r -- '{"last_assistant_message":"again"}' | XDG_STATE_HOME=$t/state AGENT_ASK_DIR=$d PATH=$minimal_path $hook
  [[ $(<$d/answer.2 2> /dev/null) == again && $(<$d/turn 2> /dev/null) == 2 ]] ||
    print "answer.sh: the second turn wrote answer.2 '$(<$d/answer.2 2> /dev/null)', turn '$(<$d/turn 2> /dev/null)'"
  print -r -- '{"last_assistant_message":"no"}' | XDG_STATE_HOME=$t/state AGENT_ASK_DIR=$t/other/c1 PATH=$minimal_path $hook
  [[ -n $(print $t/other/c1/*(N)) ]] && print "answer.sh wrote into a directory outside the state directory"
  print -r -- '{"last_assistant_message":"no"}' | XDG_STATE_HOME=$t/state PATH=$minimal_path $hook
  [[ $(<$d/turn) == 2 ]] || print "answer.sh wrote without AGENT_ASK_DIR"
}

# config/agent/hooks/gate.sh, in a throwaway repo whose agent.check fails while a file named bad exists: a turn
# that changed nothing passes quietly; a change that fails the check blocks with the check's output; ending the
# turn again without a change passes with a warning; a fix passes quietly; 4 failing tries in a row block 3
# times, then pass with a warning; agent.gate false and an agent_ask child are left alone
run_agent_gate() {
  local t=$tmp/gate hook=$PWD/config/agent/hooks/gate.sh got i
  local -a seen
  # unsigned: signing goes through Secretive's agent, which can fail to answer while the groups run at once
  mkdir -p $t && git init -q $t/r &&
    git -C $t/r -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m init || return
  git -C $t/r config agent.check 'test ! -e bad || { print bad file found; exit 1 }'
  local json='{"session_id":"s1","cwd":"'$t/r'"}'
  gate() { print -r -- $json | XDG_STATE_HOME=$t/state PATH=$minimal_path $hook $1 2>&1 }
  # what=<what a stop printed>: block, warn or nothing
  what() { jq -r 'if .decision == "block" then "block" elif .systemMessage then "warn" else "?" end' <<< $1 }
  gate start > /dev/null
  [[ -z $(gate stop) ]] || print "gate.sh: a turn that changed nothing didn't pass quietly"
  gate start > /dev/null; touch $t/r/bad; got=$(gate stop)
  [[ $(what $got) == block && $got == *"bad file found"* ]] ||
    print "gate.sh: a failing change didn't block with the check's output: $got"
  got=$(gate stop)
  [[ $(what $got) == warn ]] || print "gate.sh: ending again without a change didn't pass with a warning: $got"
  gate start > /dev/null; mv $t/r/bad $t/r/good
  [[ -z $(gate stop) ]] || print "gate.sh: a fix didn't pass quietly"
  gate start > /dev/null
  for i in 1 2 3 4; do
    print $i > $t/r/bad
    got=$(gate stop)
    seen+=(${${got:+$(what $got)}:-nothing})
  done
  [[ $seen == 'block block block warn' ]] || print "gate.sh: 4 failing tries gave '$seen', not 3 blocks and a warning"
  git -C $t/r config agent.gate false; print 5 > $t/r/bad
  [[ -z $(gate stop) ]] || print "gate.sh: ran with agent.gate false"
  git -C $t/r config --unset agent.gate; print 6 > $t/r/bad
  got=$(print -r -- $json | AGENT_ASK_DIR=$t/x XDG_STATE_HOME=$t/state PATH=$minimal_path $hook stop 2>&1)
  [[ -z $got ]] || print "gate.sh: ran for an agent_ask child"
}

# config/agent/hooks/runs.sh in a throwaway repo, and agent_resume --runs reading what it wrote: two turns with
# a commit between give one record with the first prompt as the task, 2 turns, 1 commit, the transcript's model
# and ended after SessionEnd; a SessionEnd without a prompt and the lesson reviewer leave no record; an agent_ask
# child is kind ask; agent_resume --runs lists the repo's run with the gate's result and the model
run_agent_runs() {
  local t=$tmp/runs hook=$PWD/config/agent/hooks/runs.sh got
  mkdir -p $t && git init -q $t/r &&
    git -C $t/r -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m init || return
  print -r -- '{"type":"assistant","message":{"model":"claude-test-1","content":[]}}' > $t/tr.jsonl
  runs() {
    jq -nc --arg s $2 --arg p "$3" --arg c $t/r --arg tr $t/tr.jsonl \
      '{session_id: $s, prompt: $p, cwd: $c, transcript_path: $tr}' |
      XDG_STATE_HOME=$t/state PATH=$minimal_path $hook $1 2>&1
  }
  runs start s1 'fix   the
thing'; runs stop s1
  git -C $t/r -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m two
  runs start s1 'and more'; runs stop s1; runs end s1
  got=$(jq -c '[.task, .turns, .commits, .model, .ended, .kind]' $t/state/agent/runs/s1.json 2>&1)
  [[ $got == '["fix the thing",2,1,"claude-test-1",true,"agent"]' ]] ||
    print "runs.sh: two turns and a commit gave $got"
  runs end s2
  [[ ! -e $t/state/agent/runs/s2.json ]] || print "runs.sh: a SessionEnd without a prompt left a record"
  AGENT_REVIEW=1 runs start s3 x
  [[ ! -e $t/state/agent/runs/s3.json ]] || print "runs.sh: logged the lesson reviewer"
  AGENT_ASK_DIR=$t/x runs start s4 x
  [[ $(jq -r .kind $t/state/agent/runs/s4.json 2> /dev/null) == ask ]] || print "runs.sh: an agent_ask child isn't kind ask"
  mkdir -p $t/state/agent-gate/s1 && print -r -- 'abc pass' > $t/state/agent-gate/s1/checked
  got=$(cd $t/r && XDG_STATE_HOME=$t/state T=$t real_script_dir=$repo zsh -fc 'source $1; agent_resume --runs' _ \
    $tmp/agent-helpers.zsh 2>&1 | grep 'fix the thing')
  [[ $got == *claude*test-1*✓*+1*'fix the thing' ]] || print "agent_resume --runs: the run reads '$got'"
}

# the task record and the roles (zsh/functions/agent.zsh, docs/agent.md, "Tasks and roles"), with a stand-in
# Claude Code: a role's model reaches the tool and the record; no role, no model; an unknown role starts
# nothing; review, land (with the task's own check, no agent.check) and their history; a dropped task, brought
# back, is open again; a reused name keeps the ended task aside; the check gate runs the task's check over
# agent.check; agent_resume --tasks lists it
run_agent_tasks() {
  local t=$tmp/agent-tasks
  mkdir -p $t
  cat > $t/run.zsh <<'EOF'
source $H
_agent_claude_start() { reply=(print -r -- started "$@") }
_agent_claude_review() { reply=(print -r -- reviewing "$@") }
models=$real_script_dir/config/agent/models.json
task() { jq -r "$2" $(_agent_task_file $(wt $1)) 2> /dev/null }
case_start() {
  local want=$(jq -r .roles.read.claude $models)
  out=$(agent --role read --check 'echo ok' x 'fix  the
login' 2>&1) || bad "agent --role read returns $?"
  [[ $out == *"started --model $want fix"* ]] || bad "the role's model $want didn't reach the tool: $out"
  [[ $(task x '[.goal, .check, .role, .model, .state, .kind] | join("|")') == "fix the login|echo ok|read|$want|open|agent" ]] ||
    bad "the record reads $(task x '[.goal, .check, .role, .model, .state, .kind] | join("|")')"
}
case_default() {
  out=$(agent y go 2>&1)
  [[ $out == *"started go"* && $out != *--model* ]] || bad "without a role the tool got a model: $out"
  [[ $(task y '.role + .model') == '' ]] || bad "without a role the record has $(task y '.role + .model')"
  agent --role nope z > /dev/null 2>&1 && bad "an unknown role started the tool"
  [[ -d $(wt z) ]] && bad "an unknown role made a worktree"
  return 0
}
case_land() {
  agent --check true x 'add a' > /dev/null 2>&1
  save $(wt x) a.txt
  out=$(agent_review x 2>&1)
  [[ $out == *"--model $(jq -r .roles.code.claude $models)"* ]] || bad "agent_review isn't on the role code's model: $out"
  [[ $(task x .state) == review ]] || bad "after agent_review the task is $(task x .state)"
  agent_land x > /dev/null 2>&1 || bad "agent_land with the task's check and no agent.check returns $?"
  [[ $(task x .state) == landed && $(task x .result) == *'landed 1 commit on main'*'checked with true' ]] ||
    bad "after agent_land: $(task x '.state + ": " + .result')"
  [[ $(task x '.history | length') == 3 ]] || bad "the history has $(task x '.history | map(.note) | join(", ")')"
}
case_drop() {
  agent x > /dev/null 2>&1; save $(wt x) a.txt
  agent_done --force x > /dev/null 2>&1
  [[ $(task x .state) == dropped && $(task x .result) == *refs/agents/x* ]] || bad "--force left $(task x '.state + ": " + .result')"
  _agent_worktree $r x > /dev/null
  [[ $(task x .state) == open && $(task x .result) == '' ]] || bad "brought back, the task is $(task x .state)"
}
case_reuse() {
  agent x first > /dev/null 2>&1; agent_done x > /dev/null 2>&1
  [[ $(task x .state) == landed ]] || bad "agent_done of a merged agent left the task $(task x .state)"
  agent x second > /dev/null 2>&1
  local -a kept=($XDG_STATE_HOME/agent/tasks/*.<->.json(N))
  [[ $(task x .goal) == second && $(task x .state) == open && $#kept == 1 ]] ||
    bad "a reused name: goal $(task x .goal), $(task x .state), $#kept kept aside"
  [[ $(jq -r .goal $kept[1] 2> /dev/null) == first ]] || bad "the ended task set aside has goal $(jq -r .goal $kept[1])"
}
case_gate() {
  git config agent.check true
  agent --check false x > /dev/null 2>&1
  local json=$(jq -nc --arg c $(wt x) '{session_id: "g1", cwd: $c}')
  print -r -- $json | $real_script_dir/config/agent/hooks/gate.sh start
  print change > $(wt x)/b.txt
  [[ $(print -r -- $json | $real_script_dir/config/agent/hooks/gate.sh stop) == *'"block"'* ]] ||
    bad "the gate didn't run the task's failing check over agent.check"
}
case_list() {
  agent x 'list me' > /dev/null 2>&1
  out=$(agent_resume --tasks 2>&1)
  [[ $out == *open*claude*"repo/x"*'list me' ]] || bad "agent_resume --tasks reads: $out"
}
runcases start default land drop reuse gate list
EOF
  H=$tmp/agent-helpers.zsh T=$t real_script_dir=$repo zsh -f $t/run.zsh
}

# config/agent/hooks/review.sh with a stand-in claude that always proposes one lesson: a session of 2 prompts
# isn't reviewed; one of 6 is, once, its lesson waits and SessionStart's notice counts it; the same session
# again reviews nothing new; take adds the text to its target and refuses a target in a missing directory; drop
# sets one aside; undo takes a take back, unless the file changed since; a reworded take adds the new text; an
# agent_ask child isn't reviewed; a session in a worktree is given the memory folder of the
# repository's main checkout, the one Claude Code keeps for all its worktrees; backfill reviews the project's
# unreviewed sessions, its worktrees' too, newest first, up to n of them
run_agent_review() {
  local t=$tmp/review hook=$PWD/config/agent/hooks/review.sh got i
  local s=$t/state/agent/lessons
  mkdir -p $t/bin $t/r $t/tx || return
  # the stand-in reviewer: its answer, as claude -p --output-format json prints it
  print -r -- '#!/bin/zsh
cat > '$t'/prompt
jq -n --arg t '$t'/r/AGENTS.md '\''{result: ([{kind: "agents", target: $t, action: "add", text: "- a lesson",
  why: "w", evidence: "e"}, {kind: "agents", target: "/nonexistent/x.md", text: "t", why: "w", evidence: "e"}]
  | tojson)}'\''' > $t/bin/claude && chmod +x $t/bin/claude
  # transcript <file> <prompts>: a Claude Code transcript with that many prompts and a tool call each
  transcript() {
    for i in {1..$2}; do
      print -r -- '{"type":"user","message":{"content":"prompt '$i'"}}'
      print -r -- '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}'
    done > $1
  }
  # session_end <session> [env…]: the session ends; the review runs in the foreground, so it's done after
  session_end() {
    local session=$1; shift
    jq -n --arg s $session --arg t $t/tx/$session.jsonl --arg c ${cwd:-$t/r} '{session_id: $s, transcript_path: $t, cwd: $c}' |
      env XDG_STATE_HOME=$t/state PATH=$t/bin:$minimal_path AGENT_REVIEW_FOREGROUND=1 "$@" $hook
  }
  review() { XDG_STATE_HOME=$t/state PATH=$minimal_path $hook "$@" }
  transcript $t/tx/short.jsonl 2; session_end short
  [[ -z $(print $s/pending/*(N)) ]] || print "review.sh: reviewed a session of 2 prompts"
  transcript $t/tx/long.jsonl 6; session_end long
  # the lesson for AGENTS.md first, then the one whose target is in a missing directory
  local -a keys=(${(f)"$(review list | sort -t$'\t' -k2 | cut -f1)"})
  (( $#keys == 2 )) || print "review.sh: a session of 6 prompts left ${#keys} lessons, not 2: $(cat $s/log 2> /dev/null)"
  [[ $(print '{}' | review notice) == *'2 lesson'* ]] || print "review.sh: the notice didn't count the 2 lessons"
  session_end long
  [[ $(grep -c lesson $s/log) == 1 ]] || print "review.sh: the same session was reviewed again with nothing new"
  got=$(review take ${keys[1]})
  [[ $got == "1 $t/r/AGENTS.md" && $(<$t/r/AGENTS.md) == '- a lesson' ]] ||
    print "review.sh: take printed '$got' and wrote '$(<$t/r/AGENTS.md 2> /dev/null)'"
  review take ${keys[2]} 2> /dev/null && print "review.sh: took a lesson whose target is in a missing directory"
  review drop ${keys[2]}
  [[ -z $(review list) && $(jq -r .outcome $s/done.jsonl | tr '\n' ' ') == 'taken dropped ' ]] ||
    print "review.sh: after take and drop, still waiting: $(review list)"
  # undo: the file take made is gone and the lesson waits again; reworded, take adds the new text; an undo
  # after the file changed refuses and leaves it
  review undo ${keys[1]}
  [[ ! -e $t/r/AGENTS.md && $(review list | cut -f1) == ${keys[1]} ]] ||
    print "review.sh: undo left '$(cat $t/r/AGENTS.md 2> /dev/null)', waiting: $(review list)"
  print -r -- '- reworded' > $t/reworded
  review take ${keys[1]} $t/reworded > /dev/null
  [[ $(<$t/r/AGENTS.md) == '- reworded' ]] || print "review.sh: a reworded take wrote '$(<$t/r/AGENTS.md)'"
  print more >> $t/r/AGENTS.md
  review undo ${keys[1]} 2> /dev/null && print "review.sh: undid a take whose file changed since"
  transcript $t/tx/child.jsonl 6; session_end child AGENT_ASK_DIR=$t/x
  [[ -z $(print $s/pending/*(N)) ]] || print "review.sh: reviewed an agent_ask child"
  local git=(git -c user.name=t -c user.email=t@t -c commit.gpgsign=false)
  local memory=$t/.claude/projects/${${t:A}//[^A-Za-z0-9]/-}-r/memory
  $git -C $t/r init -q && $git -C $t/r commit -q --allow-empty -m x && $git -C $t/r worktree add -q $t/r/wt 2> /dev/null &&
    mkdir -p $memory && print -r -- '- [x](x.md) — x' > $memory/MEMORY.md || { print "review.sh: no worktree to try"; return }
  transcript $t/tx/wt.jsonl 6; cwd=$t/r/wt session_end wt HOME=$t
  grep -qF "=== $memory/MEMORY.md" $t/prompt ||
    print "review.sh: a session in a worktree wasn't given the main checkout's memory folder $memory"
  # backfill: the project's sessions and its worktrees', newest first; a short one isn't counted, one reviewed
  # before is left alone, and n stops it
  mkdir -p ${memory:h}--claude-worktrees-wt
  transcript ${memory:h}/old.jsonl 6; transcript ${memory:h}--claude-worktrees-wt/mid.jsonl 6
  transcript ${memory:h}/new.jsonl 2; cp $t/tx/long.jsonl ${memory:h}/long.jsonl
  touch -t 202601010000 ${memory:h}/old.jsonl; touch -t 202601020000 ${memory:h}--claude-worktrees-wt/mid.jsonl
  print 99 > $s/reviewed/long
  backfill() { env XDG_STATE_HOME=$t/state PATH=$t/bin:$minimal_path HOME=$t $hook backfill $t/r/wt $1 }
  got=$(backfill 1)
  [[ -e $s/reviewed/mid && ! -e $s/reviewed/old && ! -e $s/reviewed/new && $(<$s/reviewed/long) == 99 &&
    $got == *'1 session(s) reviewed'* ]] || print "review.sh: backfill 1 printed '$got', reviewed: $(ls $s/reviewed)"
  got=$(backfill 5)
  [[ -e $s/reviewed/old && ! -e $s/reviewed/new && $got == *'1 session(s) reviewed'* ]] ||
    print "review.sh: backfill 5 printed '$got', reviewed: $(ls $s/reviewed)"
}

# each early run's problems, as a check: the promise is the label below
check_agent_done() { early_result agent_done "7 cases"; }
check_agent_resume() { early_result agent_resume "5 cases"; }
check_agent_land() { early_result agent_land "6 cases"; }
check_gland() { early_result gland "13 cases"; }
check_agent_start() { early_result agent_start "3 cases"; }
check_agent_codex() { early_result agent_codex "2 cases"; }
check_agent_search() { early_result agent_search "both tools, tool output, subagents, quotes"; }
check_github_watch() { early_result github_watch "5 runs and the inbox"; }
check_agent_state() { early_result agent_state "hook, list, next-agent"; }
check_agent_ask() { early_result agent_ask "ask, follow-up, refusals, exits, limit, close"; }
check_agent_answer_hook() { early_result agent_answer "2 turns, 2 refusals"; }
check_agent_gate_hook() { early_result agent_gate "7 cases"; }
check_agent_review_hook() { early_result agent_review_hook "11 cases"; }
check_agent_runs_hook() { early_result agent_runs_hook "6 cases"; }
check_zsh_reload() { early_result zsh_reload "idle, typed line"; }
check_reload_nvim() { early_result reload_nvim "clean, unsaved"; }
check_agent_tasks() { early_result agent_tasks "7 cases"; }

agent_helpers
early agent_done run_agent_done
early agent_resume run_agent_resume
early agent_land run_agent_land
early gland run_gland
early agent_start run_agent_start
early agent_codex run_agent_codex
early agent_search run_agent_search
early github_watch run_github_watch
early agent_state run_agent_state
early agent_ask run_agent_ask
early agent_answer run_agent_answer
early agent_gate run_agent_gate
early agent_review_hook run_agent_review
early agent_runs_hook run_agent_runs
early zsh_reload run_zsh_reload
early reload_nvim run_reload_nvim
early agent_tasks run_agent_tasks

group "Behaviour: the scripts that run on their own do what they should"
check "zsh starts without errors" check_zsh_start
check "zsh's functions find the repo in Claude Code's shell" check_zsh_exports
check "the policy hook blocks every recursive rm and denied command, and nothing else" check_policy_hook
check "the format hook formats only where the project asks for it" check_format_hook
check "the bell hook keeps quiet outside tmux" check_bell_hook
check "the notify hook notifies a permission or a question, never a finished turn" check_notify_hook
check "notify.sh --say notifies unless you look at the pane" check_notify_say
check "a long command inside tmux rings the bell and notifies, a short one doesn't" check_long_command
check "the status line shows what the session reports" check_statusline
check "new skills are linked into ~/.claude, removed ones unlinked" check_skill_links
check "the repo's Claude settings merge into Claude Code's own" check_settings_merge
check "usage lines split into flags and description the same for Tab and ;?" check_usage_split
check "the shell marks its prompts and commands inside tmux, and only there" check_prompt_marks
check "C-a y and C-a v find the last command's output and the prompts from the marks" check_scrollback
check "C-a Y lists the URLs, paths and hashes on the screen" check_onscreen
check "after a pull, the running programs reload what changed" check_reload
check "open shells reload themselves at an empty prompt, never over a typed line" check_zsh_reload
check "reload_nvim restarts the nvims with nothing unsaved, with their files" check_reload_nvim
check "reload_claude restarts only the idle Claude Codes with an empty prompt" check_reload_claude
check "agent_done removes a worktree only when nothing would be lost" check_agent_done
check "_agent_worktree brings back what agent_done left" check_agent_resume
check "agent_land lands only a clean, rebased, checked branch" check_agent_land
check "gland lands only a clean, rebased, checked branch; gpush never pushes a diverged main" check_gland
check "agent starts the chosen tool in a new worktree" check_agent_start
check "Codex's conversations are listed, resumed and told from reviews" check_agent_codex
check "agent_resume --search finds what was said, not tool output, in both tools' conversations" check_agent_search
check "the GitHub watcher notices what changed and nothing else" check_github_watch
check "the agents' state and the order the lists show it in" check_agent_state
check "agent_ask hands a task to another tool and brings the answer back" check_agent_ask
check "answer.sh writes a child's answers only into agent_ask's state" check_agent_answer_hook
check "gate.sh blocks a turn's end while its change fails the checks, 3 times at most" check_agent_gate_hook
check "review.sh proposes lessons once per session and takes or drops them on request" check_agent_review_hook
check "runs.sh logs each session once, with its turns, commits and model, and agent_resume --runs lists it" check_agent_runs_hook
check "a task's record follows it from start to land, its role picks the model, and its check is the gate's" check_agent_tasks
