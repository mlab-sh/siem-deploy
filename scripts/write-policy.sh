#!/bin/sh
# Écrit policy.toml depuis policy.example.toml, avec le SHA-256 de /usr/bin/siem-tool dans l'image.
# Usage : scripts/write-policy.sh [image]   (défaut : siem-agent:dev)
set -eu
cd "$(dirname "$0")/.."
image=${1:-siem-agent:dev}
hash=$(docker run --rm --entrypoint mlab-agent "$image" tools hash /usr/bin/siem-tool | tr -d '[:space:]')
echo "$hash" | grep -Eq '^[0-9a-f]{64}$' || { echo "hash inattendu : '$hash'" >&2; exit 1; }
sed "s/^sha256 = \".*\"/sha256 = \"$hash\"/" policy.example.toml > policy.toml
echo "policy.toml écrit (siem-tool sha256 $hash)"
