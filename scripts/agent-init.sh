#!/bin/sh
# Service agent-init (image et uid de l'agent), avant l'agent et Vector :
# 1. vérifie que le secret de siem-tool est lisible par l'agent ;
# 2. crée managed/vector/, que Vector monte depuis le volume de l'agent ;
# 3. enrôle l'agent au premier démarrage (MLAB_ENROLL_CODE...) : la policy relue
#    dans siem.mlab.sh arrive signée dans la réponse et l'agent l'écrit lui-même,
#    sha256 de siem-tool épinglé (CONTRACT-P3 P3.5) ;
# 4. refuse de laisser démarrer l'agent sans policy.toml (l'agent la monte en lecture seule).
set -eu
dir="${MLAB_AGENT_CONFIG_DIR:?}"
test -r /run/secrets/siem_reader_password || {
    echo "siem_reader_password illisible par l'agent (uid $(id -u)) : lancer scripts/init-secrets.sh (fichiers 644)" >&2
    exit 1
}
mkdir -p "$dir/managed/vector"
if [ ! -f "$dir/agent.toml" ]; then
    if [ -z "${MLAB_ENROLL_CODE:-}" ]; then
        echo "agent pas enrôlé : mettre MLAB_SERVER, MLAB_ENROLL_CODE et MLAB_EXPECT_FINGERPRINT (commande donnée par siem.mlab.sh), puis docker compose up -d" >&2
        exit 1
    fi
    mlab-agent enroll --server "${MLAB_SERVER:?}" --code "$MLAB_ENROLL_CODE" \
        --expect-fingerprint "${MLAB_EXPECT_FINGERPRINT:?}" --label "${MLAB_AGENT_LABEL:-siem-deploy}"
fi
if [ ! -f "$dir/policy.toml" ]; then
    echo "pas de policy.toml dans le volume de l'agent (enrôlé sans policy) : lancer scripts/write-policy.sh, puis docker compose up -d" >&2
    exit 1
fi
