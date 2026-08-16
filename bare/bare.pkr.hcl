packer {
  required_plugins {
    hcloud = {
      source  = "github.com/hetznercloud/hcloud"
      version = "~> 1.6"
    }
  }
}

variable "hcloud_token" {
  type      = string
  sensitive = true
  default   = env("HCLOUD_TOKEN")
}

variable "chr_version" {
  type        = string
  description = "RouterOS CHR version to install."
  default     = "7.21.4"
}

variable "location" {
  type    = string
  default = "fsn1"
}

variable "server_type" {
  type        = string
  description = "Server type used for the build only. Not related to what you later boot the image on."
  default     = "cx23"
}

# Hetzner has no image-upload API, so the image is built via rescue + dd + snapshot.
# Output still has CHR's blank admin password, so run ../golden before deploying.
source "hcloud" "bare" {
  token       = var.hcloud_token
  location    = var.location
  server_type = var.server_type
  server_name = "chr-bare-build"

  image  = "debian-12"
  rescue = "linux64"

  ssh_username = "root"

  snapshot_name = "chr-${var.chr_version}-bare"
  snapshot_labels = {
    os          = "routeros"
    stage       = "bare"
    chr_version = var.chr_version
  }
}

build {
  sources = ["source.hcloud.bare"]

  provisioner "shell" {
    inline = [
      "set -eux",
      "apt-get update",
      "apt-get install -y unzip curl",
      "curl -fL https://download.mikrotik.com/routeros/${var.chr_version}/chr-${var.chr_version}.img.zip | funzip | dd of=/dev/sda bs=1M",
      "sync",
    ]
  }
}
