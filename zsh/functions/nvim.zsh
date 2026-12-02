#!/usr/bin/env zsh
# Shell functions for nvim (config/nvim, docs/nvim.md). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does.

# setup_nvim: links ~/.config/nvim, makes `vim` run nvim, installs the plugin versions in lazy-lock.json and
# the treesitter parsers; fails when nvim's start prints an error.
function setup_nvim() {
  keep_real "$HOME/.config/nvim" && ln -sfn "$real_script_dir/config/nvim" "$HOME/.config/nvim" || return
  mkdir -p "$HOME/bin"
  # `vim` runs nvim, also where aliases don't (git's core.editor = vim)
  keep_real "$HOME/bin/vim" && ln -sfn /opt/homebrew/bin/nvim "$HOME/bin/vim" || return

  # plugins: lazy.nvim bootstraps itself on first start; install the versions pinned in
  # config/nvim/lazy-lock.json (needs network)
  command -v nvim > /dev/null || return 1
  # config/nvim/lua/user/treesitter.lua starts downloading the parsers on every start until they're there;
  # this run waits for them, so that the next one starts with everything installed
  nvim --headless "+Lazy! restore" "+lua require('user.treesitter').wait()" +qa
  # nvim exits 0 even when the config throws; a start with everything installed writes nothing to stderr, so
  # anything there (a Lua error) fails the step and setup_dotfiles lists it
  local errors
  { errors=$(nvim --headless +qa 2>&1 1>&3) } 3>&1
  [[ -z $errors ]] || { print -u2 -r -- $errors; return 1 }
}

# reload_nvim [socket dir]: restarts every open nvim with `:restart`, which saves its session (windows, tabs,
# buffers) and brings it back in a new nvim with the config as it is now. reload_dotfiles runs it after a
# pull that changed config/nvim. It leaves alone and lists one with unsaved changes or that isn't in normal
# mode (typing, a command line, a prompt); nvims without a UI (--headless, embedded) aren't restarted, as
# :restart would leave them without one. It finds them by their server sockets, nvim.<pid>.0 in
# $TMPDIR/nvim.$USER/*/ (the Mac's own temp dir, also from a shell with another TMPDIR); <socket dir> is
# for trying it on other nvims.
function reload_nvim() {
  setopt local_options bare_glob_qual
  local dir=${1:-${"$(getconf DARWIN_USER_TEMP_DIR 2> /dev/null)":-$TMPDIR}/nvim.$USER} sock state file
  local -a restarted left
  # one answer per nvim: whether it has a UI, unsaved changes, its mode, the file it shows
  local check='luaeval("(#vim.api.nvim_list_uis() == 0 and \"headless\" or #vim.tbl_filter(function(b)
    return vim.bo[b].modified end, vim.api.nvim_list_bufs()) > 0 and \"modified\" or vim.api.nvim_get_mode().mode
    ~= \"n\" and \"busy\" or \"ok\") .. \" \" .. vim.fn.fnamemodify(vim.fn.bufname(), \":~\")")'
  for sock in $dir/*/nvim.*.0(N=); do
    state=$(nvim --server $sock --remote-expr $check 2> /dev/null) || continue
    file=${state#* } state=${state%% *}
    case $state in
      ok)
        nvim --server $sock --remote-expr 'luaeval("vim.schedule(function() vim.cmd.restart() end) or 1")' \
          > /dev/null 2>&1 && restarted+=${file:-nvim} ;;
      modified) left+="${file:-nvim}: unsaved changes" ;;
      busy) left+="${file:-nvim}: not in normal mode" ;;
    esac
  done
  (( $#restarted )) && print -P "%F{blue}nvim:%f restarted ${(j:, :)restarted}"
  (( $#left )) && print -P "%F{blue}nvim:%f not restarted, \`reload_nvim\` when they're free:" &&
    print -rl -- "  - "$^left
  return 0
}
