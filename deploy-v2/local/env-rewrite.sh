#!/usr/bin/env bash
# env-rewrite.sh <file> <ts>: reads KEY=VALUE lines on stdin; replaces those keys
# in <file> (appends if absent). Backup <file>.bak-d35-<ts>. Never prints values.
set -euo pipefail
f="$1"; ts="$2"
sudo cp -p "$f" "$f.bak-d35-$ts"
kv=$(mktemp); trap 'rm -f "$kv"' EXIT; cat >"$kv"
sudo awk -v kv="$kv" '
BEGIN { while ((getline l < kv) > 0) { k = substr(l, 1, index(l, "=") - 1); v[k] = l; o[++n] = k } }
{ k = substr($0, 1, index($0, "=") - 1) }
(k in v) { print v[k]; seen[k] = 1; next }
{ print }
END { for (i = 1; i <= n; i++) if (!(o[i] in seen)) print v[o[i]] }' "$f" | sudo tee "$f.new" >/dev/null
sudo chmod 600 "$f.new"; sudo chown --reference="$f" "$f.new"; sudo mv "$f.new" "$f"
echo "$f rewritten (backup $f.bak-d35-$ts)"
