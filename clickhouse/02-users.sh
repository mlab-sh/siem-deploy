#!/bin/bash
# Users du §4. Les mots de passe viennent des secrets compose, jamais du repo.
# Exécuté (pas sourcé) par l'entrypoint de l'image au premier démarrage, contre le serveur d'init local.
set -euo pipefail
# Littéral SQL : échappe \ et '.
lit() { sed "s/[\\\\']/\\\\&/g" "$1"; }
ingest=$(lit /run/secrets/siem_ingest_password)
reader=$(lit /run/secrets/siem_reader_password)
clickhouse-client --host 127.0.0.1 -u admin --password "$(cat /run/secrets/clickhouse_admin_password)" --multiquery <<SQL
CREATE USER IF NOT EXISTS siem_ingest IDENTIFIED WITH sha256_password BY '$ingest';
GRANT INSERT ON siem.events TO siem_ingest;
CREATE USER IF NOT EXISTS siem_reader IDENTIFIED WITH sha256_password BY '$reader'
    SETTINGS PROFILE 'siem_reader_profile';
GRANT SELECT ON siem.* TO siem_reader;
SQL
