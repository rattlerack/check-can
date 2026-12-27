#!/usr/bin/env bash
# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# Installs the newest rack from its apt repository, with what its sandbox needs of an Ubuntu machine of GitHub's.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/shared.sh"

title='rack cannot be installed'
[ "$(uname -sm)" = 'Linux x86_64' ] || stop "$title" "rack runs on Linux on x86-64 only, and this machine is $(uname -sm). Use runs-on: ubuntu-24.04"
grep -qm1 '^flags.*\bavx2\b' "${CPUINFO:-/proc/cpuinfo}" ||
  stop "$title" "this machine's processor has no AVX2, which the Rattle toolchain needs. Run the job again: another machine may have it"

keyring=/usr/share/keyrings/rattlerack.gpg
key=$(mktemp)
curl --proto '=https' --tlsv1.2 -fsSL --retry 3 -o "$key" https://release.rattlerack.com/packages/keys/repo-signing-prod.asc ||
  stop "$title" 'release.rattlerack.com does not give the key of its packages. Run the job again'
sudo gpg --batch --yes --dearmor -o "$keyring" "$key"
rm "$key"
echo "deb [arch=amd64 signed-by=$keyring] https://release.rattlerack.com/packages/apt stable main" |
  sudo tee /etc/apt/sources.list.d/rattlerack.list >/dev/null
sudo apt-get update -q && sudo DEBIAN_FRONTEND=noninteractive apt-get install -q -y --no-install-recommends rack ||
  stop "$title" 'apt could not install it: the log says why'

# Whether bubblewrap can make what rack's sandbox is made of: the namespaces, a /proc of their own, and no capability inside.
sandboxed() {
  bwrap --unshare-user --unshare-ipc --unshare-pid --unshare-net --unshare-uts --unshare-cgroup --die-with-parent --cap-drop ALL \
    --ro-bind / / --proc /proc --dev /dev true
}

# Ubuntu lets no program make a user namespace unless an AppArmor profile allows it. Where none does for bubblewrap, this
# allows it to bubblewrap alone.
if ! sandboxed; then
  sudo tee /etc/apparmor.d/check-can-bwrap >/dev/null <<'PROFILE'
abi <abi/4.0>,
include <tunables/global>

profile check-can-bwrap /usr/bin/bwrap flags=(unconfined) {
  userns,
}
PROFILE
  sudo apparmor_parser -r /etc/apparmor.d/check-can-bwrap && sandboxed ||
    stop 'No sandbox' 'bubblewrap cannot make a sandbox on this machine, even with an AppArmor profile that allows it, and rack builds nothing without one. Use runs-on: ubuntu-24.04'
fi

# rack starts each command in a scope of the user's own systemd session.
uid=$(id -u)
export XDG_RUNTIME_DIR=/run/user/$uid
sudo systemctl start "user@$uid.service" && systemctl --user daemon-reload && systemctl --user start dbus.socket ||
  stop 'No systemd session' 'this machine gives its user no systemd session, which rack needs. Use runs-on: ubuntu-24.04, and no container'
echo "XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR" >>"$GITHUB_ENV"
