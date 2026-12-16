# siem-deploy

Côté client du SIEM mlab (siem.mlab.sh), en docker compose :

```
syslog -> Vector -> ClickHouse <- siem-tool <-stdio- mlab-agent <-WSS- relay <- mlab
```

Contrat P0 : `CONTRACT-P0.md` (noms, variables, schéma, ops).

| Fichier | Rôle |
|---|---|
| `docker-compose.yml` | `clickhouse`, `vector`, `agent-init`, `agent` (`ghcr.io/mlab-sh/siem-agent`, version dans `.env`) |
| `clickhouse/01-schema.sql` | base `siem`, table `siem.events`, profil `siem_reader_profile` |
| `clickhouse/02-users.sh` | users `siem_ingest` (INSERT sur `siem.events`) et `siem_reader` (SELECT sur `siem.*`, `readonly = 1`) |
| `vector/vector.yaml` | syslog UDP + TCP sur 5514 -> `siem.events` ; base des fichiers poussés par mlab |
| `policy.example.toml` | policy de l'agent hors enrôlement siem (install d'avant P3.5, mlab-dev sans `--policy`), `[remote]` commenté |
| `scripts/init-secrets.sh` | crée les secrets manquants, dossier 700 / fichiers 644 ; `--check` vérifie seulement |
| `scripts/agent-init.sh` | service `agent-init` : vérifie le secret de l'agent, crée `managed/vector/`, enrôle l'agent au premier démarrage |
| `scripts/write-policy.sh` | réépingle le SHA-256 de `/usr/bin/siem-tool` de l'image dans la policy de l'agent (son volume), sans rien changer d'autre |
| `scripts/smoke-test.sh` | envoie une ligne syslog et vérifie qu'elle arrive dans `siem.events` |

## Prérequis

- Docker avec Compose v2.
- L'image `ghcr.io/mlab-sh/siem-agent:<SIEM_AGENT_VERSION>`, publiée par la CI de `siem-executor` (mlab-agent plus `siem-tool`). Vector en a besoin aussi : `agent-init` crée dans le volume de l'agent le dossier `managed/vector/` qu'il monte. En dev, l'image construite en local : `SIEM_AGENT_IMAGE=siem-agent` et `SIEM_AGENT_VERSION=dev` dans `.env` (`docker build --ssh default -t siem-agent:dev .` dans `siem-executor`).
- `python3` et `openssl` sur l'hôte (smoke test, génération des secrets).
- Le port 514 (UDP et TCP) libre sur l'hôte.

## Installation (une commande, depuis siem.mlab.sh)

Dans siem.mlab.sh, « Enrôler un agent », Docker : l'assistant fait relire la policy (tools, opérations, plafond `[remote]`), puis donne la commande à copier, à usage unique :

```bash
# 1. The siem stack (ClickHouse, Vector, agent)
git clone https://github.com/mlab-sh/siem-deploy && cd siem-deploy
cp .env.example .env
sed -i -e 's|^SIEM_AGENT_VERSION=.*|SIEM_AGENT_VERSION=<version>|' \
  -e 's|^MLAB_SERVER=.*|MLAB_SERVER=<serveur>|' \
  -e 's|^MLAB_ENROLL_CODE=.*|MLAB_ENROLL_CODE=<code>|' \
  -e 's|^MLAB_EXPECT_FINGERPRINT=.*|MLAB_EXPECT_FINGERPRINT=<empreinte>|' \
  -e 's|^MLAB_AGENT_LABEL=.*|MLAB_AGENT_LABEL=<nom>|' .env
scripts/init-secrets.sh
# 2. Start: agent-init enrols and writes the policy reviewed in siem, then the agent runs
docker compose up -d
docker compose logs agent-init
```

Au premier `up`, le service `agent-init` (image et uid de l'agent, `scripts/agent-init.sh`) :
1. vérifie que l'agent lit son secret, et crée `managed/vector/` (monté par Vector) ;
2. lance `mlab-agent enroll` : l'agent vérifie l'empreinte de la clé mlab, reçoit la policy relue dans siem, **signée** par cette clé et liée à sa propre clé, épingle le sha256 du `siem-tool` de l'image, et écrit `policy.toml` dans son volume. `docker compose logs agent-init` montre ce qu'il a écrit : tools, opérations, ce que `[remote]` laisse changer à mlab ;
3. s'arrête en erreur, et l'agent ne démarre pas, si l'enrôlement échoue ou s'il n'y a pas de policy.

Puis `agent` démarre (`mlab-agent run`) avec `policy.toml` monté **en lecture seule** : l'agent qui tourne ne peut ni la modifier, ni la remplacer. Elle reste à l'admin de l'hôte (D1) ; rien de distant ne l'écrit. Les `up` suivants ne réenrôlent pas (le code, à usage unique, peut rester dans `.env`).

À savoir :
- Ne pas lancer `scripts/write-policy.sh` avant le premier enrôlement : l'agent garderait cette policy-là au lieu de celle relue dans siem (il n'écrase jamais une policy existante).
- Lire la policy : `docker compose exec agent cat /var/lib/mlab-agent/policy.toml`. La modifier à la main : la copier sur l'hôte (`docker compose cp agent:/var/lib/mlab-agent/policy.toml policy.toml`), l'éditer, puis `scripts/write-policy.sh --from policy.toml` (réécrite sur place, sha256 de siem-tool réépinglé ; l'agent la relit à la requête suivante).
- Réenrôler (nouveau code, nouvelle policy) : `docker compose down`, `docker volume rm <projet>_agent-data`, nouveau code dans `.env`, `docker compose up -d`.
- Install d'avant P3.5 (policy dans `./policy.toml` sur l'hôte, montée par l'ancien compose) : `agent-init` s'arrête avec « pas de policy.toml dans le volume ». Lancer `scripts/write-policy.sh`, qui la copie dans le volume et réépingle siem-tool, puis `docker compose up -d --remove-orphans`.

Détails :
- Secrets (jamais commités, `secrets/` est ignoré). Droits : dossier `secrets/` en **700** (privé sur l'hôte), fichiers en **644**. Compose monte les secrets `file:` en bind mount, avec le propriétaire et les droits de l'hôte ; l'agent tourne en uid 10001 dans son image et ne lit pas un fichier 600 appartenant à l'utilisateur de l'hôte (sous Linux ; Docker Desktop sur macOS masque les uid). `scripts/init-secrets.sh` crée les secrets manquants, garde les existants et remet les droits ; relancer après avoir créé ou copié un secret à la main. Les users ClickHouse sont créés au **premier** démarrage de ClickHouse seulement (volume vide) : changer un secret ensuite ne change pas le mot de passe en base, `docker compose down -v` pour repartir de zéro (efface les données).
- Vraie install : `MLAB_EXPECT_FINGERPRINT` au format de mlab.sh, 8 groupes de 8 hex (`xxxxxxxx-xxxxxxxx-…`).
- En local, `mlab-dev` et le relay tournent sur l'hôte : le conteneur les joint par `host.docker.internal` (`MLAB_SERVER=http://host.docker.internal:8790`, `mlab-dev serve --relay-ws ws://host.docker.internal:8787 --policy <template.toml>`). `mlab-dev` donne le code d'enrôlement et l'empreinte de sa clé.
- Hôte avec une IP publique : pour n'écouter syslog que sur la boucle locale, créer `compose.override.yml` (lu automatiquement par `docker compose`) :

  ```yaml
  services:
    vector:
      ports: !override
        - "127.0.0.1:514:5514/udp"
        - "127.0.0.1:514:5514/tcp"
  ```

## Smoke test

Avec `clickhouse` et `vector` lancés :

```bash
scripts/smoke-test.sh
```

Il vérifie d'abord les secrets (`scripts/init-secrets.sh --check`), puis envoie une ligne syslog en UDP et en TCP sur `127.0.0.1:514`, puis attend jusqu'à 30 s qu'elles soient dans `siem.events`, lues avec `siem_reader`. Exit non nul sinon.

De bout en bout, avec l'agent enrôlé et le relay lancé (côté mlab-dev) :

```bash
mlab-dev call --tool siem --op ping
mlab-dev call --tool siem --op count
```

`ping` doit répondre `clickhouse: "ok"`, `count` le nombre de lignes de `siem.events` (`{"count": 1}` après une seule ligne syslog sur une base vide ; le smoke test en envoie 2).

## Conf distante depuis siem.mlab.sh (P3)

Désactivée par défaut : sans `[remote]` dans `policy.toml`, l'agent refuse toute conf poussée et toute mise à jour (`remote_disabled`). Pour l'ouvrir :

```bash
# Normalement à l'enrôlement : cocher ce que siem pourra changer, à l'étape « plafond » de l'assistant.
# Sur une install sans policy enrôlée, avant le premier up : policy.example.toml avec [remote] ouvert.
scripts/write-policy.sh --remote
docker compose up -d
```

`policy.toml` reste à l'admin : mlab ne l'écrit jamais. `[remote]` est un plafond, et une conf qui le dépasse est refusée en entier. Ce qu'il permet, tel que proposé :

| Section | mlab peut | mlab ne peut pas |
|---|---|---|
| `[remote.tools.siem] keys = []` | rien : aucun réglage du tool `siem` n'est ouvert | changer `clickhouse_url`, `user`, `password_file` (le mot de passe de `siem_reader` partirait ailleurs), ajouter un tool, changer un binaire ou son sha256, élargir `allowed_ops` |
| `[remote.vector] enabled = true` | pousser des fichiers Vector (`.yaml`, `.toml`, `.json`) dans `managed/vector/`, rechargés sans redémarrage : des sources des types autorisés et des transforms `to_siem_*` | déclarer un sink, un secret, l'API ou une table d'enrichissement, interpoler une variable, sortir des montages du conteneur Vector |
| `[remote.update] packages` | voir les paquets autorisés (`update.check`) | mettre à jour en conteneur : `update.apply` répond `update_unavailable` (voir Mise à jour) |

Chaque conf appliquée, refusée ou annulée, et chaque demande de mise à jour, est une ligne de `audit.jsonl` dans le volume de l'agent (`docker compose exec agent tail /var/lib/mlab-agent/audit.jsonl`), et une ligne d'audit côté siem.mlab.sh. L'agent garde la version courante et la précédente de chaque document (`config.rollback`).

### Vector

- Vector tourne en `--watch-config` sur `vector/vector.yaml` plus tous les fichiers de `managed/vector/` (monté en lecture seule, seul ce sous-dossier du volume de l'agent).
- Pour aller dans `siem.events`, un fichier poussé déclare sa source et un transform `remap` ou `filter` nommé `to_siem_*` qui sort les colonnes de `siem.events` (`time`, `source`, `host`, `severity`, `message`, `raw`) : le sink `clickhouse` de `vector.yaml` prend `to_siem_*`. Exemple, un second syslog sur le port 5515 du conteneur (joignable seulement si l'admin le publie dans `compose.override.yml`) :

  ```yaml
  sources:
    mlab_syslog:
      type: syslog
      mode: udp
      address: 0.0.0.0:5515
  transforms:
    to_siem_mlab_syslog:
      type: remap
      inputs: [mlab_syslog]
      source: |
        . = {"time": format_timestamp!(now(), "%Y-%m-%d %H:%M:%S%.3f", timezone: "UTC"),
             "source": "mlab_syslog", "host": to_string(.hostname) ?? "", "severity": 6,
             "message": to_string(.message) ?? "", "raw": encode_json(.)}
  ```

- Fichier refusé par Vector (type inconnu, id en double, YAML faux) : Vector le dit dans ses logs et **continue sur la conf d'avant**. L'agent, lui, ne lit pas le YAML et ne voit pas ce refus : le document compte comme appliqué, sans annulation automatique. Revenir en arrière avec `config.rollback` depuis siem.mlab.sh.
- Si Vector redémarre avec un fichier refusé dans `managed/vector/`, il démarre sur `vector.yaml` seul (syslog continue d'arriver) et le dit dans ses logs ; après correction ou `config.rollback` : `docker compose restart vector`.
- Ce qu'un fichier poussé peut faire (contrat P3, D7) :
  - l'agent le refuse en bloc (`over_ceiling`) s'il déclare une source d'un type hors de `[remote.vector].sources` (défaut : `file`, `syslog`, `journald`), un transform autre que `remap`/`filter` ou mal nommé, une section `sinks`, `secret`, `api` ou `enrichment_tables`, ou une interpolation `${…}`/`$VAR` ;
  - il ne lit que ce qui est monté dans le conteneur Vector (aujourd'hui `vector.yaml`, `managed/vector/` et le secret `siem_ingest_password`). Une source `file` sur des logs de l'hôte demande que l'admin monte leur dossier en `:ro` dans `compose.override.yml` ;
  - il écoute sur un port, joignable seulement si l'admin le publie ;
  - le mot de passe ClickHouse de Vector n'est pas dans son environnement : `vector.yaml` le lit dans `/run/secrets` (backend `directory`), hors de portée de `get_env_var` en VRL ;
  - le conteneur tourne sans capacités (`cap_drop: ALL`, `no-new-privileges`).

## Mise à jour

En conteneur, rien ne se met à jour sur place (`update.apply` répond `update_unavailable`) : la mise à jour est une nouvelle image, `ghcr.io/mlab-sh/siem-agent:<version>`, publiée par la CI de `siem-executor`. siem.mlab.sh affiche la version et ces commandes :

```bash
cd siem-deploy
sed -i 's/^SIEM_AGENT_VERSION=.*/SIEM_AGENT_VERSION=<version>/' .env   # ou éditer .env
docker compose pull agent agent-init
scripts/write-policy.sh          # nouveau sha256 de siem-tool dans la policy de l'agent ; garde le reste
docker compose up -d --remove-orphans
```

Sans `write-policy.sh`, l'agent refuse le nouveau `siem-tool` (sha256 épinglé). Revenir en arrière : remettre l'ancienne version dans `.env` et relancer les mêmes commandes.

## Notes

- ClickHouse n'est pas publié sur l'hôte. Accès admin : `docker compose exec clickhouse sh -c 'clickhouse-client -u admin --password "$(cat /run/secrets/clickhouse_admin_password)"'`.
- `siem_reader` est en `readonly = 1` : un client ne peut passer aucun setting dans la requête (ex. `?max_result_rows=` sur l'HTTP est refusé).
