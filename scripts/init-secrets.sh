#!/bin/sh
# Crée les secrets manquants et fixe leurs droits : dossier secrets/ en 700 (privé sur l'hôte),
# fichiers en 644. Compose monte les secrets `file:` en bind mount, avec le propriétaire et les
# droits de l'hôte : l'agent (uid 10001 dans l'image) ne lit pas un fichier 600 d'un autre uid.
# Les secrets existants sont gardés (ClickHouse ne crée les users qu'au premier démarrage).
#   scripts/init-secrets.sh           crée / corrige
#   scripts/init-secrets.sh --check   vérifie seulement, exit 1 si un secret manque ou est illisible
set -eu
cd "$(dirname "$0")/.."
names="clickhouse_admin_password siem_ingest_password siem_reader_password"

if [ "${1:-}" = --check ]; then
  bad=0
  for s in $names; do
    f=secrets/$s
    if [ ! -s "$f" ]; then
      echo "secret manquant ou vide : $f" >&2; bad=1
    elif [ -z "$(find "$f" -perm -004)" ]; then
      echo "secret illisible par les conteneurs non root : $f doit être en 644" >&2; bad=1
    fi
  done
  [ "$bad" = 0 ] || { echo "-> lancer scripts/init-secrets.sh" >&2; exit 1; }
  exit 0
fi

mkdir -p secrets
chmod 700 secrets
for s in $names; do
  test -s "secrets/$s" || openssl rand -hex 24 > "secrets/$s"
  chmod 644 "secrets/$s"
done
echo "secrets/ prêt (dossier 700, fichiers 644)"
