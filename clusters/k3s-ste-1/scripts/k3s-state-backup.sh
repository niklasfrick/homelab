#!/usr/bin/env bash
# Back up the k3s server state of k3s-ste-1 (SQLite datastore, token,
# certificates, secrets-encryption config, node password) to S3, encrypted
# with age. Installed as /usr/local/sbin/k3s-state-backup and run by
# k3s-state-backup.timer (runbook P8).
#
# The archive holds the cluster CA keys, the join token and the
# secrets-encryption key, so it is encrypted to an age public key before it
# leaves the node. The matching private key is kept offline (plan, Backups);
# it is never on the node and never in the repo.
#
# Needs `mc` (MinIO client), `age` and /etc/k3s-state-backup.env (root, 0600):
#   S3_ALIAS_URL=https://s3.bal.949x.net:9000
#   S3_ACCESS_KEY=...          # dedicated backup user (plan, Backups)
#   S3_SECRET_KEY=...          # access/secret key must be URL-safe (used in MC_HOST_*)
#   S3_TARGET=k3s-ste-1-state-backup/k3s-ste-1   # bucket/prefix
#   AGE_RECIPIENT=age1...      # public key only
#
# Archive layout (restore: runbook Day 2):
#   server/{db/state.db,token,tls,cred}  -> untar with -C /var/lib/rancher/k3s
#   node/password                        -> /etc/rancher/node/password
set -euo pipefail

# shellcheck disable=SC1091
. /etc/k3s-state-backup.env

: "${S3_ALIAS_URL:?}" "${S3_ACCESS_KEY:?}" "${S3_SECRET_KEY:?}" "${S3_TARGET:?}"
if [[ "${AGE_RECIPIENT:-}" != age1* ]]; then
  echo "AGE_RECIPIENT is not set to an age public key (age1...); refusing to upload an unencrypted backup" >&2
  exit 1
fi

server=/var/lib/rancher/k3s/server
node_password=/etc/rancher/node/password
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
name="k3s-ste-1-state-$stamp.tar.gz.age"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
chmod 0700 "$work"

# Consistent copy of the live SQLite database (no k3s stop needed).
mkdir -p "$work/server/db" "$work/node"
sqlite3 "$server/db/state.db" ".backup '$work/server/db/state.db'"

# Everything else a restore needs. Without the node password the restored
# server rejects its own node (secret k3s-ste-1.node-password.k3s mismatch).
cp -a "$server/token" "$work/server/"
cp -a "$server/tls" "$work/server/"
cp -a "$server/cred" "$work/server/"
cp -a "$node_password" "$work/node/password"

# Encrypt in the pipe: no unencrypted archive is written to disk.
tar -C "$work" -czf - server node | age -r "$AGE_RECIPIENT" -o "$work/$name"
chmod 0600 "$work/$name"

export MC_HOST_backup="https://${S3_ACCESS_KEY}:${S3_SECRET_KEY}@${S3_ALIAS_URL#https://}"
mc cp --quiet "$work/$name" "backup/$S3_TARGET/"
echo "uploaded $name to $S3_TARGET"
