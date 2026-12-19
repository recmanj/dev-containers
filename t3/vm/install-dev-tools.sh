#!/bin/bash
set -euo pipefail

# Run inside the VM as the development user, without sudo.
if [ "$(id -u)" -eq 0 ]; then
    echo 'Run as the development user, without sudo.' >&2
    exit 1
fi
# /etc/t3-host marks a bare-metal machine set up as a T3 host.
if ! systemd-detect-virt --vm --quiet && [ ! -e /etc/t3-host ]; then
    echo 'Run this inside the T3 VM or on a T3 host, not on your workstation.' >&2
    exit 1
fi
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "$HOME"
export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"
mkdir -p "$HOME/.local/bin"
download_dir=$(mktemp -d)
trap 'rm -rf -- "$download_dir"' EXIT

curl --retry 5 --retry-delay 2 -fsSL https://astral.sh/uv/install.sh -o "$download_dir/uv.sh"
UV_INSTALL_DIR="$HOME/.local/bin" UV_NO_MODIFY_PATH=1 sh "$download_dir/uv.sh"
curl --retry 5 --retry-delay 2 -fsSL https://mise.run -o "$download_dir/mise.sh"
# renovate: datasource=github-releases depName=jdx/mise
mise_version=v2026.12.10
MISE_VERSION=$mise_version MISE_INSTALL_PATH="$HOME/.local/bin/mise" sh "$download_dir/mise.sh"
mise use --global node@24

# Other tools are pinned in mise.toml, next to this script. Mise downloads the
# vendors' release files and checks their checksums and, where published,
# signatures. These tools need no cloud credentials: they render, lint and
# validate, and kind runs local clusters on the VM's Docker.
mkdir -p "$HOME/.config/mise/conf.d"
install -m 0644 "$script_dir/mise.toml" "$HOME/.config/mise/conf.d/t3-vm.toml"
mise install
mise reshim

# Python CLIs, each in its own environment.
uv tool install --upgrade ansible-core --with ansible
uv tool install --upgrade ansible-lint
uv tool install --upgrade pre-commit

# Pi, for OpenRouter and other models in T3. Installed like Codex, outside
# mise's Node, so it survives a Node upgrade. --ignore-scripts matches the
# official installer. Credentials and settings stay in ~/.pi/agent.
# renovate: datasource=npm depName=@earendil-works/pi-coding-agent
pi_version=1.10.0
npm install --global --prefix "$HOME/.local" --ignore-scripts "@earendil-works/pi-coding-agent@$pi_version"

# Permission rules for Pi, which otherwise asks about every tool call in T3 or
# about none. The repository is private, so this needs `gh auth login` first;
# without it the step is skipped and can be run again later.
# renovate: datasource=github-tags depName=recmanj/pi-permit
pi_permit_version=v0.1.0
if ! pi install "git:github.com/recmanj/pi-permit@$pi_permit_version"; then
    echo 'pi-permit was not installed. Run gh auth login, then run this script again.' >&2
fi

# Shims select project versions even without interactive shell activation.
# shellcheck disable=SC2016 # Expand HOME and PATH when the shell reads the profile.
path_line='export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"'
for profile in "$HOME/.profile" "$HOME/.bashrc"; do
    if ! grep -Fqx "$path_line" "$profile" 2>/dev/null; then
        printf '\n%s\n' "$path_line" >> "$profile"
    fi
done
# NixOS sets PATH in its own unit, and this one would hide its system tools.
if [ ! -e /etc/NIXOS ]; then
    mkdir -p "$HOME/.config/systemd/user/t3.service.d"
    cat > "$HOME/.config/systemd/user/t3.service.d/dev-tools.conf" <<'EOF'
[Service]
Environment=PATH=%h/.local/bin:%h/.local/share/mise/shims:/usr/local/bin:/usr/bin:/bin
EOF
fi

bash "$script_dir/install-monitoring.sh"

uv --version
mise --version
node --version
npm --version
mise ls --global --current
ansible --version 2>&1 | sed -n 1p
ansible-lint --version 2>&1 | sed -n 1p
pre-commit --version
pi --version
echo 'Tools installed. Reconnect SSH; reload and restart t3.service when ready.'
