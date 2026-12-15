# siem-deploy

Côté client du SIEM mlab (siem.mlab.sh), en docker compose :

```
syslog -> Vector -> ClickHouse <- siem-tool <-stdio- mlab-agent <-WSS- relay <- mlab
```

Contrat P0 : `CONTRACT-P0.md` (noms, variables, schéma, ops).

| Fichier | Rôle |
|---|---|
| `docker-compose.yml` | `clickhouse`, `vector`, `agent` (`siem-agent:dev`) |
| `clickhouse/01-schema.sql` | base `siem`, table `siem.events`, profil `siem_reader_profile` |
| `clickhouse/02-users.sh` | users `siem_ingest` (INSERT sur `siem.events`) et `siem_reader` (SELECT sur `siem.*`, `readonly = 1`) |
| `vector/vector.yaml` | syslog UDP + TCP sur 5514 -> `siem.events` |
| `policy.example.toml` | policy de l'agent pour le tool `siem` |
| `scripts/write-policy.sh` | écrit `policy.toml` avec le SHA-256 de `/usr/bin/siem-tool` de l'image |
| `scripts/smoke-test.sh` | envoie une ligne syslog et vérifie qu'elle arrive dans `siem.events` |

## Prérequis

- Docker avec Compose v2.
- L'image `siem-agent:dev` (repo `siem-executor`, elle-même `FROM mlab-agent:dev`). Pas nécessaire pour `clickhouse` + `vector` seuls.
- `python3` et `openssl` sur l'hôte (smoke test, génération des secrets).
- Le port 514 (UDP et TCP) libre sur l'hôte.

## Démarrage

1. Secrets (jamais commités, `secrets/` est ignoré) :

   ```bash
   mkdir -p secrets && for s in clickhouse_admin_password siem_ingest_password siem_reader_password; do test -f secrets/$s || openssl rand -hex 24 > secrets/$s; done
   ```

   Les users sont créés au **premier** démarrage de ClickHouse seulement (volume vide). Changer un secret ensuite ne change pas le mot de passe en base : `docker compose down -v` pour repartir de zéro (efface les données).

2. Variables de l'agent :

   ```bash
   cp .env.example .env
   ```

   puis y mettre `MLAB_SERVER`, `MLAB_ENROLL_CODE` et `MLAB_EXPECT_FINGERPRINT` (voir Enrôlement).

3. Policy, à refaire à chaque nouvelle image `siem-agent:dev` (l'agent refuse un binaire dont le hash ne correspond pas) :

   ```bash
   scripts/write-policy.sh
   ```

   À faire **avant** de lancer `agent` : sinon Docker crée un dossier `policy.toml` à la place du fichier.

4. Lancer :

   ```bash
   docker compose up -d
   ```

   Sans l'image agent : `docker compose up -d clickhouse vector`.

## Enrôlement

Au premier démarrage, sans `agent.toml` dans le volume `agent-data`, l'entrypoint de l'agent lance `mlab-agent enroll` avec `MLAB_SERVER`, `MLAB_ENROLL_CODE` et `MLAB_EXPECT_FINGERPRINT`, puis `mlab-agent run`. Ensuite l'agent redémarre directement en `run` : le code, à usage unique, peut être retiré de `.env`.

En local, `mlab-dev` et le relay tournent sur l'hôte : le conteneur les joint par `host.docker.internal` (`MLAB_SERVER=http://host.docker.internal:8790`). `mlab-dev` donne le code d'enrôlement et l'empreinte de sa clé.

Pour réenrôler : `docker compose down` puis `docker volume rm siem-deploy_agent-data`.

## Smoke test

Avec `clickhouse` et `vector` lancés :

```bash
scripts/smoke-test.sh
```

Il envoie une ligne syslog en UDP et en TCP sur `127.0.0.1:514`, puis attend jusqu'à 30 s qu'elles soient dans `siem.events`, lues avec `siem_reader`. Exit non nul sinon.

De bout en bout, avec l'agent enrôlé et le relay lancé (côté mlab-dev) :

```bash
mlab-dev call --tool siem --op ping
mlab-dev call --tool siem --op count
```

`ping` doit répondre `clickhouse: "ok"`, `count` le nombre de lignes de `siem.events` (`{"count": 1}` après une seule ligne syslog sur une base vide ; le smoke test en envoie 2).

## Notes

- ClickHouse n'est pas publié sur l'hôte. Accès admin : `docker compose exec clickhouse sh -c 'clickhouse-client -u admin --password "$(cat /run/secrets/clickhouse_admin_password)"'`.
- `siem_reader` est en `readonly = 1` : un client ne peut passer aucun setting dans la requête (ex. `?max_result_rows=` sur l'HTTP est refusé).
