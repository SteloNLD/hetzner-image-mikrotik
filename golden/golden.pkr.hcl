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
  type    = string
  default = "7.21.4"
}

variable "location" {
  type    = string
  default = "fsn1"
}

variable "server_type" {
  type    = string
  default = "cx23"
}

variable "ssh_public_key" {
  type        = string
  description = "Path to the public key baked into the golden image for `admin`."
}

variable "bootstrap_script" {
  type        = string
  description = "Path to a RouterOS script (.rsc) baked into every server booted from the image."
  default     = "../examples/bootstrap.rsc"
}

variable "admin_password" {
  type        = string
  sensitive   = true
  description = "Password set on `admin`. Leave empty to rely on key auth only."
  default     = ""
}

# The hcloud plugin refuses to build over an existing snapshot name, so each build
# is stamped. Terraform selects on labels + most_recent, not name, so the stamp is
# cosmetic — it just keeps the previous golden around as a rollback target.
locals {
  stamp = formatdate("YYYYMMDDhhmm", timestamp())
}

# CHR has no cloud-init/user-data, so config must be applied to a running router and re-snapshotted.
source "hcloud" "golden" {
  token       = var.hcloud_token
  location    = var.location
  server_type = var.server_type
  server_name = "chr-golden-build"

  image_filter {
    with_selector = ["os=routeros", "stage=bare"]
    most_recent   = true
  }

  # The bare snapshot still has a blank admin password, and nothing restricts who
  # can reach this server: it is exposed for the couple of minutes between boot
  # and provision.sh importing the ssh key. Closing that would mean attaching a
  # Hetzner firewall via the plugin's `firewalls` field, which can only reference
  # a firewall that already exists — so it needs a prerequisite step, not a var.
  ssh_username = "admin"
  ssh_password = ""

  snapshot_name = "chr-${var.chr_version}-golden-${local.stamp}"
  snapshot_labels = {
    os          = "routeros"
    stage       = "golden"
    chr_version = var.chr_version
  }
}

build {
  sources = ["source.hcloud.golden"]

  # shell-local, not shell: RouterOS is not POSIX, so config is pushed over ssh, not uploaded and run.
  provisioner "shell-local" {
    environment_vars = [
      "ROUTER_HOST=${build.Host}",
      "SSH_PUBLIC_KEY=${var.ssh_public_key}",
      "BOOTSTRAP_SCRIPT=${path.root}/${var.bootstrap_script}",
      "ADMIN_PASSWORD=${var.admin_password}",
    ]
    script = "${path.root}/provision.sh"
  }
}
