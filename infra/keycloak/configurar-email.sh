#!/usr/bin/env bash
# E-mail do provedor de login (ADR-039): "Esqueci a senha" e confirmação de novo e-mail usam o SMTP do Keycloak.
#   infra/keycloak/configurar-email.sh <local|homologacao|producao>
# local e homologação: Mailpit do compose (captura, não entrega). Produção (ou homologação com SMTP real): ~/.config/engenheiro/<ambiente>/smtp.env (fora do repositório, 600) com
# SMTP_HOST, SMTP_PORT, SMTP_FROM e, se o provedor exigir, SMTP_USER, SMTP_PASSWORD, SMTP_STARTTLS=true. Sem o arquivo,
# fica NÃO CONFIGURADO: "Esqueci a senha" não aparece e nada é simulado. Nada é impresso.
set -euo pipefail
AMB=${1:?uso: configurar-email.sh <local|homologacao|producao>}
case "$AMB" in
  local) C=engenheiro-local-keycloak-1; SERVER=http://localhost:8180; ADM_USER=""; ADM_PASS=""
         SMTP_HOST=mailpit SMTP_PORT=1025 SMTP_FROM=nao-responda@distribuidora.local SMTP_USER="" SMTP_PASSWORD="" SMTP_STARTTLS=false ;;
  homologacao|producao)
    D=${ENGENHEIRO_AMB_DIR:-$HOME/.config/engenheiro/$AMB}
    if [ "$AMB" = homologacao ]; then C=engenheiro-homolog-keycloak-1; ADM_USER=admin-homolog; else C=engenheiro-prod-keycloak-1; ADM_USER=admin-prod; fi
    SERVER=http://localhost:8080
    ADM_PASS=$(grep -E '^KC_ADMIN_PASSWORD=' "${ENGENHEIRO_ENV_FILE:-$D/.env}" | cut -d= -f2-)
    if [ -f "$D/smtp.env" ]; then set -a; . "$D/smtp.env"; set +a
    elif [ "$AMB" = homologacao ]; then  # Mailpit do compose da homologação: captura, não entrega (sem porta publicada; ler por docker exec)
      SMTP_HOST=mailpit SMTP_PORT=1025 SMTP_FROM=nao-responda@homologacao.invalid SMTP_USER="" SMTP_PASSWORD="" SMTP_STARTTLS=false
    else echo "E-mail do provedor de login: NÃO CONFIGURADO (sem $D/smtp.env)"; exit 0; fi ;;
  *) echo "ambiente: local, homologacao ou producao" >&2; exit 2 ;;
esac
docker exec -i -e SERVER="$SERVER" -e ADM_USER="$ADM_USER" -e ADM_PASS="$ADM_PASS" -e H="$SMTP_HOST" -e P="$SMTP_PORT" \
  -e F="$SMTP_FROM" -e U="${SMTP_USER:-}" -e S="${SMTP_PASSWORD:-}" -e T="${SMTP_STARTTLS:-false}" "$C" bash -s <<'EOS'
set -euo pipefail
K=/opt/keycloak/bin/kcadm.sh
$K config credentials --server "$SERVER" --realm master --user "${ADM_USER:-$KC_BOOTSTRAP_ADMIN_USERNAME}" \
   --password "${ADM_PASS:-$KC_BOOTSTRAP_ADMIN_PASSWORD}" >/dev/null 2>&1
AUTH=false; [ -n "$U" ] && AUTH=true
$K update realms/engenheiro -s resetPasswordAllowed=true \
   -s "smtpServer.host=$H" -s "smtpServer.port=$P" -s "smtpServer.from=$F" -s "smtpServer.fromDisplayName=Distribuidora de Cana Engenheiro" \
   -s "smtpServer.starttls=$T" -s "smtpServer.auth=$AUTH" -s "smtpServer.user=$U" -s "smtpServer.password=$S"
echo "E-mail do provedor de login: CONFIGURADO ($H:$P); 'Esqueci a senha' ligado"
EOS
