#!/usr/bin/env bash
# Tela de login da Distribuidora e "Entrar com Google" com verificação em 2 etapas (ADR-035).
#
#   infra/keycloak/configurar-login.sh <local|homologacao> [--email-patrao EMAIL]
#
# 1) Aplica no realm já existente o tema "engenheiro" (pt-BR, mesma cara do site/apps) — o JSON do realm só vale na
#    primeira importação.
# 2) Google: lê GOOGLE_CLIENT_ID e GOOGLE_CLIENT_SECRET de ~/.config/engenheiro/google-oidc.env (fora do repositório;
#    nada é impresso). Sem o arquivo, o login com Google fica NÃO CONFIGURADO: o botão não aparece e nada muda.
#    Com ele: o Google só ENTRA numa conta que já existe com o mesmo e-mail (nunca cria usuário) e, depois do Google,
#    sempre pede o código do autenticador (2ª etapa); quem ainda não tem autenticador cadastra na hora.
# 3) --email-patrao: grava o e-mail (conta Google) do patrão no IdP, para o Google achar a conta dele.
set -euo pipefail
AMB=${1:?uso: configurar-login.sh <local|homologacao> [--email-patrao EMAIL]}; shift
EMAIL_PATRAO=""
while [ $# -gt 0 ]; do
  case "$1" in
    --email-patrao) EMAIL_PATRAO=${2:?e-mail}; shift 2 ;;
    *) echo "opção desconhecida: $1" >&2; exit 2 ;;
  esac
done
if [ -n "$EMAIL_PATRAO" ] && ! [[ "$EMAIL_PATRAO" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
  echo "e-mail inválido" >&2; exit 2
fi

case "$AMB" in
  local)
    C=engenheiro-local-keycloak-1; SERVER=http://localhost:8180; ADM_USER=""; ADM_PASS=""
    PUBLICO=http://localhost:8180 ;;
  homologacao)
    C=engenheiro-homolog-keycloak-1; SERVER=http://localhost:8080; ADM_USER=admin-homolog
    ENVF=${ENGENHEIRO_HOMOLOG_DIR:-$HOME/.config/engenheiro/homologacao}/.env
    ADM_PASS=$(grep -E '^KC_ADMIN_PASSWORD=' "$ENVF" | cut -d= -f2-)
    DOM=$(grep -E '^HOMOLOG_DOMINIO=' "$ENVF" | cut -d= -f2-); PORTA=$(grep -E '^HOMOLOG_PORTA=' "$ENVF" | cut -d= -f2-)
    PUBLICO="https://login.$DOM:$PORTA" ;;
  *) echo "ambiente: local ou homologacao" >&2; exit 2 ;;
esac

GOOGLE_FILE=${ENGENHEIRO_GOOGLE_OIDC:-$HOME/.config/engenheiro/google-oidc.env}
GID=""; GSEC=""
if [ -f "$GOOGLE_FILE" ]; then
  GID=$(grep -E '^GOOGLE_CLIENT_ID=' "$GOOGLE_FILE" | cut -d= -f2- || true)
  GSEC=$(grep -E '^GOOGLE_CLIENT_SECRET=' "$GOOGLE_FILE" | cut -d= -f2- || true)
fi

docker exec -i -e SERVER="$SERVER" -e ADM_USER="$ADM_USER" -e ADM_PASS="$ADM_PASS" -e GID="$GID" -e GSEC="$GSEC" \
  -e EMAIL_PATRAO="$EMAIL_PATRAO" "$C" bash -s <<'EOS'
set -euo pipefail
K=/opt/keycloak/bin/kcadm.sh
R="-r engenheiro"
$K config credentials --server "$SERVER" --realm master --user "${ADM_USER:-$KC_BOOTSTRAP_ADMIN_USERNAME}" \
   --password "${ADM_PASS:-$KC_BOOTSTRAP_ADMIN_PASSWORD}" >/dev/null 2>&1

$K update realms/engenheiro -s loginTheme=engenheiro -s internationalizationEnabled=true \
   -s 'supportedLocales=["pt-BR"]' -s defaultLocale=pt-BR
echo "tema de login 'engenheiro' (pt-BR) aplicado"

# Fluxo novo só se ainda não existir; cada passo obrigatório.
fluxo() {  # alias, provedores...
  local alias=$1; shift
  if ! $K get authentication/flows $R --fields alias --format csv --noquotes | grep -qx "$alias"; then
    $K create authentication/flows $R -s alias="$alias" -s providerId=basic-flow -s topLevel=true -s builtIn=false \
       -s description="Distribuidora (ADR-035)" >/dev/null 2>&1
    for p in "$@"; do
      $K create "authentication/flows/$alias/executions/execution" $R -s provider="$p" >/dev/null 2>&1
    done
  fi
  for id in $($K get "authentication/flows/$alias/executions" $R --fields id --format csv --noquotes); do
    $K update "authentication/flows/$alias/executions" $R -b "{\"id\":\"$id\",\"requirement\":\"REQUIRED\"}" >/dev/null
  done
}

# Primeiro acesso pelo Google: só liga a uma conta existente com o mesmo e-mail (o Google confirma o e-mail);
# sem conta, recusa. Nunca cria usuário nem pede revisão de perfil.
fluxo google-primeiro-acesso idp-detect-existing-broker-user idp-auto-link
# Depois de todo login pelo Google: código do autenticador (2ª etapa).
fluxo google-segundo-fator auth-otp-form

if [ -n "$EMAIL_PATRAO" ]; then
  UIDP=$($K get users $R -q username=patrao -q exact=true --fields id --format csv --noquotes)
  $K update "users/$UIDP" $R -s email="$EMAIL_PATRAO" -s emailVerified=true
  echo "e-mail do patrão gravado no provedor de identidade"
fi

if [ -z "$GID" ] || [ -z "$GSEC" ]; then
  echo "Entrar com Google: NÃO CONFIGURADO (sem ~/.config/engenheiro/google-oidc.env) — botão não aparece"
  exit 0
fi

CFG=(-s alias=google -s providerId=google -s enabled=true -s trustEmail=true -s storeToken=false
     -s firstBrokerLoginFlowAlias=google-primeiro-acesso -s postBrokerLoginFlowAlias=google-segundo-fator
     -s displayName=Google -s config.clientId="$GID" -s config.clientSecret="$GSEC" -s config.syncMode=IMPORT
     -s config.defaultScope="openid email profile" -s config.guiOrder=1 -s config.hideOnLoginPage=false)
if $K get identity-provider/instances/google $R >/dev/null 2>&1; then
  $K update identity-provider/instances/google $R "${CFG[@]}"
else
  $K create identity-provider/instances $R "${CFG[@]}" >/dev/null
fi
echo "Entrar com Google: CONFIGURADO (liga só a conta existente pelo e-mail; código do autenticador sempre)"
EOS
echo "URI de redirecionamento para cadastrar no Google Cloud: $PUBLICO/realms/engenheiro/broker/google/endpoint"
