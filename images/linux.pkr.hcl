packer {
  required_version = ">= 1.16.3, < 2.0.0"
  required_plugins {
    qemu = {
      version = "= 1.1.8"
      source  = "github.com/hashicorp/qemu"
    }
  }
}

variable "arch" {
  type = string
  validation {
    condition     = contains(["arm64", "amd64"], var.arch)
    error_message = "Use arm64 or amd64."
  }
}
variable "accelerator" {
  type = string
  validation {
    condition     = contains(["hvf", "kvm", "tcg"], var.accelerator)
    error_message = "Use hvf, kvm or tcg."
  }
}
variable "key" {
  type = string
}
variable "code" {
  type    = string
  default = ""
}
variable "vars" {
  type    = string
  default = ""
}

locals {
  arm = var.arch == "arm64"
  sums = {
    amd64 = "3deac6366b7ab3a2f0c60e96292362ec707ea245c8a5d3cbdff02f5afaa6f1c0"
    arm64 = "7fd0f52ad740e2ab1b174b3019eded655ed9334a5815098eb0e8c0056b9ee950"
  }
}

source "qemu" "ubuntu" {
  iso_url           = "https://cloud-images.ubuntu.com/releases/26.04/release-20261212/ubuntu-26.04-server-cloudimg-${var.arch}.img"
  iso_checksum      = "sha256:${local.sums[var.arch]}"
  disk_image        = true
  disk_size         = "12G"
  disk_interface    = "virtio"
  format            = "qcow2"
  output_directory  = "out/${var.arch}"
  vm_name           = "ubuntu-26.04-${var.arch}.qcow2"
  qemu_binary       = local.arm ? "qemu-system-aarch64" : "qemu-system-x86_64"
  accelerator       = var.accelerator
  machine_type      = local.arm ? "virt" : "pc"
  cpu_model         = var.accelerator == "tcg" ? "max" : "host"
  cpus              = 2
  memory            = 2048
  headless          = true
  disable_vnc       = true
  net_device        = "virtio-net-pci"
  efi_boot          = local.arm
  efi_firmware_code = var.code
  efi_firmware_vars = var.vars
  efi_drop_efivars  = local.arm
  cdrom_interface   = local.arm ? "virtio-scsi" : "ide"
  cd_label          = "cidata"
  cd_content = {
    "meta-data" = jsonencode({ "instance-id" = "packer-build", "local-hostname" = "image-builder" })
    "user-data" = join("\n", ["#cloud-config", jsonencode({
      ssh_pwauth          = false
      disable_root        = true
      ssh_authorized_keys = [trimspace(file("${var.key}.pub"))]
    }), ""])
  }
  qemuargs = [
    ["-display", "none"],
    ["-vnc", "none"],
    ["-netdev", "user,id=user.0,restrict=on,hostfwd=tcp:127.0.0.1:{{ .SSHHostPort }}-:22"]
  ]
  ssh_host             = "127.0.0.1"
  ssh_username         = "ubuntu"
  ssh_private_key_file = var.key
  ssh_agent_auth       = false
  ssh_timeout          = "12m"
  shutdown_command     = "sudo -n /usr/local/sbin/finish-image"
  shutdown_timeout     = "3m"
}

build {
  sources = ["source.qemu.ubuntu"]
  provisioner "shell" {
    script = "provision.sh"
  }
}
