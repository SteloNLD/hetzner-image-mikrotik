# hetzner-image-mikrotik

Build a [MikroTik CHR](https://help.mikrotik.com/docs/spaces/ROS/pages/18350234/Cloud+Hosted+Router+CHR)
image for [Hetzner Cloud](https://www.hetzner.com/cloud/) with your SSH key and
baseline config already in it — so routers come up ready for automation instead
of ready for a blank-password login.

## Why this is harder than it should be

Three facts, none of them obvious until you hit them:

**Hetzner Cloud has no image-upload API.** The only supported way to run a
non-Hetzner OS is to boot the rescue system, `dd` a raw image over the system
disk, and snapshot the result.

**CHR has no cloud-init.** No user-data, no metadata service, no config drive.
MikroTik's [own documentation](https://help.mikrotik.com/docs/spaces/ROS/pages/18350234/Cloud+Hosted+Router+CHR)
lists only hypervisor guest tools (VMware ProcessManager, qemu-guest-agent) as
automation hooks — and Hetzner exposes neither.

**`autorun.scr` is gone.** The old trick of dropping a script into the image's
second partition stopped working in 6.43.10, when that partition was removed.

Together that means configuration **cannot be injected into the image offline**.
It has to be applied to a running router and then captured. Hence two stages.

## How it works

```text
  bare/                              golden/
┌──────────────────────┐         ┌──────────────────────────┐
│ rescue system        │         │ boot the bare snapshot   │
│ dd chr-x.y.z.img     │  ────>  │ ssh in as admin (blank)  │  ────>  image you deploy
│ snapshot             │         │ import key, apply .rsc   │
│                      │         │ snapshot                 │
└──────────────────────┘         └──────────────────────────┘
   stage=bare                        stage=golden
```

Stage 1 produces a working but factory-default CHR: user `admin`, no password.
Do not deploy from it. Stage 2 boots that image once, configures it, and takes
the snapshot you actually use.

The blank-password window exists only on the short-lived stage 2 build server —
but it is a genuinely open window: that server takes a public IP and nothing
restricts it until `provision.sh` imports the ssh key, minutes later. Attaching
a Hetzner firewall (the hcloud plugin's `firewalls` field) would close it, at
the cost of creating that firewall before the build, since the field can only
reference one that already exists.

## Usage

```bash
export HCLOUD_TOKEN=...

packer init bare && packer build bare

packer init golden
# bootstrap_script defaults to ../examples/bootstrap.rsc; an override is resolved
# relative to golden/, not the repo root.
packer build \
  -var ssh_public_key=$HOME/.ssh/chr_bootstrap.pub \
  golden
```

Then select it from Terraform:

```hcl
data "hcloud_image" "chr" {
  with_selector = "os=routeros,stage=golden"
  with_status   = ["available"]
  most_recent   = true
}
```

Snapshots are **project-scoped** — there is no shared image to consume, so this
repo is a build tool you run against your own project rather than a registry.
Set `HCLOUD_TOKEN` for the project the routers will live in.

CI can call the build from another repository:

```yaml
jobs:
  image:
    uses: SteloNLD/hetzner-image-mikrotik/.github/workflows/build.yml@main
    with:
      chr_version: "7.21.4"
    secrets:
      hcloud_token: ${{ secrets.HCLOUD_TOKEN }}
      ssh_public_key: ${{ secrets.CHR_BOOTSTRAP_PUBKEY }}
```

## Variables

| Variable           | Stage  | Default                    | Purpose                                       |
| ------------------ | ------ | -------------------------- | --------------------------------------------- |
| `chr_version`      | both   | `7.21.4`                   | RouterOS version to download                  |
| `location`         | both   | `fsn1`                     | Where the build server runs                   |
| `server_type`      | both   | `cx23`                     | Build server only; unrelated to deployment    |
| `ssh_public_key`   | golden | *required*                 | Imported for `admin` — what automation uses   |
| `bootstrap_script` | golden | `../examples/bootstrap.rsc` | RouterOS script applied before snapshotting   |
| `admin_password`   | golden | `""`                       | Optional; key auth alone if left empty        |

## Licensing

CHR's free licence caps throughput at **1 Mbit/s per interface**, permanently —
it does not expire, it is just slow, and is intended for lab use. P1 (1 Gbit/s)
and P10 (10 Gbit/s) are one-time purchases. The licence is applied to a running
router, not baked into the image; licensing the stage 2 build server would waste
one on a machine that is destroyed minutes later.

## Status

The stage 2 flow drives RouterOS over plain `ssh`/`scp` from
[golden/provision.sh](golden/provision.sh). Two details to confirm on a first
real run, since RouterOS is not a POSIX host and behaves unlike anything Packer
normally targets:

- whether Packer's SSH communicator completes a handshake against RouterOS with
  a blank password, or needs `PreferredAuthentications` tuning,
- whether `scp` to a CHR of your version lands the file where
  `/user/ssh-keys/import` expects it.

If either misbehaves, the fallback is to skip Packer's communicator entirely and
drive the whole of stage 2 from the local script against the server's IP.

## Related

- [SteloNLD/hetzner-platform](https://github.com/SteloNLD/hetzner-platform) — consumes this image
- [SteloNLD/devcontainers](https://github.com/SteloNLD/devcontainers) — the IaC devcontainer used here
