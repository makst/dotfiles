# Consistency checks: the files that describe the same thing agree. The setup's steps and links and their
# tables in docs/setup.md, the docs and the README, nvim's plugins and lazy-lock.json, each key in nvim,
# VS Code, Android Studio and docs/vim-keys.md, and the keyboard split between Ghostty, tmux,
# AeroSpace and nvim. The ones that compare a doc or a convention with the config only warn (check -w); the
# pinned plugins, the keys and the keyboard split fail, since there a mismatch is a real bug. Sourced by
# check_dotfiles; lib.zsh has the helpers and indexes.

# table_column <file> <section> [column]: the first word of each code span in a column (default 1) of the
# tables under a heading of the file (setext or #)
table_column() {
  awk -v want="$2" -v column=${3:-1} '
    /^(---|===)$/ { section = prev }
    /^#+ / { section = $0; sub(/^#+ +/, "", section) }
    { prev = $0 }
    !/^\|/ { row = 0 }
    section == want && /^\|/ && !/^\|[-|: ]+$/ && row++ {
      line = $0
      gsub(/\\\|/, "\001", line)
      split(line, cell, "|")
      s = cell[column + 1]
      while (match(s, /`[^`]+`/)) {
        span = substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH)
        gsub(/\001/, "|", span)
        print span
      }
    }
  ' $1
}

# setup_steps: the steps setup_dotfiles runs, one per line, from its `for step in … ; do`
setup_steps() {
  local text=$(awk '/for step in/ { on = 1 } on { print } on && /; do/ { exit }' zsh/functions/setup.zsh)
  text=${${${text//\\/ }#*for step in}%%; do*}
  print -rl -- ${=text}
}

# steps defined: every step setup_dotfiles runs is a function. This one fails: an undefined step breaks the
# setup, where a table that is behind (check_setup_steps) only warns.
check_steps_defined() {
  local -a steps=(${(f)"$(setup_steps)"}) defined=(${(f)"$(zsh_definitions)"})
  local f
  for f in $steps; do
    (( $defined[(Ie)$f] )) || print -r -- "zsh/functions/setup.zsh: setup_dotfiles runs $f, which isn't defined"
  done
  note="$(count $#steps step)"
}

# setup steps: docs/setup.md's table of steps lists exactly what setup_dotfiles runs (and setup_machine, which
# runs first), and every other setup_* function is under "Not part of setup_dotfiles"
check_setup_steps() {
  local -a steps=(${(f)"$(setup_steps)"}) defined=(${(f)"$(zsh_definitions)"})
  local -a table=(${${(f)"$(table_column docs/setup.md 'What `setup_dotfiles` does')"}%% *})
  local -a apart=(${${(f)"$(awk '/^Not part of `setup_dotfiles`/ { on = 1; next } on && /^[A-Za-z]/ { exit }
    on && /^- `/ { s = $0; sub(/^- `/, "", s); sub(/`.*/, "", s); print s }' docs/setup.md)"}%% *})
  local f
  for f in $steps setup_machine; do
    (( $table[(Ie)$f] )) || print -r -- "docs/setup.md: $f isn't in the table of what setup_dotfiles does"
  done
  for f in $table; do
    (( $steps[(Ie)$f] )) || [[ $f == setup_machine ]] ||
      print -r -- "docs/setup.md: the table of steps lists $f, which setup_dotfiles doesn't run"
  done
  for f in ${(M)defined:#(setup_*|*_setup)}; do
    (( $steps[(Ie)$f] || $apart[(Ie)$f] )) || [[ $f == (setup_machine|setup_dotfiles) ]] ||
      print -r -- "zsh/functions: $f is neither a step of setup_dotfiles nor under \"Not part of\" in docs/setup.md"
  done
  note="$(count $#steps step)"
}

# symlinks: every link the setup makes is in docs/setup.md's table of symlinks, and every row there is made
# by the setup; <name> in a row stands for any name
check_symlinks() {
  local -a rows=(${${(f)"$(table_column docs/setup.md Symlinks)"}%/})
  local dst src where row
  local -A listed
  while IFS=$'\t' read -r dst src where; do
    for row in $rows; do
      # as patterns, with ~ out of the way (zsh would expand it) and <name> as *
      [[ ${dst/#\~/HOME} == ${~${${row/#\~/HOME}//<[^>]##>/*}} ]] && { listed[$row]=1; continue 2 }
    done
    print -r -- "$where: links $dst, which isn't in docs/setup.md's table of symlinks"
  done < $tmp/links.out
  for row in $rows; do
    (( $+listed[$row] )) || print -r -- "docs/setup.md: the table of symlinks has $row, which the setup doesn't link"
  done
  note=$(count $#rows link)
}

# links diagram: the diagram in docs/setup.md, "Symlinks", is the one checks/links_diagram makes from what the
# setup links now
check_links_diagram() {
  local -a lines
  local -i start end
  if ! links_diagram_place; then
    print -r -- "docs/setup.md: no <!-- links_diagram: … --> and <!-- end links_diagram --> lines around the diagram"
    return
  fi
  [[ ${(F)lines[start+1,end-1]} == "$(links_diagram)" ]] ||
    print -r -- "docs/setup.md: the links diagram is behind what the setup links: run checks/links_diagram -w"
}

# README: every page in docs/ is linked from the README
check_readme() {
  local kind file line target
  local -A linked
  while IFS=$'\t' read -r kind file line target; do
    [[ $kind == L && $file == README.md ]] && linked[${target%%\#*}]=1
  done < $tmp/md.out
  for file in ${(M)md_files:#docs/*.md}; do
    (( $+linked[$file] )) || print -r -- "README.md doesn't link to $file"
  done
  note=$(count ${#${(M)md_files:#docs/*.md}} page)
}

# this Mac's files: each template in config/machine is in docs/setup.md's table of them and is read by the
# config (as ~/.config/dotfiles/<name>)
check_machine_files() {
  local -a rows=(${(f)"$(table_column docs/setup.md 'Several Macs')"})
  local -A used
  local kind file line p
  while IFS=$'\t' read -r kind file line p; do
    [[ $kind == T && $file != *.md && $p == '~/.config/dotfiles/'* ]] && used[${${p#\~/.config/dotfiles/}%%/*}]=1
  done < $tmp/path.out
  local -a templates=(${${(M)files:#config/machine/*}#config/machine/})
  for file in $templates; do
    (( $rows[(Ie)$file] )) || print -r -- "docs/setup.md: config/machine/$file isn't in the table of this Mac's files"
    (( $+used[$file] )) || print -r -- "config/machine/$file: nothing reads ~/.config/dotfiles/$file"
  done
  note=$(count $#templates template)
}

# full-screen programs: each one the Brewfile marks "TUI:" is named in bold in docs/vim-keys.md, "Config",
# so every new TUI says how it gets vim keys or why it can't
check_tui_keys() {
  local -a tuis=(${${(f)"$(awk -F'"' '/^(brew|cask) "[^"]+" *# TUI:/ { print $2 }' Brewfile)"}##*/})
  local -a named=(${=${(L)"$(awk '/^(---|===)$/ { section = prev } { prev = $0 }
    section == "Config" && /^- \*\*/ { s = $0; sub(/^- \*\*/, "", s); sub(/\*\*.*/, "", s); print s }' docs/vim-keys.md)"//,/ }})
  local t
  for t in $tuis; do
    (( $named[(Ie)$t] )) || print -r -- "Brewfile: $t is a TUI, but docs/vim-keys.md (\"Config\") doesn't say how it gets vim keys"
  done
  note=$(count $#tuis TUI)
}

# nvim's plugins: lua/user/plugins.lua and lazy-lock.json list the same ones, with keys lazy.nvim knows
check_plugins() {
  nvim_results plugins || return
  note+=" plugins"
}

# descs: every key nvim's config binds has a desc, which the keys picker (;?) shows and searches
check_descs() {
  nvim_results descs || return
  note+=" keys"
}

# keymaps: every key nvim's config binds is in a keymaps.lua, the one file to look in for a key
check_nvim_keymaps() {
  nvim_results keymaps || return
  note+=" keys"
}

# nvim's internals: a plugin's modules beyond what it documents are required from one file of nvim's config
check_nvim_internals() {
  nvim_results internals || return
  note+=" internal requires"
}

# mail and Slack views: each mail view a new Mac starts with (config/machine/himalaya-views.lua) names an account
# of config/himalaya/config.toml, once per name, and each Slack view (config/machine/slack-views.lua) is of
# every workspace ('*'), once per name; fails, as such a view can't be opened. Each Mac's own copy is check_mac's
check_mail_views() {
  nvim_results views || return
  note+=" views"
}

# unread means not handled yet: mail opens a message without --seen and binds e / U / s to the one-way marks,
# as Slack does (docs/himalaya.md, "Decisions"); fails, as a slip back would mark mail read nobody acted on
check_unread() {
  nvim_results unread || return
  note+=" mail keys"
}

# nowait: mail's and Slack's list and reader keys act at once: bound nowait, so c doesn't wait for vim-abolish's
# cr (docs/slack.md, "Decisions"); fails, as a key that waits a second reads as broken
check_nowait() {
  nvim_results nowait || return
  note+=" keys"
}

# messages cache: nvim's user/messages/cache.lua makes its directories mode 700 and its files 600 (it holds work
# messages), returns what it was given and drops a corrupt file; tried in a throwaway cache directory
check_messages_cache() {
  nvim_results cache || return
  note+=" cache check"
}

# agent tools: each zsh/functions/*.zsh that defines _agent_<t>_start defines the whole interface of the agent
# layer (zsh/functions/agent.zsh, docs/agent.md): start, model, ask, resume, review, sessions, search, preview
# and hooks, and the file _agent_<t>_hooks prints is in the repo. This one fails: a tool missing a function breaks
# `agent`, agent_resume or agent_review for it when it is chosen, and a hooks file that isn't there leaves the
# layer without its marks and its policy hook ("Fits in one head": a part is used from its edge).
check_agent_tools() {
  local file tool fn hooks
  local -a tools
  for file in zsh/functions/*.zsh; do
    for tool in ${${(M)${(f)"$(grep -hoE '^function _agent_[a-z0-9]+_start\(' $file)"}:#*_start\(}}; do
      tool=${${tool#function _agent_}%_start\(}
      tools+=$tool
      for fn in start model ask resume review sessions search preview hooks; do
        grep -qE "^function _agent_${tool}_$fn\(" $file || print -r -- "$file: _agent_${tool}_$fn isn't defined"
      done
      hooks=$(zsh -fc "source $file 2> /dev/null; _agent_${tool}_hooks" 2> /dev/null)
      [[ -e $hooks ]] || print -r -- "$file: _agent_${tool}_hooks prints '$hooks', which isn't a file of the repo"
    done
  done
  (( $#tools )) || print "no agent tool found"
  note=$(count $#tools tool)
}

# the roles table, config/agent/models.json (docs/agent.md, "Tasks and roles"): each role names a model, or
# null, for every agent tool, and each command's default role is one of the roles (or null). This one fails: a
# role that misses a tool starts that tool on its default model without a word, and a default that names no
# role stops the command ("unknown role")
check_agent_models() {
  local models=config/agent/models.json tool
  local -a tools
  for tool in ${(f)"$(agent_hook_files)"}; do tools+=${tool%% *}; done
  jq -e '.roles | type == "object" and length > 0' $models > /dev/null 2>&1 || { print "$models has no roles"; return }
  # the file on stdin: after --args every word is an argument, not a file
  jq -r '.roles as $r | ($r | to_entries[] | .key as $k | .value as $v | $ARGS.positional[]
      | . as $t | select($v | has($t) | not) | "\($k) has no model for \($t), not even null")
    , (.defaults | to_entries[] | .value as $d | select($d != null and ($r | has($d) | not))
      | "the default role of \(.key), \($d), is no role")
    , ($r[] | to_entries[] | select(.key != "for" and .value != null and (.value | type) != "string")
      | "a model must be a name or null: \(.value)")' --args $tools < $models | sed "s|^|$models: |"
  note="$(jq '.roles | length' $models) roles, $(count $#tools tool)"
}

# agent_hook_files: "<tool> <hooks file>" for each agent tool, the file its _agent_<t>_hooks prints
# (check_agent_tools checks that the functions and the file exist)
agent_hook_files() {
  local file tool
  for file in zsh/functions/*.zsh; do
    for tool in ${${(M)${(f)"$(grep -hoE '^function _agent_[a-z0-9]+_start\(' $file)"}:#*_start\(}}; do
      tool=${${tool#function _agent_}%_start\(}
      print -r -- "$tool $(zsh -fc "source $file 2> /dev/null; _agent_${tool}_hooks" 2> /dev/null)"
    done
  done
}

# the policy hook in every tool's hooks: the file _agent_<t>_hooks names runs policy.sh. This one fails: without
# it that tool deletes for good and runs the commands the policy denies, which "Safe to try" rules out ("One tool
# per job": the hook is shared in config/agent/hooks, each tool only has to wire it)
check_agent_policy_hook() {
  local tool file
  local -i n=0
  while read -r tool file; do
    n+=1
    grep -q 'policy\.sh' -- $file 2> /dev/null ||
      print -r -- "$file: the hooks of $tool don't run policy.sh, so it can delete for good and run denied commands"
  done < <(agent_hook_files)
  note=$(count $n tool)
}

# the policy in every tool's settings: what zsh/bin/agent_policy writes from config/agent/policy.json is what's
# committed in config/claude/settings.json, config/codex/config.toml and config/codex/rules/agent.rules. This one
# fails: a rule edited in one tool's file holds in that tool only, and the next agent_policy run drops it; a
# sandbox_mode in Codex's config makes it ignore the policy's profiles
check_agent_policy() {
  zsh/bin/agent_policy check 2>&1 && note="Claude Code and Codex"
  return 0
}

# the answer in every tool's hooks: the file _agent_<t>_hooks names runs answer.sh at Stop, which hands an
# agent_ask child's answer back, or mentions AGENT_ASK_DIR for a tool that writes the answer itself. This one
# fails: without it agent_ask --tool <t> waits for an answer that never comes (docs/agent.md, "Asking another
# agent")
check_agent_answer() {
  local tool file
  local -i n=0
  while read -r tool file; do
    n+=1
    grep -qE 'answer\.sh|AGENT_ASK_DIR' -- $file 2> /dev/null ||
      print -r -- "$file: the hooks of $tool never run answer.sh, so agent_ask can't get its answers back"
  done < <(agent_hook_files)
  note=$(count $n tool)
}

# the check gate in every tool's hooks: the file _agent_<t>_hooks names runs gate.sh start when a prompt comes
# in and gate.sh stop at Stop (docs/agent.md, "The check gate"). This one warns: without it that tool's turns can
# end with the checks failing, as they could before; a tool without hooks says so in its doc
check_agent_gate() {
  local tool file mode
  local -i n=0
  while read -r tool file; do
    n+=1
    for mode in start stop; do
      grep -qE "gate\.sh $mode\b" -- $file 2> /dev/null ||
        print -r -- "$file: the hooks of $tool never run gate.sh $mode, so its turns can end with the checks failing"
    done
  done < <(agent_hook_files)
  note=$(count $n tool)
}

# the run log in every tool's hooks: the file _agent_<t>_hooks names runs runs.sh start at UserPromptSubmit,
# runs.sh stop at Stop and runs.sh end at SessionEnd (docs/agent.md, "Looking back at runs"). This one warns:
# without it that tool's sessions are missing from agent_resume --runs
check_agent_runs() {
  local tool file pair
  local -i n=0
  while read -r tool file; do
    n+=1
    for pair in UserPromptSubmit:start Stop:stop SessionEnd:end; do
      jq -e --arg e ${pair%%:*} --arg m ${pair#*:} \
        '.hooks[$e][]?.hooks[]? | select(.command | test("runs\\.sh " + $m + "\\b"))' $file > /dev/null 2>&1 ||
        print -r -- "$file: the hooks of $tool never run runs.sh ${pair#*:} at ${pair%%:*}, so agent_resume --runs misses its sessions"
    done
  done < <(agent_hook_files)
  note=$(count $n tool)
}

# the lesson review in every tool's hooks: the file _agent_<t>_hooks names runs review.sh at SessionEnd and
# PreCompact, and review.sh notice at SessionStart (docs/agent.md, "Lessons from a session"). This one warns:
# without it that tool's sessions end without a review, as they did before
check_agent_review() {
  local tool file event
  local -i n=0
  while read -r tool file; do
    n+=1
    for event in SessionEnd PreCompact; do
      jq -e --arg e $event '.hooks[$e][]?.hooks[]? | select(.command | test("review\\.sh$"))' $file > /dev/null 2>&1 ||
        print -r -- "$file: the hooks of $tool never run review.sh at $event, so its lessons are lost with the context"
    done
    jq -e '.hooks.SessionStart[]?.hooks[]? | select(.command | test("review\\.sh notice$"))' $file > /dev/null 2>&1 ||
      print -r -- "$file: the hooks of $tool never run review.sh notice at SessionStart, so waiting lessons go unseen"
  done < <(agent_hook_files)
  note=$(count $n tool)
}

# agent_ask's permissions: Claude Code runs it outside its sandbox (the tmux server starts the child), asks
# before agent_ask_edit and lets plain questions through, and Codex's rules say the same
# (config/codex/rules/agent.rules; `codex execpolicy check` runs when Codex is installed). This one fails:
# without the exclusion agent_ask can't reach tmux, and without the ask rule an agent could start a
# file-changing child unseen
check_agent_ask_rules() {
  local f=config/claude/settings.json out
  local name
  for name in agent_ask agent_ask_edit; do
    jq -e --arg e "$name *" '.sandbox.excludedCommands | index($e)' $f > /dev/null ||
      print -r -- "$f: sandbox.excludedCommands lacks $name *, so it can't reach tmux"
  done
  jq -e '.permissions.ask | index("Bash(agent_ask_edit *)")' $f > /dev/null ||
    print -r -- "$f: permissions.ask lacks Bash(agent_ask_edit *)"
  jq -e '.sandbox.filesystem.denyWrite | index("~/.local/state/agent-ask")' $f > /dev/null ||
    print -r -- "$f: sandbox.filesystem.denyWrite lacks ~/.local/state/agent-ask, so a child could change its state"
  jq -e '.permissions.allow | index("Bash(agent_ask *)")' $f > /dev/null ||
    print -r -- "$f: permissions.allow lacks Bash(agent_ask *)"
  if (( $+commands[codex] )); then
    out=$($commands[codex] execpolicy check --rules config/codex/rules/agent.rules agent_ask --tool claude x 2> /dev/null |
      grep '^{' | jq -r '.decision // empty' 2> /dev/null)
    [[ $out == allow ]] || print -r -- "config/codex/rules/agent.rules: agent_ask --tool claude x is '$out', not allow"
    out=$($commands[codex] execpolicy check --rules config/codex/rules/agent.rules agent_ask_edit --tool claude x 2> /dev/null |
      grep '^{' | jq -r '.decision // empty' 2> /dev/null)
    [[ $out == prompt ]] || print -r -- "config/codex/rules/agent.rules: agent_ask_edit … is '$out', not prompt"
    note="Claude's settings and Codex's rules"
  else
    note="Claude's settings; Codex isn't installed"
  fi
}

# the marks and the pane test in every tool's setup: its hooks file calls tmux-state.sh with idle, working,
# waiting, done and off, so the marks and counts (docs/agent.md, "Noticing an agent that waits") work, and
# tmux.conf's @agent-pane names the tool, so a pane running it counts before its first hook. This one warns: a
# tool that can't fire an event says why in its doc ("To look out for")
check_agent_states() {
  local tool file state pane
  local -i n=0
  pane=$(grep -E "^set -g @agent-pane " config/tmux/tmux.conf)
  while read -r tool file; do
    n+=1
    for state in idle working waiting done off; do
      grep -qE "tmux-state\.sh $state\b" -- $file 2> /dev/null ||
        print -r -- "$file: the hooks of $tool never call tmux-state.sh $state"
    done
    [[ $pane == *$tool* ]] || print -r -- "config/tmux/tmux.conf: @agent-pane doesn't name $tool"
  done < <(agent_hook_files)
  note=$(count $n tool)
}

# tmux's pickers open through config/tmux/popup, as high as their list (docs/tmux.md, "Pickers"): no
# display-popup of a fixed size in tmux.conf, and each picker popup opens prints its lines with --list, which
# popup counts, unless the binding gives popup --rows (a picker whose list grows once open, as infra's levels
# do), with the reason in the comment above it. This one warns: a fixed popup still works, only bigger than it
# needs to be.
check_picker_popups() {
  local line script
  local -i n=0
  grep -n 'display-popup' config/tmux/tmux.conf | sed 's/^/config\/tmux\/tmux.conf:/;s/$/ (open pickers with config\/tmux\/popup)/'
  for line in ${(f)"$(grep -o "tmux/popup -c \"#{client_name}\" [^']*" config/tmux/tmux.conf)"}; do
    n+=1
    [[ $line == *' --rows '* ]] && continue
    script=config/${${${line%% #}##* }#\~/.config/}
    grep -q -- '--list' $script 2> /dev/null || print -r -- "$script: no --list for config/tmux/popup to count"
  done
  note=$(count $n picker)
}

# keys_index: the keys each editor maps, "<editor> <key>", with , for the leader, <C-x> for control keys,
# <Space> and <BS> for the space bar and Backspace:
# nvim's keymap.set and map() calls (Lua), VS Code's vim.*KeyBindings (JSON), IdeaVim's map commands, plus what
# their plugins and settings map on their own (vim-tmux-navigator, surround, commentary)
keys_index() {
  awk '
    {
      s = $0
      while (match(s, /keymap\.set\([ ]*(\{[^}]*\}|\047[^\047]*\047|"[^"]*")[ ]*,[ ]*\047[^\047]+\047/) || match(s, /(^|[^.A-Za-z_])map\([ ]*\047[^\047]+\047/)) {
        m = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        sub(/\047$/, "", m); sub(/.*\047/, "", m)
        print "nvim\t" m
      }
    }
  ' ${(M)text_files:#config/nvim/*.lua}
  jq -r 'to_entries[] | select(.key | test("^vim\\..*KeyBindings")) | .value[] | "vscode\t" + (.before | join(""))' \
    config/vscode/settings.json
  awk '/^[ \t]*[nvxio]?(nore)?map[ \t]/ { k = $2; if (k ~ /^<(silent|expr|buffer)>$/) k = $3; print "ideavim\t" k }' \
    config/ideavim/ideavimrc
  # what plugins and settings map without a line in the config
  grep -q "'christoomey/vim-tmux-navigator'" config/nvim/lua/user/plugins.lua && print -l "nvim\t<C-"{h,j,k,l}">"
  grep -q "'kylechui/nvim-surround'" config/nvim/lua/user/plugins.lua && print -l "nvim\t"{ys,ds,cs,S}
  print -l "nvim\t"{gc,gcc,"]b","[b"} # built into nvim
  [[ $(jq -r '.["vim.surround"]' config/vscode/settings.json) == true ]] && print -l "vscode\t"{ys,ds,cs,S}
  grep -q '^set surround' config/ideavim/ideavimrc && print -l "ideavim\t"{ys,ds,cs,S}
  grep -q '^set commentary' config/ideavim/ideavimrc && print -l "ideavim\t"{gc,gcc}
  return 0
}

# key_spans <text>: sets reply to the keys in the text's code spans, the way the configs write them: C-h as
# <C-h>, C-h/j/k/l as each of the four, Space as <Space>, Backspace as <BS> (in reply rather than printed, so
# no subshell per call)
key_spans() {
  reply=()
  local span k
  local -i i
  # split at the backticks (\x60: a literal one would start a command substitution); the spans are every
  # second part
  local -a parts=("${(@ps:\x60:)1}")
  for (( i = 2; i <= $#parts; i += 2 )); do
    span=$parts[i]
    [[ -n $span && $span != *[[:space:]]* ]] || continue
    case $span in
      (C-?/*) for k in ${(s:/:)${span#C-}}; do reply+="<C-$k>"; done ;;
      (C-?) reply+="<$span>" ;;
      (Space) reply+='<Space>' ;;
      (Backspace) reply+='<BS>' ;;
      (*) reply+=$span ;;
    esac
  done
}

# Codex's status line: each item of tui.status_line in config/codex/config.toml is a name the installed Codex
# binary has, so a release that renames or drops one shows here and not only as a
# warning at Codex's start (docs/codex.md, "Status line"). It warns: Codex leaves an unknown item out and starts
# anyway. A name Codex has but this account can't show (monthly-limit) still passes: only starting Codex shows that
check_codex_status_line() {
  (( $+commands[codex] )) || { print "codex not installed"; return 2 }
  local line=$(grep -o '^status_line = \[[^]]*\]' config/codex/config.toml)
  local -a items=(${(s:,:)${${${line#*\[}%\]}//\"/}// /})
  (( $#items )) || { print -r -- "config/codex/config.toml: no tui.status_line"; return }
  # the names the binary (~280 MB) has, read once by perl: macOS grep takes 12 s for it, perl 0.3 s
  local -a found=(${(f)"$(ITEMS=${(j: :)items} perl -0777 -ne '
    for $i (split / /, $ENV{ITEMS}) { print "$i\n" if index($_, $i) >= 0 }' ${commands[codex]:A})"})
  local item
  for item in $items; do
    (( $found[(Ie)$item] )) ||
      print -r -- "config/codex/config.toml: Codex ${$(command codex --version 2> /dev/null)##* } has no status line item $item"
  done
  note=$(count $#items item)
}

# keys: docs/vim-keys.md's tables match the configs. A ✓ (or a plugin's name) means the editor maps the key,
# – means it doesn't, · that it's the editor's own. Each key VS Code or Android Studio maps is in the doc, so a
# key added to one of them gets documented. The leader is , in all three.
check_keys() {
  local -A mapped documented
  local editor key
  keys_index | sed -E 's/<[Ll]eader>/,/g; s/<[Ss]pace>/<Space>/g; s/<[Bb][Ss]>/<BS>/g' > $tmp/keys.out
  # keys go into subscripts through a variable: written out, [d or ]d would end the subscript
  local k
  while IFS=$'\t' read -r editor key; do k="$editor $key"; mapped[$k]=1; done < $tmp/keys.out
  local -A column_editor=(nvim nvim 'VS Code' vscode 'Android Studio' ideavim)
  local line value span
  local -a cells heads groups values keys reply
  local -i n=0 i g in_table=0
  for line in "${(@f)$(<docs/vim-keys.md)}"; do
    # every key the doc names anywhere
    key_spans $line
    for k in $reply; do documented[$k]=1; done
    if [[ $line != \|* ]]; then
      in_table=0
      continue
    fi
    # the cells, without the empty ones before the first | and after the last
    cells=("${(@s:|:)line}")
    cells=("${(@)${(@)${(@)cells[2,-2]}/#[[:space:]]##/}/%[[:space:]]##/}")
    if (( !in_table )); then
      heads=("${(@)cells}") in_table=1
      continue
    fi
    [[ $line == \|[-:\|\ ]## ]] && continue
    # the key column holds groups of keys separated by " / "; a column has one value, or one per group
    groups=("${(@s: / :)cells[1]}")
    for i in {1..$#heads}; do
      editor=$column_editor[$heads[i]]
      [[ -n $editor ]] || continue
      values=("${(@s: / :)cells[i]}")
      for g in {1..$#groups}; do
        value=$values[g]
        (( $#values == 1 )) && value=$values[1]
        key_spans $groups[g]
        keys=($reply)
        for key in $keys; do
          [[ $key == , ]] && continue # the leader, checked below
          n+=1
          k="$editor $key"
          case $value in
            (·*) ;;
            (–*) (( $+mapped[$k] )) &&
              print -r -- "docs/vim-keys.md: $heads[i] maps $key, but the table says it doesn't" ;;
            (*) (( $+mapped[$k] )) ||
              print -r -- "docs/vim-keys.md: $heads[i] should map $key ($value), but its config doesn't" ;;
          esac
        done
      done
    done
  done
  # IDE keys the doc doesn't mention
  while IFS=$'\t' read -r editor key; do
    [[ $editor == nvim ]] && continue
    k=$key
    (( $+documented[$k] )) || print -r -- "docs/vim-keys.md doesn't mention $key, which $editor maps"
  done < $tmp/keys.out
  # the leader
  grep -q "mapleader = ','" config/nvim/lua/user/keymaps.lua || print "nvim's leader isn't ,"
  [[ $(jq -r '.["vim.leader"]' config/vscode/settings.json) == , ]] || print "VS Code's vim.leader isn't ,"
  grep -q "^let mapleader = ','" config/ideavim/ideavimrc || print "IdeaVim's mapleader isn't ,"
  note=$(count $n key)
}

# keyboard: each layer keeps to its modifier (`docs/design.md`, "How the keyboard is split"): AeroSpace's own
# keys use Option, Ghostty binds no Option and not tmux's C-a or C-h/j/k/l, tmux's prefix-free keys use no
# Option, and nvim maps no Option or Cmd keys, which never reach it
check_keyboard() {
  local line
  local -i n=0
  awk '/^\[/ { main = ($0 == "[mode.main.binding]"); next } main && /^[a-z0-9-]+ *=/ { n++; k = $1; if (k !~ /(^|-)alt-/) print "config/aerospace/aerospace.toml:" NR ": " k " uses no Option (alt)" } END { print "count " n }' \
    config/aerospace/aerospace.toml > $tmp/keyboard.out
  awk '/^keybind *=/ { n++; t = $0; sub(/^keybind *= */, "", t); sub(/=.*/, "", t); gsub(/(global|all|unconsumed|performable):/, "", t)
    if (t ~ /(^|\+)(alt|opt|option)\+/) print "config/ghostty/config:" NR ": " t " uses Option, which AeroSpace owns"
    if (t ~ /^ctrl\+[ahjkl]$/) print "config/ghostty/config:" NR ": " t " is tmux'"'"'s (prefix, panes)" } END { print "count " n }' \
    config/ghostty/config >> $tmp/keyboard.out
  awk '/^[ \t]*bind(-key)?[ \t].*-n[ \t]+M-/ { print "config/tmux/tmux.conf:" NR ": a prefix-free Option key, which AeroSpace takes first" }' \
    config/tmux/tmux.conf >> $tmp/keyboard.out
  grep -nE "keymap\.set\(.*'<[MAD]-" ${(M)text_files:#config/nvim/*.lua} |
    sed -E 's/^([^:]*:[0-9]+):.*/\1: an Option or Cmd key, which nvim never gets/' >> $tmp/keyboard.out
  for line in "${(@f)$(<$tmp/keyboard.out)}"; do
    [[ $line == count\ * ]] && { n+=${line#count }; continue }
    [[ -n $line ]] && print -r -- $line
  done
  note=$(count $n binding)
}

# Ghostty → tmux: each Cmd key Ghostty turns into tmux's prefix and a key (text:\x01…) reaches a binding tmux
# has, its own or one from tmux.conf
check_ghostty_tmux() {
  (( $+commands[tmux] )) || { print "tmux not installed"; return 2 }
  grep -q '^S$' $tmp/tmux.out && { print "Claude Code's sandbox doesn't let tmux start: run it outside"; return 2 }
  local -A prefix
  local kind table key line text code
  local -i n=0
  while IFS=$'\t' read -r kind table key; do
    [[ $kind == K && $table == prefix ]] && prefix[${key#\\}]=1
  done < $tmp/tmux.out
  for line in ${(M)${(f)"$(<config/ghostty/config)"}:#keybind*=text:\\x01*}; do
    text=${line#*=text:\\x01}
    # one character, or \xNN, where 01 to 1a are C-a to C-z
    if [[ $text == \\x(#b)([0-9a-fA-F](#c2)) ]]; then
      code=$(( 16#$match[1] ))
      (( code >= 1 && code <= 26 )) && key="C-${(L)${(#)$(( code + 64 ))}}" || key=${(#)code}
    else
      key=$text
    fi
    n+=1
    (( $+prefix[$key] )) || print -r -- "config/ghostty/config: ${line%%=text*} sends prefix $key, which tmux doesn't bind"
  done
  note=$(count $n key)
}

group "Consistency: the files that describe the same thing agree"
check "the steps setup_dotfiles runs are defined" check_steps_defined
check -w "setup_dotfiles' steps match docs/setup.md" check_setup_steps
check -w "every symlink is in docs/setup.md, and only those" check_symlinks
check -w "docs/setup.md's links diagram is what the setup links" check_links_diagram
check -w "the README links every page in docs/" check_readme
check -w "this Mac's files are documented and read" check_machine_files
check "nvim's plugins are pinned in lazy-lock.json" check_plugins
check -w "every nvim key has a desc, for ;?" check_descs
check -w "every nvim key is bound in a keymaps.lua" check_nvim_keymaps
check -w "a plugin's internals are required from one nvim file" check_nvim_internals
check "every mail and Slack view a new Mac gets can be opened" check_mail_views
check "mail stays unread until e, s or U, as Slack does" check_unread
check "mail's and Slack's keys act at once (nowait)" check_nowait
check "the messages cache keeps its directories private (700) and its files 600" check_messages_cache
check -w "every TUI in the Brewfile has its vim keys in docs/vim-keys.md" check_tui_keys
check "every agent tool has the whole interface" check_agent_tools
check "every role in config/agent/models.json has a model for every agent tool" check_agent_models
check "every agent tool's hooks run the policy hook" check_agent_policy_hook
check "every agent tool's settings are what config/agent/policy.json gives" check_agent_policy
check "every agent tool's hooks hand back agent_ask's answer" check_agent_answer
check -w "every agent tool's hooks run the check gate" check_agent_gate
check -w "every agent tool's hooks run the lesson review" check_agent_review
check -w "every agent tool's hooks log their runs" check_agent_runs
check "agent_ask is outside the sandbox, and agent_ask_edit asks first" check_agent_ask_rules
check -w "every agent tool's hooks set every mark, and tmux knows its pane" check_agent_states
check -w "tmux opens its pickers as high as their list" check_picker_popups
check -w "Codex knows every item of its status line" check_codex_status_line
check "docs/vim-keys.md matches nvim, VS Code and IdeaVim" check_keys
check "each layer keeps to its modifier" check_keyboard
check "Ghostty's Cmd keys reach tmux bindings" check_ghostty_tmux
