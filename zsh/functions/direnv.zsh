#!/usr/bin/env zsh
# Shell functions for direnv, the per-project environment (config/direnv, docs/direnv.md). Sourced by .zshrc
# with the rest of zsh/functions/*.zsh; each function's comment says what it does.

# setup_direnv: links direnv's settings into ~/.config/direnv. Makes no .envrc: those belong to the projects.
function setup_direnv() {
  mkdir -p ~/.config/direnv
  keep_real ~/.config/direnv/direnv.toml &&
    ln -sfn "$real_script_dir/config/direnv/direnv.toml" ~/.config/direnv/direnv.toml
}
