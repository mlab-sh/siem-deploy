#!/bin/sh
# Épingle dans la policy de l'agent (policy.toml de son volume) le SHA-256 de /usr/bin/siem-tool
# de l'image courante (.env : SIEM_AGENT_IMAGE, SIEM_AGENT_VERSION), sans rien changer d'autre.
# À relancer à chaque nouvelle image : l'agent refuse un binaire dont le hash ne correspond pas.
#
# La policy vient normalement de l'enrôlement (relue dans siem.mlab.sh, écrite par l'agent).
# Si le volume n'en a pas encore, elle est prise dans ./policy.toml (install d'avant P3.5),
# sinon dans policy.example.toml. Ne pas lancer avant un premier enrôlement par siem.mlab.sh :
# l'agent garderait cette policy au lieu de celle relue dans siem.
# Usage : scripts/write-policy.sh [--remote] [--from <fichier>]
#   --remote  décommente la section [remote] de policy.example.toml (sans effet sur une policy enrôlée).
#   --from    remplace la policy de l'agent par ce fichier (édité par l'admin), sha256 réépinglé.
set -eu
remote='' from=''
while [ "$#" -gt 0 ]; do
  case "$1" in
    --remote) remote=1 ;;
    --from) from=${2:?--from <fichier>}; shift ;;
    *) sed -n '2,12p' "$0" >&2; exit 2 ;;
  esac
  shift
done
[ -z "$from" ] || from=$(cd "$(dirname "$from")" && pwd)/$(basename "$from")
cd "$(dirname "$0")/.."
src=${from:-policy.example.toml}
[ -n "$from" ] || [ ! -f policy.toml ] || src=policy.toml

# Dans agent-init (même image que l'agent, volume en écriture) : --from, sinon la policy du
# volume si elle existe, sinon $src ; $src arrive sur stdin. Réécrite sur place (même inode) :
# l'agent, qui la monte en lecture seule, voit le changement.
# shellcheck disable=SC2016
docker compose run --rm --no-deps -T --entrypoint sh agent-init -c '
set -eu
f="$MLAB_AGENT_CONFIG_DIR/policy.toml"; tool=/usr/bin/siem-tool
h=$(mlab-agent tools hash "$tool" 2>/dev/null | tr -d "[:space:]")
echo "$h" | grep -Eq "^[0-9a-f]{64}$" || { echo "hash inattendu : $h" >&2; exit 1; }
tmp=$(mktemp)
if [ -z "$3" ] && [ -f "$f" ]; then from="policy.toml du volume"; cat "$f" > "$tmp"; else from="$1"; cat > "$tmp"; fi
uncomment=; [ -z "$2" ] || uncomment="/^# \[remote\]$/,\$s/^# \{0,1\}//"
# Deux passes : la table [tools.X] dont path = siem-tool, puis son sha256 (même si path vient après).
out=$(awk -v p="$tool" -v h="$h" "
  FNR == 1 { pass++ }
  /^\[/ { sec = \$0 }
  pass == 1 && /^path *=/ && index(\$0, \"\\\"\" p \"\\\"\") { want[sec] = 1 }
  pass == 2 { if (want[sec] && /^sha256 *=/) \$0 = \"sha256 = \\\"\" h \"\\\"\"; print }
" "$tmp" "$tmp" | sed -e "$uncomment")
rm -f "$tmp"
printf "%s\n" "$out" | grep -q "^sha256 = \"$h\"" || { echo "aucun tool $tool avec un sha256 dans la policy ($from)" >&2; exit 1; }
printf "%s\n" "$out" > "$f"
echo "policy.toml de l agent écrite depuis $from (siem-tool sha256 $h)"
' sh "$src" "$remote" "$from" < "$src"
