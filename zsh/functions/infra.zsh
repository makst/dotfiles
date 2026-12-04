#!/usr/bin/env zsh
# Shell functions for the infrastructure catalog (docs/infra.md). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does.

# setup_infra: links ~/.config/infra, where tmux finds the picker (cmd+i), and, on a Mac whose
# ~/.config/dotfiles/infra.json names Argo CD's cluster, runs config/infra/catalog every 15 minutes with a
# LaunchAgent, so the picker shows what runs now. Elsewhere it only links: the catalog would fail every run.
# launchd starts programs with a bare PATH, so the agent gets Homebrew's and gcloud's (kubectl logs in to GKE
# through gcloud's gke-gcloud-auth-plugin). A rerun reloads the agent only when its plist changed
# (load_launch_agent).
function setup_infra() {
  local label="com.makst.infra-catalog"
  local log="${XDG_STATE_HOME:-$HOME/.local/state}/infra/catalog.log"
  mkdir -p "${log:h}" "$HOME/.config"
  keep_real ~/.config/infra && ln -sfn "$real_script_dir/config/infra" ~/.config/infra || return
  if [[ -z $(jq -r '.argocd.context // empty' ~/.config/dotfiles/infra.json 2> /dev/null) ]]; then
    print -r -- "setup_infra: no argocd.context in ~/.config/dotfiles/infra.json, so no catalog runs (docs/infra.md)"
    return 0
  fi
  load_launch_agent $label "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<plist version=\"1.0\">
<dict>
  <key>Label</key>
  <string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>$real_script_dir/config/infra/catalog</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>$HOMEBREW_PREFIX/bin:$HOMEBREW_PREFIX/share/google-cloud-sdk/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>StartInterval</key>
  <integer>900</integer>
  <key>RunAtLoad</key>
  <true/>
  <key>ProcessType</key>
  <string>Background</string>
  <key>StandardErrorPath</key>
  <string>$log</string>
</dict>
</plist>"
}
