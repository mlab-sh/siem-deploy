#!/bin/sh
# Envoie une ligne syslog en UDP et en TCP sur 127.0.0.1:514, puis attend qu'elles
# arrivent dans siem.events (lues avec siem_reader). Exit non nul sinon.
set -eu
cd "$(dirname "$0")/.."
marker="smoke-$(date +%s)-$$"
line="<14>1 $(date -u +%Y-%m-%dT%H:%M:%SZ) smokehost smoke - - - $marker"

python3 -c '
import socket, sys
line = sys.argv[1].encode()
socket.socket(socket.AF_INET, socket.SOCK_DGRAM).sendto(line, ("127.0.0.1", 514))
t = socket.create_connection(("127.0.0.1", 514)); t.sendall(line + b"\n"); t.close()
' "$line"

q="SELECT count() FROM siem.events WHERE message = '$marker' AND host = 'smokehost' AND source = 'syslog'"
n=0
for _ in $(seq 30); do
  n=$(docker compose exec -T clickhouse sh -c 'clickhouse-client -u siem_reader --password "$(cat /run/secrets/siem_reader_password)" --query "$1"' _ "$q" 2>/dev/null) || n=0
  if [ "$n" -ge 2 ]; then echo "OK : $n lignes '$marker' dans siem.events (UDP + TCP)"; exit 0; fi
  sleep 1
done
echo "ÉCHEC : '$marker' absent de siem.events après 30 s ($n/2 lignes)" >&2
docker compose logs --tail 20 vector >&2
exit 1
