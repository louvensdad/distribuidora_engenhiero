#!/usr/bin/env bash
# Tela de login da Distribuidora e "Entrar com Google" (ADR-035, revisto pelo ADR-037).
#
#   infra/keycloak/configurar-login.sh <local|homologacao|producao>
#
# 1) Aplica no realm já existente o tema "engenheiro" (pt-BR) — o JSON do realm só vale na primeira importação.
# 2) Google: lê GOOGLE_CLIENT_ID e GOOGLE_CLIENT_SECRET de ~/.config/engenheiro/google-oidc.env (fora do repositório;
#    nada é impresso). Sem o arquivo, o login com Google fica NÃO CONFIGURADO: o botão não aparece e nada muda.
#    Com ele (ADR-037): o Google NUNCA cria nem vincula conta sozinho — nem pelo e-mail igual. Conta Google sem
#    vínculo é recusada com "Convite necessário". O vínculo só nasce em "Minha conta", com a pessoa já autenticada
#    por usuário e senha (ação idp_link do Keycloak). Depois do Google, o código do autenticador continua pedido.
# 3) Claim "idp" no token (forma de entrada, para o histórico), eventos de login no IdP e papel
#    view-identity-providers no client de serviço (a API mostra "Entrar com Google" só se estiver configurado).
set -euo pipefail
AMB=${1:?uso: configurar-login.sh <local|homologacao|producao>}; shift
if [ $# -gt 0 ]; then
  echo "opção desconhecida: $1 (--email-patrao foi removido: o Google não liga mais conta pelo e-mail, ADR-037)" >&2
  exit 2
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
  producao)
    # Mesmo formato da homologação, com o .env de produção (ver docs/runbooks/LOGIN_GOOGLE.md).
    C=${ENGENHEIRO_PROD_KEYCLOAK:-engenheiro-prod-keycloak-1}; SERVER=http://localhost:8080; ADM_USER=admin-prod
    ENVF=${ENGENHEIRO_PROD_DIR:-$HOME/.config/engenheiro/producao}/.env
    ADM_PASS=$(grep -E '^KC_ADMIN_PASSWORD=' "$ENVF" | cut -d= -f2-)
    PUBLICO="https://$(grep -E '^PROD_DOMINIO_LOGIN=' "$ENVF" | cut -d= -f2-)" ;;
  *) echo "ambiente: local, homologacao ou producao" >&2; exit 2 ;;
esac

GOOGLE_FILE=${ENGENHEIRO_GOOGLE_OIDC:-$HOME/.config/engenheiro/google-oidc.env}
GID=""; GSEC=""
if [ -f "$GOOGLE_FILE" ]; then
  GID=$(grep -E '^GOOGLE_CLIENT_ID=' "$GOOGLE_FILE" | cut -d= -f2- || true)
  GSEC=$(grep -E '^GOOGLE_CLIENT_SECRET=' "$GOOGLE_FILE" | cut -d= -f2- || true)
fi

docker exec -i -e SERVER="$SERVER" -e ADM_USER="$ADM_USER" -e ADM_PASS="$ADM_PASS" -e GID="$GID" -e GSEC="$GSEC" \
  "$C" bash -s <<'EOS'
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

# Conta Google sem vínculo (primeiro acesso pelo Google): SEMPRE recusa — nunca cria usuário, nunca liga pelo
# e-mail. Mensagem "convite necessário" (tema). O vínculo legítimo é feito em Minha conta (idp_link), já autenticado.
if ! $K get authentication/flows $R --fields alias --format csv --noquotes | grep -qx google-sem-vinculo; then
  $K create authentication/flows $R -s alias=google-sem-vinculo -s providerId=basic-flow -s topLevel=true \
     -s builtIn=false -s description="Distribuidora (ADR-037): conta Google sem vínculo é recusada" >/dev/null
  $K create authentication/flows/google-sem-vinculo/executions/execution $R -s provider=deny-access-authenticator >/dev/null
  EX=$($K get authentication/flows/google-sem-vinculo/executions $R --fields id --format csv --noquotes | head -1)
  $K update authentication/flows/google-sem-vinculo/executions $R -b "{\"id\":\"$EX\",\"requirement\":\"REQUIRED\"}" >/dev/null
  $K create "authentication/executions/$EX/config" $R -s alias=google-sem-vinculo-msg \
     -s 'config.denyErrorMessage=googleSemVinculo' >/dev/null
fi
echo "conta Google sem vínculo: recusada (nada é criado nem ligado pelo e-mail)"
# Depois de todo login pelo Google: código do autenticador (2ª etapa, ADR-035).
fluxo google-segundo-fator auth-otp-form

# Forma de entrada no token: nota "identity_provider" da sessão → claim "idp" (só no access token).
if ! $K get client-scopes $R --fields name --format csv --noquotes | grep -qx forma-de-entrada; then
  $K create client-scopes $R -s name=forma-de-entrada -s protocol=openid-connect \
     -s 'attributes={"include.in.token.scope":"false","display.on.consent.screen":"false"}' >/dev/null
  CS=$($K get client-scopes $R --fields id,name --format csv --noquotes | grep ',forma-de-entrada$' | cut -d, -f1)
  $K create "client-scopes/$CS/protocol-mappers/models" $R -s name=idp -s protocol=openid-connect \
     -s protocolMapper=oidc-usersessionmodel-note-mapper \
     -s 'config={"user.session.note":"identity_provider","claim.name":"idp","jsonType.label":"String","access.token.claim":"true","id.token.claim":"false","userinfo.token.claim":"false","introspection.token.claim":"true"}' >/dev/null
fi
CS=$($K get client-scopes $R --fields id,name --format csv --noquotes | grep ',forma-de-entrada$' | cut -d, -f1)
for c in engenheiro-web engenheiro-gestao engenheiro-retirada engenheiro-entregas engenheiro-contabil; do
  CID=$($K get clients $R -q clientId=$c --fields id --format csv --noquotes)
  [ -n "$CID" ] && $K update "clients/$CID/default-client-scopes/$CS" $R >/dev/null 2>&1 || true
done
echo "claim 'idp' (forma de entrada) nos 5 clients"

# Vincular a própria conta Google em Minha conta (ação idp_link) exige o papel account/manage-account-links. Só ele
# — não o manage-account completo — vai para o papel padrão do realm: cada pessoa liga SÓ a própria conta.
$K add-roles $R --rname default-roles-engenheiro --cclientid account --rolename manage-account-links >/dev/null
# Contas importadas com o realm podem não ter o papel padrão: concede direto a cada usuário (idempotente).
for u in $($K get users $R -l 100000 --fields username --format csv --noquotes); do
  case "$u" in service-account-*) continue ;; esac
  $K add-roles $R --uusername "$u" --cclientid account --rolename manage-account-links >/dev/null 2>&1 || true
done
echo "papel padrão: manage-account-links (vincular a própria conta Google)"

# Minha conta → "Trocar e-mail" (ADR-039): ação UPDATE_EMAIL com verificação forçada SÓ nela — o e-mail muda depois
# que a pessoa abre o link enviado ao novo endereço. O verifyEmail do realm fica como está (ligá-lo cobraria
# verificação no login de contas antigas sem e-mail). Sem SMTP configurado o link não sai e o e-mail não muda.
$K update authentication/required-actions/UPDATE_EMAIL $R -s enabled=true >/dev/null
$K update authentication/required-actions/UPDATE_EMAIL/config $R -b '{"config":{"verifyEmail":"true"}}' >/dev/null
echo "troca de e-mail em Minha conta: confirmada por link no novo endereço"

# Páginas de recusa/erro do IdP ("Convite necessário", conta bloqueada) com "Voltar ao aplicativo" no site: endereço
# base do client do site = origem do seu redirect. Nos apps, fechar a aba volta ao app com a mensagem.
WID=$($K get clients $R -q clientId=engenheiro-web --fields id --format csv --noquotes)
if [ -n "$WID" ]; then
  SITE=$($K get "clients/$WID" $R --fields redirectUris --format csv --noquotes | tr ',' '\n' | head -1 \
         | sed 's#/login/oauth2/code/engenheiro##; s#[][" ]##g')
  [ -n "$SITE" ] && $K update "clients/$WID" $R -s baseUrl="$SITE/" && echo "site: 'Voltar ao aplicativo' leva a $SITE/"
fi

# Sem cadastro público; eventos de login/vínculo no IdP (90 dias), sem detalhes de credencial.
$K update realms/engenheiro -s registrationAllowed=false -s eventsEnabled=true -s eventsExpiration=7776000 \
   -s 'enabledEventTypes=["LOGIN","LOGIN_ERROR","LOGOUT","IDENTITY_PROVIDER_LOGIN","IDENTITY_PROVIDER_LOGIN_ERROR","IDENTITY_PROVIDER_FIRST_LOGIN","IDENTITY_PROVIDER_FIRST_LOGIN_ERROR","IDENTITY_PROVIDER_LINK_ACCOUNT","IDENTITY_PROVIDER_LINK_ACCOUNT_ERROR","FEDERATED_IDENTITY_LINK","FEDERATED_IDENTITY_LINK_ERROR","REMOVE_FEDERATED_IDENTITY","CODE_TO_TOKEN_ERROR","REFRESH_TOKEN_ERROR"]'
echo "eventos de login e vínculo ligados no IdP (90 dias)"

# Entrada que dura no aparelho (ADR-042): os 4 apps e o site pedem offline_access. A sessão offline vale até a pessoa sair,
# ser bloqueada, ter as sessões encerradas ou ficar 90 dias sem abrir o app — sem prazo máximo. A API continua
# recusando token de sessão encerrada/bloqueada (login_sessions), então revogar segue valendo na hora.
OA=$($K get client-scopes $R --fields id,name --format csv --noquotes | grep ',offline_access$' | cut -d, -f1)
for c in engenheiro-web engenheiro-gestao engenheiro-retirada engenheiro-entregas engenheiro-contabil; do
  CID=$($K get clients $R -q clientId=$c --fields id --format csv --noquotes)
  [ -n "$CID" ] && [ -n "$OA" ] && $K update "clients/$CID/optional-client-scopes/$OA" $R >/dev/null 2>&1 || true
done
$K update realms/engenheiro -s offlineSessionIdleTimeout=7776000 -s offlineSessionMaxLifespanEnabled=false
$K add-roles $R --rname default-roles-engenheiro --rolename offline_access >/dev/null 2>&1 || true
for u in $($K get users $R -l 100000 --fields username --format csv --noquotes); do
  case "$u" in service-account-*) continue ;; esac
  $K add-roles $R --uusername "$u" --rolename offline_access >/dev/null 2>&1 || true
done
echo "apps e site: entrada salva no aparelho (offline_access; expira só após 90 dias sem uso)"

if $K get clients $R -q clientId=engenheiro-provisioner --fields id --format csv --noquotes | grep -q .; then
  $K add-roles $R --uusername service-account-engenheiro-provisioner --cclientid realm-management \
     --rolename view-identity-providers --rolename view-clients >/dev/null
  echo "client de serviço: papéis view-identity-providers e view-clients (aparelhos conectados em Minha conta)"
fi

# IdP Google já existente (ADR-035): perde o vínculo automático pelo e-mail mesmo sem o arquivo de credenciais.
if $K get identity-provider/instances/google $R >/dev/null 2>&1; then
  $K update identity-provider/instances/google $R -s firstBrokerLoginFlowAlias=google-sem-vinculo -s trustEmail=false
fi

if [ -z "$GID" ] || [ -z "$GSEC" ]; then
  echo "Entrar com Google: NÃO CONFIGURADO (sem ~/.config/engenheiro/google-oidc.env) — botão não aparece"
  exit 0
fi

CFG=(-s alias=google -s providerId=google -s enabled=true -s trustEmail=false -s storeToken=false
     -s linkOnly=false -s firstBrokerLoginFlowAlias=google-sem-vinculo -s postBrokerLoginFlowAlias=google-segundo-fator
     -s displayName=Google -s config.clientId="$GID" -s config.clientSecret="$GSEC" -s config.syncMode=IMPORT
     -s config.defaultScope="openid email profile" -s config.pkceEnabled=true -s config.pkceMethod=S256
     -s config.guiOrder=1 -s config.hideOnLoginPage=false)
if $K get identity-provider/instances/google $R >/dev/null 2>&1; then
  $K update identity-provider/instances/google $R "${CFG[@]}"
else
  $K create identity-provider/instances $R "${CFG[@]}" >/dev/null
fi
# Fluxo antigo do ADR-035 (ligava pelo e-mail): removido quando nada mais o usa.
$K delete "authentication/flows/$($K get authentication/flows $R --fields id,alias --format csv --noquotes | grep ',google-primeiro-acesso$' | cut -d, -f1)" $R >/dev/null 2>&1 || true
echo "Entrar com Google: CONFIGURADO (só conta já vinculada em Minha conta; código do autenticador depois)"
EOS
echo "URI de redirecionamento para cadastrar no Google Cloud: $PUBLICO/realms/engenheiro/broker/google/endpoint"
