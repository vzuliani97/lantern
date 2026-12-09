#!/usr/bin/env bash
# Back up /var/lib/lantern to S3: a tarball, its SHA-256 and a manifest, SSE-KMS, under backups/<UTC time>/.
# Writes "BACKUP OK" or "BACKUP FAILED" to the app log; a CloudWatch metric filter alarms on the second.
set -uo pipefail
BUCKET=$(cat /etc/lantern/bucket)
LOG=/var/log/lantern/app.log
ts=$(date -u +%Y%m%dT%H%M%SZ)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
log() { echo "$(date -u +'%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

if tar -C /var/lib -czf "$work/data.tar.gz" lantern &&
   sum=$(sha256sum "$work/data.tar.gz" | cut -d' ' -f1) &&
   printf '{"backup_id":"%s","sha256":"%s","files":%s}\n' "$ts" "$sum" \
     "$(find /var/lib/lantern -type f | wc -l)" > "$work/manifest.json" &&
   aws s3 cp "$work/data.tar.gz" "s3://$BUCKET/backups/$ts/data.tar.gz" --sse aws:kms --only-show-errors &&
   aws s3 cp "$work/manifest.json" "s3://$BUCKET/backups/$ts/manifest.json" --sse aws:kms --only-show-errors; then
  log "BACKUP OK id=$ts sha256=$sum"
else
  log "BACKUP FAILED id=$ts"
  exit 1
fi
