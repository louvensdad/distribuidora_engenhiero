#!/usr/bin/env bash
# Implanta um commit na PRODUÇÃO (VPS Hostinger, ADR-038) a partir da máquina de operação, por SSH:
#   1) copia compose, Caddyfile, tema e scripts para /opt/engenheiro e o .env (600) gerado por preparar.sh
#   2) envia as imagens do commit (construir.sh) se o servidor ainda não as tiver
#   3) sobe a pilha; na primeira vez: client de serviço do provisionamento, conta do dono (senha temporária + código
#      do autenticador obrigatórios, gravada só em ~/.config/engenheiro/producao/senha-inicial-patrao) e bootstrap
#   4) aplica tela de login/fluxos (configurar-login.sh producao) e confere por HTTPS público.
# uso: infra/producao/implantar.sh <commit>
# Requisitos: ~/.ssh/engenheiro_vps_ed25519 cadastrada no VPS; infra/producao/preparar.sh <domínio> já rodado.
set -euo pipefail
cd "$(dirname "$0")/../.."
C=$(git rev-parse --short=12 "${1:?commit}")
P=${ENGENHEIRO_PRODUCAO_DIR:-$HOME/.config/engenheiro/producao}
HOST=${ENGENHEIRO_PROD_HOST:-root@179.236.91.37}
R=/opt/engenheiro
SSH=(ssh -i "$HOME/.ssh/engenheiro_vps_ed25519" -o IdentitiesOnly=yes -o ConnectTimeout=15 "$HOST")
set -a; . "$P/servidor.env"; set +a
docker image inspect "engenheiro-api:$C" "engenheiro-site:$C" >/dev/null || { echo "construa antes: infra/operacao/construir.sh $C"; exit 2; }

echo "1/5 arquivos em $R"
"${SSH[@]}" "mkdir -p $R/keycloak $R/aplicativos && chmod 700 $R && chmod 755 $R/aplicativos"
tar -C infra -cf - producao/docker-compose.yml producao/Caddyfile producao/postgres-init.sh keycloak/tema keycloak/configurar-login.sh \
  | "${SSH[@]}" "tar -C /tmp -xf - && cp /tmp/producao/* $R/ && mkdir -p $R/keycloak/tema && rsync -a --delete /tmp/keycloak/tema/ $R/keycloak/tema/ \
                 && cp /tmp/keycloak/configurar-login.sh $R/ && chmod +x $R/configurar-login.sh $R/postgres-init.sh && rm -rf /tmp/producao /tmp/keycloak"
"${SSH[@]}" "umask 077; cat > $R/engenheiro-realm.json && chmod 644 $R/engenheiro-realm.json" < "$P/engenheiro-realm.json"
# O tema é atualizado NO LUGAR (rsync): apagar e recriar a pasta deixaria o Keycloak preso à pasta antiga
# (montagem por inode) e a tela de login cairia no visual padrão — achado na conferência dos APKs de produção.
# .env do servidor = segredos + commit (+ segredo do provisionamento quando já existir). Nada é impresso.
{ grep -v '^ENGENHEIRO_COMMIT=' "$P/servidor.env"; echo "ENGENHEIRO_COMMIT=$C"; } | "${SSH[@]}" "umask 077; cat > $R/.env"

echo "2/5 imagens do commit $C"
for img in "engenheiro-api:$C" "engenheiro-site:$C"; do
  if ! "${SSH[@]}" "docker image inspect $img >/dev/null 2>&1"; then
    docker save "$img" | gzip -1 | "${SSH[@]}" "gunzip | docker load -q" | sed 's/^/  /'
  fi
done

DC="cd $R && docker compose --env-file .env"
kc() { "${SSH[@]}" "cd $R && . ./.env && docker compose exec -T -e ADM=\"\$KC_ADMIN_PASSWORD\" keycloak bash -c '
K=/opt/keycloak/bin/kcadm.sh; \$K config credentials --server http://localhost:8080 --realm master --user admin-prod --password \"\$ADM\" >/dev/null 2>&1
$1'"; }
espera() { for _ in $(seq 1 "$3"); do "${SSH[@]}" "$2" >/dev/null 2>&1 && { echo "  ✓ $1"; return 0; }; sleep 3; done; echo "  ✗ $1"; return 1; }

echo "3/5 pilha"
"${SSH[@]}" "$DC up -d postgres keycloak >/dev/null 2>&1"
espera "Keycloak pronto (administração interna)" "cd $R && . ./.env && docker compose exec -T -e ADM=\"\$KC_ADMIN_PASSWORD\" keycloak bash -c '/opt/keycloak/bin/kcadm.sh config credentials --server http://localhost:8080 --realm master --user admin-prod --password \"\$ADM\"'" 60

# Primeira vez: client de serviço (contas de funcionários, ADR-027) com e-mail opcional no perfil.
if ! grep -q '^ENGENHEIRO_PROVISIONER_CLIENT_SECRET=' "$P/servidor.env"; then
  SECRET=$(kc 'ID=$($K get clients -r engenheiro -q clientId=engenheiro-provisioner --fields id --format csv --noquotes)
if [ -z "$ID" ]; then $K create clients -r engenheiro -s clientId=engenheiro-provisioner -s publicClient=false -s standardFlowEnabled=false -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=true >/dev/null; ID=$($K get clients -r engenheiro -q clientId=engenheiro-provisioner --fields id --format csv --noquotes); fi
$K add-roles -r engenheiro --uusername service-account-engenheiro-provisioner --cclientid realm-management --rolename manage-users --rolename view-users --rolename query-users --rolename view-identity-providers >/dev/null
$K update users/profile -r engenheiro -s unmanagedAttributePolicy=ADMIN_EDIT >/dev/null 2>&1 || true
$K get "clients/$ID/client-secret" -r engenheiro --fields value --format csv --noquotes')
  [[ -n "$SECRET" ]] || { echo "segredo do provisionamento não obtido"; exit 1; }
  printf 'ENGENHEIRO_PROVISIONER_CLIENT_ID=engenheiro-provisioner\nENGENHEIRO_PROVISIONER_CLIENT_SECRET=%s\n' "$SECRET" >> "$P/servidor.env"
  { grep -v '^ENGENHEIRO_COMMIT=' "$P/servidor.env"; echo "ENGENHEIRO_COMMIT=$C"; } | "${SSH[@]}" "umask 077; cat > $R/.env"
  # E-mail opcional no perfil (balconista/motorista sem e-mail não ficam presos no primeiro acesso — F17).
  kc '$K get users/profile -r engenheiro' | python3 -I -c "
import json,sys; d=json.load(sys.stdin); [a.pop('required',None) for a in d['attributes'] if a['name']=='email']; print(json.dumps(d))" \
    | "${SSH[@]}" "cd $R && docker compose exec -T keycloak bash -c 'cat > /tmp/perfil.json'"
  kc '$K update users/profile -r engenheiro -f /tmp/perfil.json && rm -f /tmp/perfil.json'
  echo "  ✓ client de serviço do provisionamento (segredo só nos .env) e e-mail opcional no perfil"
fi

# Primeira vez: conta do dono (senha temporária a trocar + autenticador obrigatório) e bootstrap da empresa.
DONO=$(kc '$K get users -r engenheiro -q username=patrao -q exact=true --fields id --format csv --noquotes' | tr -d '\r')
BOOT=""
if [[ -z "$DONO" ]]; then
  umask 077
  SENHA=$(openssl rand -base64 24 | tr -d '/+=\n' | cut -c1-20)
  printf '%s\n' "$SENHA" > "$P/senha-inicial-patrao"
  kc '$K create users -r engenheiro -s username=patrao -s enabled=true -s firstName=Patrão -s lastName=Engenheiro \
        -s "requiredActions=[\"CONFIGURE_TOTP\",\"UPDATE_PASSWORD\"]" >/dev/null'
  DONO=$(kc '$K get users -r engenheiro -q username=patrao -q exact=true --fields id --format csv --noquotes' | tr -d '\r')
  printf '%s\n' "$SENHA" | "${SSH[@]}" "cd $R && docker compose exec -T keycloak bash -c 'read -r S; K=/opt/keycloak/bin/kcadm.sh
\$K config credentials --server http://localhost:8080 --realm master --user admin-prod --password \"\$KC_BOOTSTRAP_ADMIN_PASSWORD\" >/dev/null 2>&1
\$K set-password -r engenheiro --username patrao --new-password \"\$S\" --temporary'"
  BOOT="ENGENHEIRO_BOOTSTRAP_OWNER_SUBJECT=$DONO"
  echo "  ✓ conta do dono criada (senha temporária em $P/senha-inicial-patrao)"
fi

"${SSH[@]}" "cd $R && $BOOT docker compose --env-file .env up -d >/dev/null 2>&1 || true"
espera "API pronta" "cd $R && docker compose exec -T api wget -qO- http://127.0.0.1:8080/actuator/health/readiness | grep -q UP" 80
if [[ -n "$BOOT" ]]; then
  # Bootstrap feito (empresa, matriz e dono administrador): a variável sai e a API sobe de novo sem ela.
  "${SSH[@]}" "cd $R && docker compose --env-file .env up -d --force-recreate --no-deps api >/dev/null 2>&1"
  espera "API pronta (sem bootstrap)" "cd $R && docker compose exec -T api wget -qO- http://127.0.0.1:8080/actuator/health/readiness | grep -q UP" 80
fi

echo "4/5 tela de login e fluxos (ADR-035/037)"
"${SSH[@]}" "cd $R && ENGENHEIRO_PROD_DIR=$R ENGENHEIRO_GOOGLE_OIDC=$R/google-oidc.env ./configurar-login.sh producao 2>&1 | grep -v '^Created'" | sed 's/^/  /'

echo "5/5 conferência pública (HTTPS)"
espera "site https://$PROD_DOMINIO" "curl -sf https://$PROD_DOMINIO/ | grep -q '<div id=\"root\"'" 40
espera "login https://login.$PROD_DOMINIO" "curl -sf https://login.$PROD_DOMINIO/realms/engenheiro/.well-known/openid-configuration | grep -q '\"issuer\":\"https://login.$PROD_DOMINIO/realms/engenheiro\"'" 20
espera "administração do IdP fechada (404)" "test \$(curl -s -o /dev/null -w %{http_code} https://login.$PROD_DOMINIO/admin/) = 404" 5
espera "sessão do site (BFF)" "curl -sf https://$PROD_DOMINIO/bff/session | grep -q '\"web_login\":\"CONFIGURADO\"'" 10
echo "$C" > "$P/versao-no-ar"
echo "produção no ar: https://$PROD_DOMINIO (commit $C)"
