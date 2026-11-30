#!/usr/bin/env bash
# Ensaio de restauração de um backup de PRODUÇÃO (ADR-038) nesta máquina, sem tocar no servidor: confere SHA256SUMS,
# decifra com a chave privada (só aqui/cofre) em área temporária, restaura os dois bancos num Postgres descartável e
# compara schema e contagens com o manifesto; confere a conta do dono no banco do IdP e os documentos. Apaga tudo ao fim.
# uso: infra/producao/testar-restauracao.sh [diretório-do-backup]   (padrão: o mais recente copiado)
set -euo pipefail
P=${ENGENHEIRO_PRODUCAO_DIR:-$HOME/.config/engenheiro/producao}
B=${1:-$(ls -d "${ENGENHEIRO_BACKUPS_PRODUCAO:-$HOME/.local/state/engenheiro/backups-producao}"/engenheiro-*/ | tail -1)}
export GNUPGHOME="$P/backup-gpg"
TMP=$(mktemp -d); chmod 700 "$TMP"; C=ensaio-restauracao-$$
trap 'docker rm -f $C >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT
T0=$(date +%s)
(cd "$B" && sha256sum -c --quiet SHA256SUMS) && echo "  ✓ integridade (SHA256SUMS) de $(basename "$B")"
for f in engenheiro.dump keycloak.dump objetos.tar manifesto.json; do gpg --batch --quiet -o "$TMP/$f" -d "$B/$f.gpg"; done
echo "  ✓ decifrado com a chave privada de backup"
docker run -d --name $C --network none -e POSTGRES_PASSWORD=ensaio postgres:18.6-alpine >/dev/null
for _ in $(seq 1 60); do docker exec $C pg_isready -U postgres >/dev/null 2>&1 && break; sleep 1; done; sleep 2
for db in engenheiro keycloak; do
  docker exec $C psql -U postgres -qc "CREATE DATABASE $db" >/dev/null
  docker exec -i $C pg_restore -U postgres -d $db --no-owner --exit-on-error --single-transaction < "$TMP/$db.dump"
done
echo "  ✓ engenheiro e keycloak restaurados num Postgres descartável (sem rede)"
q() { docker exec $C psql -U postgres -d "$1" -Atc "$2"; }
python3 -I - "$TMP/manifesto.json" "$(q engenheiro "SELECT version FROM flyway_schema_history WHERE success AND version IS NOT NULL ORDER BY installed_rank DESC LIMIT 1")" \
  "$(q engenheiro "SELECT string_agg(t || '=' || n, ',') FROM (SELECT 'organizations' t, count(*) n FROM organizations UNION ALL SELECT 'app_users', count(*) FROM app_users UNION ALL SELECT 'products', count(*) FROM products UNION ALL SELECT 'customers', count(*) FROM customers UNION ALL SELECT 'orders', count(*) FROM orders UNION ALL SELECT 'documents', count(*) FROM documents UNION ALL SELECT 'audit_events', count(*) FROM audit_events UNION ALL SELECT 'journal_entries', count(*) FROM journal_entries) x")" <<'PY'
import json, sys
m = json.load(open(sys.argv[1])); schema, counts = sys.argv[2], dict(kv.split("=") for kv in sys.argv[3].split(","))
assert m["schema_flyway"] == schema, f"schema {schema} ≠ manifesto {m['schema_flyway']}"
assert m["contagens"] == counts, f"contagens {counts} ≠ manifesto {m['contagens']}"
print(f"  ✓ schema {schema} e contagens iguais ao manifesto ({', '.join(f'{k}={v}' for k, v in counts.items())})")
PY
[[ $(q keycloak "SELECT count(*) FROM user_entity u JOIN realm r ON r.id=u.realm_id WHERE r.name='engenheiro' AND u.username='patrao'") == 1 ]] \
  && echo "  ✓ conta do dono presente no banco do IdP restaurado"
echo "  ✓ documentos: $(tar -tf "$TMP/objetos.tar" | grep -vc '/$') arquivo(s) no pacote"
echo "ensaio PASS em $(( $(date +%s) - T0 )) s — nada restaurado ficou nesta máquina"
