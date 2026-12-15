-- §4 du contrat P0. Exécuté une seule fois, au premier démarrage (volume vide).
CREATE DATABASE IF NOT EXISTS siem;

CREATE TABLE IF NOT EXISTS siem.events
(
    time      DateTime64(3, 'UTC'),
    received  DateTime64(3, 'UTC') DEFAULT now64(3),
    source    LowCardinality(String),   -- 'syslog' en P0
    host      LowCardinality(String),
    class     LowCardinality(String) DEFAULT '',  -- classe OCSF, vide en P0
    severity  UInt8 DEFAULT 0,
    message   String,
    raw       String DEFAULT ''          -- événement d'origine, JSON
)
ENGINE = MergeTree
PARTITION BY toYYYYMMDD(time)
ORDER BY (source, time)
TTL toDateTime(time) + INTERVAL 30 DAY;

CREATE SETTINGS PROFILE IF NOT EXISTS siem_reader_profile
    SETTINGS readonly = 1, max_execution_time = 30, max_result_rows = 100000;
