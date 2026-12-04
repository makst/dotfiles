#!/usr/bin/env zsh
# Shell functions for OAuth logins with ortie (docs/ortie.md). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does.

# setup_ortie: links ortie's shared settings (config/ortie/config.toml) as ~/.config/ortie/config.toml, and this
# Mac's OAuth client (~/.config/dotfiles/ortie.toml, copied from config/machine by setup_machine) as ~/.ortierc,
# which ortie merges on top. The client file stays a commented-out template until you fill it in, and no token
# exists until `ortie auth get` (docs/ortie.md, "Once per Mac"): this step never opens a browser or connects to
# a server.
function setup_ortie() {
  mkdir -p ~/.config/ortie ~/.config/dotfiles || return
  keep_real ~/.config/ortie/config.toml &&
    ln -sfn "$real_script_dir/config/ortie/config.toml" ~/.config/ortie/config.toml || return
  [[ -e ~/.config/dotfiles/ortie.toml ]] ||
    cp "$real_script_dir/config/machine/ortie.toml" ~/.config/dotfiles/ortie.toml || return
  keep_real ~/.ortierc && ln -sfn ~/.config/dotfiles/ortie.toml ~/.ortierc
}
