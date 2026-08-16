#!/usr/bin/env bash
# Configures the booted CHR over plain ssh, then it is snapshotted.
set -euo pipefail

: "${ROUTER_HOST:?}"
: "${SSH_PUBLIC_KEY:?}"
: "${BOOTSTRAP_SCRIPT:?}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-}"

SSH_OPTS=(
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR
  # RouterOS offers keyboard-interactive/none auth for a blank password.
  -o PreferredAuthentications=password,keyboard-interactive
  -o PubkeyAuthentication=no
)

ros() { ssh "${SSH_OPTS[@]}" "admin@${ROUTER_HOST}" "$@"; }

echo "==> waiting for RouterOS to accept commands on ${ROUTER_HOST}"
for _ in $(seq 1 60); do
  if ros "/system/resource/print" >/dev/null 2>&1; then break; fi
  sleep 5
done
ros "/system/resource/print" >/dev/null

# Everything below runs over the blank-password login. The ssh key is imported
# LAST: once a user has a key, RouterOS refuses password auth, which would lock
# out every step after it.

if [[ ! -f "${BOOTSTRAP_SCRIPT}" ]]; then
  echo "bootstrap script not found: ${BOOTSTRAP_SCRIPT}" >&2
  exit 1
fi
echo "==> applying ${BOOTSTRAP_SCRIPT}"
scp "${SSH_OPTS[@]}" "${BOOTSTRAP_SCRIPT}" "admin@${ROUTER_HOST}:bootstrap.rsc"
# /import prints "Script Error" but still exits 0, so check its output explicitly.
import_out=$(ros "/import file-name=bootstrap.rsc" 2>&1 || true)
[[ -n "${import_out}" ]] && echo "${import_out}"
if grep -qiE 'error|failure|expected' <<<"${import_out}"; then
  echo "bootstrap.rsc failed to import" >&2
  exit 1
fi
ros "/file/remove [find name=bootstrap.rsc]"

if [[ -n "${ADMIN_PASSWORD}" ]]; then
  echo "==> setting admin password"
  ros "/user/set admin password=\"${ADMIN_PASSWORD}\""
fi

echo "==> importing ssh key for admin (last step; disables password auth)"
scp "${SSH_OPTS[@]}" "${SSH_PUBLIC_KEY}" "admin@${ROUTER_HOST}:bootstrap.pub"
ros "/user/ssh-keys/import public-key-file=bootstrap.pub user=admin"

echo "==> done"
