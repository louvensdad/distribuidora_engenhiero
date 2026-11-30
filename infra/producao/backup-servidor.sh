#!/usr/bin/env bash
# Backup diário da PRODUÇÃO, rodado NO SERVIDOR pelo timer engenheiro-backup (ADR-038): banco do sistema, banco do IdP
# (contas e autenticadores) e documentos/anexos, com manifesto (commit, schema, contagens, hash de cada documento).
# Cifrado com a CHAVE PÚBLICA de backup (GnuPG): o servidor gera e cifra, mas não consegue decifrar — a chave privada
# fica só no cofre/máquina de operação. Guarda 14 dias aqui; a cópia fora do VPS é puxada por copiar-backups.sh.
# uso (servidor): /opt/engenheiro/backup-servidor.sh [destino]   (padrão /var/backups/engenheiro)
set -euo pipefail
R=/opt/engenheiro
DEST=${1:-/var/backups/engenheiro}
export GNUPGHOME=$R/.gnupg-backup
cd "$R"
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT="$DEST/engenheiro-$STAMP"
umask 077
mkdir -p "$OUT.parcial"
dc() { docker compose --env-file .env "$@"; }
VOL=$(docker volume ls -q --filter "label=com.docker.compose.project=engenheiro-prod" | grep '_objetos$')
cifra() { gpg --batch --yes --quiet --trust-model always --recipient backup@canaengenheiro --encrypt \
            --compress-algo zlib -o "$1.gpg" "$1" </dev/null && rm -f "$1"; }

# Consistência: um snapshot por banco; os documentos são imutáveis por chave, copiados DEPOIS do dump.
dc exec -T postgres pg_dump -U postgres -Fc -d engenheiro > "$OUT.parcial/engenheiro.dump"
dc exec -T postgres pg_dump -U postgres -Fc -d keycloak > "$OUT.parcial/keycloak.dump"
docker run --rm -v "$VOL":/dados:ro postgres:18.6-alpine tar -C /dados -cf - . > "$OUT.parcial/objetos.tar"
q() { dc exec -T postgres psql -U postgres -d engenheiro -Atc "$1"; }
python3 -I - "$OUT.parcial/manifesto.json" "$STAMP" "$(grep '^ENGENHEIRO_COMMIT=' .env | cut -d= -f2)" \
  "$(q "SELECT version FROM flyway_schema_history WHERE success AND version IS NOT NULL ORDER BY installed_rank DESC LIMIT 1")" \
  "$(q "SELECT string_agg(t || '=' || n, ',') FROM (SELECT 'organizations' t, count(*) n FROM organizations UNION ALL SELECT 'app_users', count(*) FROM app_users UNION ALL SELECT 'products', count(*) FROM products UNION ALL SELECT 'customers', count(*) FROM customers UNION ALL SELECT 'orders', count(*) FROM orders UNION ALL SELECT 'documents', count(*) FROM documents UNION ALL SELECT 'audit_events', count(*) FROM audit_events UNION ALL SELECT 'journal_entries', count(*) FROM journal_entries) x")" \
  "$(q "SELECT coalesce(string_agg(object_key || '=' || sha256, ',' ORDER BY object_key), '') FROM documents")" <<'PY'
import json, sys
out, stamp, commit, schema, counts, objs = sys.argv[1:]
json.dump({"criado_em_utc": stamp, "commit_em_execucao": commit, "schema_flyway": schema,
           "contagens": dict(kv.split("=") for kv in counts.split(",")),
           "documentos": dict(kv.split("=") for kv in objs.split(",")) if objs else {}}, open(out, "w"), indent=2)
PY
for f in engenheiro.dump keycloak.dump objetos.tar manifesto.json; do cifra "$OUT.parcial/$f"; done
(cd "$OUT.parcial" && sha256sum ./*.gpg > SHA256SUMS)
mv "$OUT.parcial" "$OUT"     # só aparece pronto (a cópia externa nunca leva um backup pela metade)
find "$DEST" -maxdepth 1 -name 'engenheiro-*' -type d -mtime +14 -exec rm -rf {} +
echo "backup $OUT ($(du -sh "$OUT" | cut -f1)) — cifrado com a chave pública de backup"
