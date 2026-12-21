#!/usr/bin/env bash
# Interactive installation from locally licensed media on Apple Silicon.
set -euo pipefail
umask 077
die() { echo "$*" >&2; exit 1; }
[[ $(uname -s)-$(uname -m) == Darwin-arm64 ]] || die 'Requires Apple Silicon macOS'
for tool in qemu-system-aarch64 qemu-img swtpm brew; do
  command -v "$tool" >/dev/null || die "Missing $tool"
done
action=${1:-}
case "$action" in
  install)
    [[ $# == 3 && $2 == /* && -f $2 && $2 != *,* && $3 =~ ^[0-9a-fA-F]{64}$ ]] ||
      die 'Use install /absolute/path/windows-arm64.iso SHA256'
    hash=$(shasum -a 256 <"$2" | cut -d' ' -f1)
    [[ $hash == "$(printf '%s' "$3" | tr A-F a-f)" ]] || die 'ISO checksum mismatch'
    ;;
  start) [[ $# == 1 ]] || die 'Use start with no ISO' ;;
  *) die 'Use install or start' ;;
esac
state="${HOME}/Virtual Machines/sb-windows-arm64"
if [[ $action == install && ! -e $state ]]; then
  firmware=$(brew --prefix qemu)/share/qemu
  mkdir -p "$HOME/Virtual Machines"
  mkdir "$state"
  mkdir "$state/tpm"
  cp "$firmware/edk2-aarch64-code.fd" "$state/code.fd"
  cp "$firmware/edk2-arm-vars.fd" "$state/vars.fd"
  qemu-img create -f qcow2 "$state/windows.qcow2" 80G
fi
cd "$state"
[[ -f windows.qcow2 && -f code.fd && -f vars.fd && -d tpm ]] || die 'Incomplete VM state'
mkdir .active || die 'Check for an active VM before removing a stale lock'
pid=
cleanup() {
  if [[ -n $pid ]]; then
    if kill -0 "$pid" 2>/dev/null; then kill -TERM "$pid" || :; fi
    wait "$pid" || :
  fi
  rmdir .active
}
trap cleanup EXIT
[[ ! -e tpm.sock ]] || die 'Check for an active TPM before clearing a stale socket'
swtpm socket --tpm2 --tpmstate dir=tpm --ctrl 'type=unixio,path=tpm.sock,terminate' &
pid=$!
for ((i=0; i<100; i++)); do
  [[ ! -S tpm.sock ]] || break
  kill -0 "$pid" || die 'TPM failed to start'
  sleep 0.05
done
[[ -S tpm.sock ]] || die 'TPM unavailable'
args=(-machine 'virt,accel=hvf,gic-version=3' -cpu host -smp 4 -m 8192 -nodefaults
  -drive 'if=pflash,unit=0,format=raw,readonly=on,file=code.fd'
  -drive 'if=pflash,unit=1,format=raw,file=vars.fd'
  -drive 'if=none,id=os,format=qcow2,file=windows.qcow2'
  -device 'nvme,drive=os,serial=SB-WIN-ARM64,bootindex=2'
  -device ramfb -device qemu-xhci -device usb-kbd -device usb-tablet
  -chardev 'socket,id=chrtpm,path=tpm.sock'
  -tpmdev 'emulator,id=tpm0,chardev=chrtpm' -device 'tpm-tis-device,tpmdev=tpm0,ppi=off'
  -netdev 'user,id=net0' -device 'usb-net,netdev=net0')
if [[ $action == install ]]; then
  args+=(-drive "if=none,id=install,format=raw,readonly=on,media=cdrom,file=$2"
    -device 'usb-storage,drive=install,bootindex=1')
fi
qemu-system-aarch64 "${args[@]}" -display cocoa
