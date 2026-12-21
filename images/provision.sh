#!/bin/sh
# Only executed inside the disposable Packer guest.
set -eu
cloud-init status --wait
test "$(cloud-init query instance_id)" = packer-build
test "$(id -un)" = ubuntu
sudo -n install -d -m 0755 /usr/local/share/sb-vm-images
printf 'Ubuntu 26.04 %s\n' "$(dpkg --print-architecture)" |
    sudo -n tee /usr/local/share/sb-vm-images/base >/dev/null
sudo -n tee /usr/local/sbin/finish-image >/dev/null <<'FINISH'
#!/bin/sh
set -eu
test "$(cloud-init query instance_id)" = packer-build
rm -f /home/ubuntu/.ssh/authorized_keys /root/.ssh/authorized_keys
rm -f /etc/ssh/ssh_host_*key /etc/ssh/ssh_host_*key.pub
cloud-init clean --logs --machine-id --seed
rm -f /usr/local/sbin/finish-image
sync
systemctl poweroff
FINISH
sudo -n chmod 0700 /usr/local/sbin/finish-image
