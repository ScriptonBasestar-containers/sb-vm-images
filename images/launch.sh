#!/usr/bin/env bash
# Prepare one new instance. Never boot the reusable base disk writable.
set -euo pipefail
umask 077
fail() { echo "$*" >&2; exit 2; }
backend=${1:-}
arch=${2:-}
name=${3:-}
[[ $name =~ ^[a-z][a-z0-9-]{0,30}$ && $name != *- ]] || fail 'Expected an instance name (a-z, 0-9, hyphen)'
case "$arch" in
  arm64) cpu=aarch64; machine=virt ;;
  amd64) cpu=x86_64; machine=pc ;;
  *) fail 'Specify arm64 or amd64' ;;
esac
case "$backend" in
  lima) [[ $# == 3 ]] || fail 'Use lima ARCH NAME' ;;
  qemu|vdi)
    [[ $# == 4 && -f $4 ]] || fail 'Specify a public Ed25519 key file'
    key=$(awk 'NR==1 && $1=="ssh-ed25519" && $2 ~ /^[A-Za-z0-9+\/=]+$/ {k=$1 " " $2}
               END {if (NR!=1 || !k) exit 1; print k}' <"$4") || fail 'Expected one Ed25519 public key'
    printf '%s\n' "$key" | ssh-keygen -lf - >/dev/null
    [[ $backend != vdi || $arch == amd64 ]] || fail 'VDI requires amd64' ;;
  *) fail 'Use qemu, vdi or lima' ;;
esac
cd "$(dirname "$0")"
base="$PWD/out/$arch/ubuntu-26.04-$arch.qcow2"
digest=$(shasum -a 256 <"$base" | cut -d' ' -f1)
[[ $(cat "out/$arch/SHA256SUMS") == "$digest  ${base##*/}" ]] || fail 'Base checksum mismatch'
mkdir -p .work
instance="$PWD/.work/$name"
mkdir "$instance"
cd "$instance"
if [[ $backend == lima ]]; then
  [[ $base != *$'\n'* && $base != *$'\r'* ]] || fail 'Unsupported path'
  # JSON string quoting is also valid YAML.
  location=$(printf '%s' "$base" | sed 's/\\/\\\\/g; s/"/\\"/g')
  cat >lima.yaml <<YAML
vmType: qemu
arch: $cpu
images:
  - location: "$location"
    arch: $cpu
    digest: "sha256:$digest"
mounts: []
containerd:
  system: false
  user: false
YAML
  limactl validate lima.yaml
  exec limactl start --tty=false --name="$name" ./lima.yaml
fi
mkdir seed
printf 'instance-id: %s\nlocal-hostname: %s\n' "$name" "$name" >seed/meta-data
printf '#cloud-config\nssh_pwauth: false\ndisable_root: true\nssh_authorized_keys:\n  - %s\n' "$key" >seed/user-data
if [[ $(uname) == Darwin ]]; then
  hdiutil makehybrid -iso -joliet -default-volume-name cidata -o seed.iso seed
else
  genisoimage -output seed.iso -volid cidata -joliet -rock seed
fi
if [[ $backend == vdi ]]; then
  qemu-img convert -f qcow2 -O vdi "$base" disk.vdi
  printf 'VirtualBox SATA disk and optical medium in %s\n' "$PWD"
  exit 0
fi
port=${PORT:-2222}
[[ $port =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || fail 'Invalid PORT'
qemu-img create -f qcow2 -F qcow2 -b "$base" disk.qcow2
accel=tcg
model=max
native=$(uname -m)
if [[ $native == "$cpu" || ( $native == arm64 && $arch == arm64 ) ]]; then
  if [[ $(uname) == Darwin ]]; then accel=hvf; model=host
  elif [[ -r /dev/kvm && -w /dev/kvm ]]; then accel=kvm; model=host; fi
fi
args=(-machine "$machine,accel=$accel" -cpu "$model" -smp 2 -m 2048 -nographic
  -drive 'if=virtio,format=qcow2,file=disk.qcow2'
  -drive 'if=none,id=seed,readonly=on,media=cdrom,format=raw,file=seed.iso'
  -device virtio-scsi-pci -device 'scsi-cd,drive=seed'
  -netdev "user,id=net0,restrict=on,hostfwd=tcp:127.0.0.1:$port-:22"
  -device 'virtio-net-pci,netdev=net0')
if [[ $arch == arm64 ]]; then
  code=/usr/share/AAVMF/AAVMF_CODE.fd
  vars=/usr/share/AAVMF/AAVMF_VARS.fd
  if [[ $(uname) == Darwin ]]; then
    prefix=$(brew --prefix qemu)
    code=$prefix/share/qemu/edk2-aarch64-code.fd
    vars=$prefix/share/qemu/edk2-arm-vars.fd
  fi
  cp "${ARM_CODE:-$code}" code.fd
  cp "${ARM_VARS:-$vars}" vars.fd
  args+=(-drive 'if=pflash,unit=0,format=raw,readonly=on,file=code.fd'
         -drive 'if=pflash,unit=1,format=raw,file=vars.fd')
fi
exec "qemu-system-$cpu" "${args[@]}"
