#!/usr/bin/env bash
# Run only on a disposable CI runner. Use a fresh key, overlay and known_hosts.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
arch=${1:?Supply arm64 or amd64}
temp=$(mktemp -d .work/probe.XXXXXXXX)
pid=
# Called by the EXIT trap on success and on failed SSH probes.
# shellcheck disable=SC2329
cleanup() {
  if [[ -n $pid ]]; then
    if kill -0 "$pid" 2>/dev/null; then kill -TERM "$pid" || :; fi
    wait "$pid" || :
  fi
  rm -f "$temp/key" "$temp/key.pub" "$temp/known_hosts"
}
trap cleanup EXIT
ssh-keygen -q -t ed25519 -N '' -C disposable-boot-check -f "$temp/key"
export PORT=2222
bash launch.sh qemu "$arch" first-boot "$temp/key.pub" >"$temp/console.log" 2>&1 &
pid=$!
client=(ssh -F /dev/null -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=4
  -o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=$temp/known_hosts"
  -i "$temp/key" -p "$PORT" ubuntu@127.0.0.1)
for ((i=0; i<120; i++)); do
  if ! kill -0 "$pid" 2>/dev/null; then tail -40 "$temp/console.log"; exit 1; fi
  if "${client[@]}" true 2>/dev/null; then
    "${client[@]}" sh -se <<'GUEST'
      set -eu
      cloud-init status --wait
      test "$(cloud-init query instance_id)" = first-boot
      test "$(cat /usr/local/share/sb-vm-images/base)" = "Ubuntu 26.04 $(dpkg --print-architecture)"
      test "$(wc -l < .ssh/authorized_keys)" -eq 1
      test ! -e /usr/local/sbin/finish-image
      sudo -n shutdown -h +1
GUEST
    wait "$pid"
    pid=
    (cd "out/$arch" && shasum -a 256 -c SHA256SUMS)
    exit 0
  fi
  sleep 3
done
tail -40 "$temp/console.log"
exit 1
