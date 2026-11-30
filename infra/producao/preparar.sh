#!/usr/bin/env bash
# Prepara a PRODUÇÃO na máquina de operação (ADR-038): gera FORA do repositório, em ~/.config/engenheiro/producao/,
# os segredos do servidor (servidor.env, 600) e o realm de produção (sem os usuários fictícios; URLs HTTPS do domínio;
# segredo próprio do site). Idempotente: nunca sobrescreve segredos existentes. Nada é impresso.
# uso: infra/producao/preparar.sh <domínio>      ex.: infra/producao/preparar.sh canaengenheiro.digital
set -euo pipefail
cd "$(dirname "$0")/../.."
DOM=${1:?domínio de produção}
P=${ENGENHEIRO_PRODUCAO_DIR:-$HOME/.config/engenheiro/producao}
mkdir -p "$P" && chmod 700 "$P"
gera() { openssl rand -base64 48 | tr -d '/+=\n' | cut -c1-40; }
if [[ ! -f "$P/servidor.env" ]]; then
  umask 077
  cat > "$P/servidor.env" <<EOT
# Gerado por infra/producao/preparar.sh — segredos de PRODUÇÃO. Cópia no servidor: /opt/engenheiro/.env (600).
# Guarde esta cópia no cofre da empresa (é a recuperação se o servidor for perdido).
PROD_DOMINIO=$DOM
PROD_DOMINIO_LOGIN=login.$DOM
POSTGRES_PASSWORD=$(gera)
ENGENHEIRO_DB_PASSWORD=$(gera)
KC_DB_PASSWORD=$(gera)
KC_ADMIN_PASSWORD=$(gera)
ENGENHEIRO_WEB_CLIENT_SECRET=$(gera)
ENGENHEIRO_LOG_PEPPER=$(gera)$(gera)
EOT
fi
set -a; . "$P/servidor.env"; set +a
python3 -I - "$P/engenheiro-realm.json" <<PY
import json, os, sys
r = json.load(open("infra/local/keycloak/engenheiro-realm.json"))
site = "https://" + os.environ["PROD_DOMINIO"]
r["sslRequired"] = "external"
for c in r["clients"]:
    if c["clientId"] == "engenheiro-web":
        c["redirectUris"] = [f"{site}/login/oauth2/code/engenheiro"]
        c["secret"] = os.environ["ENGENHEIRO_WEB_CLIENT_SECRET"]
        c.setdefault("attributes", {})["post.logout.redirect.uris"] = f"{site}/"
        c["baseUrl"] = f"{site}/"
        c["webOrigins"] = []
# Só a conta de serviço do provisionamento: nenhuma pessoa fictícia em produção (o dono é criado na implantação).
r["users"] = [u for u in r.get("users", []) if u["username"].startswith("service-account-")]
json.dump(r, open(sys.argv[1], "w"), ensure_ascii=False, indent=2)
PY
chmod 600 "$P/engenheiro-realm.json"
echo "produção preparada em $P (servidor.env e realm). Nenhum valor foi impresso."
