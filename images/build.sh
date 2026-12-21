#!/usr/bin/env bash
# Inputs are public upstream cloud images. Never pass a personal key to Packer.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
action=${1:-validate}
case "$action" in validate|build) ;; *) echo "Use validate or build" >&2; exit 2 ;; esac
case "$(uname -m)" in
  arm64|aarch64) native=arm64 ;;
  x86_64|amd64) native=amd64 ;;
  *) echo "Unsupported CPU" >&2; exit 1 ;;
esac
arch=${2:-$native}
case "$arch" in arm64|amd64) ;; *) echo "Use arm64 or amd64" >&2; exit 2 ;; esac
accel=tcg
if [[ $arch == "$native" ]]; then
  if [[ $(uname) == Darwin ]]; then accel=hvf
  elif [[ -r /dev/kvm && -w /dev/kvm ]]; then accel=kvm; fi
fi
packer=${PACKER:-packer}
if [[ $action == build && -e out/$arch ]]; then
  echo "Existing out/$arch left intact. Move it before building again." >&2
  exit 1
fi
mkdir -p .work
temp=$(mktemp -d .work/packer.XXXXXXXX)
trap 'rm -f "$temp/key" "$temp/key.pub"; rmdir "$temp"' EXIT
ssh-keygen -q -t ed25519 -N '' -C disposable-image-build -f "$temp/key"
params=(-var "arch=$arch" -var "accelerator=$accel" -var "key=$temp/key")
if [[ $arch == arm64 ]]; then
  if [[ $(uname) == Darwin ]]; then
    prefix=$(brew --prefix qemu)
    code=$prefix/share/qemu/edk2-aarch64-code.fd
    vars=$prefix/share/qemu/edk2-arm-vars.fd
  else
    code=/usr/share/AAVMF/AAVMF_CODE.fd
    vars=/usr/share/AAVMF/AAVMF_VARS.fd
  fi
  code=${ARM_CODE:-$code}
  vars=${ARM_VARS:-$vars}
  [[ -r $code && -r $vars ]] || { echo "Supply ARM_CODE and ARM_VARS firmware paths" >&2; exit 1; }
  params+=(-var "code=$code" -var "vars=$vars")
fi
"$packer" init linux.pkr.hcl
"$packer" validate "${params[@]}" linux.pkr.hcl
[[ $action == build ]] || exit 0
"$packer" build -on-error=cleanup "${params[@]}" linux.pkr.hcl
target="out/$arch/ubuntu-26.04-$arch.qcow2"
qemu-img check -f qcow2 "$target"
# Some plugin versions leave the builder's UEFI state next to the disk.
if [[ $arch == arm64 ]]; then rm -f out/arm64/efivars.fd; fi
(cd "out/$arch" && shasum -a 256 "ubuntu-26.04-$arch.qcow2" > SHA256SUMS)
