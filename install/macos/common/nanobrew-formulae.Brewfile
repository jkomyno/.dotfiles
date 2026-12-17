# Brewfile-style formula bundle consumed by nanobrew.
# Keep GUI apps and fonts in nanobrew-casks.Brewfile.

# Shells
# https://github.com/fish-shell/fish-shell - friendly interactive shell.
# Lives here instead of mise: a login shell needs a stable path for
# /etc/shells and chsh, which per-version mise installs cannot provide.
brew "fish"

# https://github.com/tsl0922/ttyd - terminal-over-web server that vhs drives
# to record terminal demos. Lives here instead of mise: upstream releases and
# the aqua registry ship no macOS arm64 binaries, only Homebrew has a bottle.
brew "ttyd"

# Networking
# https://tailscale.com - WireGuard-based mesh VPN; provides `tailscale` and `tailscaled`.
# Lives here instead of mise: it needs a root LaunchDaemon (`tailscaled install-system-daemon`),
# not just a versioned CLI, so a per-version mise install cannot manage the daemon.
# install/macos/common/tailscale.sh wires up the daemon and guides `tailscale up`.
brew "tailscale"
