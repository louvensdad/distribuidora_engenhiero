#!/usr/bin/env python3
"""Provedor "Google" de TESTE para ensaios manuais do login social (ADR-037) no navegador e nos apps.

Cria no MESMO Keycloak um realm "google-falso" (OIDC) e o cadastra como o IdP "google" com os fluxos reais
(google-sem-vinculo / google-segundo-fator). Só para local/homologação: recusa se já houver um IdP "google" que não
seja o falso (o Google de verdade nunca é substituído). Senhas aleatórias gravadas fora do repositório em
~/.config/engenheiro/google-falso-<ambiente>.env (0600); nada é impresso.

  python3 -I infra/local/google_falso.py ligar <local|homologacao>
  python3 -I infra/local/google_falso.py desligar <local|homologacao>   # remove realm, IdP e vínculos com ele
Contas do provedor falso: dono (e-mail patrao.teste@exemplo.com.br), func, estranho.
"""
import json, os, secrets, subprocess, sys

ACAO, AMB = (sys.argv[1:3] + [None, None])[:2]
if ACAO not in ("ligar", "desligar") or AMB not in ("local", "homologacao"):
    sys.exit(__doc__)
CFG = os.path.expanduser("~/.config/engenheiro")
SEGREDOS = os.path.join(CFG, f"google-falso-{AMB}.env")

if AMB == "local":
    C, SERVER, PUBLICO, ADM = "engenheiro-local-keycloak-1", "http://localhost:8180", "http://localhost:8180", {}
else:
    env = dict(l.strip().split("=", 1) for l in open(os.path.join(CFG, "homologacao/.env")) if "=" in l and not l.startswith("#"))
    C, SERVER = "engenheiro-homolog-keycloak-1", "http://localhost:8080"
    PUBLICO = f"https://login.{env['HOMOLOG_DOMINIO']}:{env['HOMOLOG_PORTA']}"
    ADM = {"ADM_USER": "admin-homolog", "ADM_PASS": env["KC_ADMIN_PASSWORD"]}


def kc(script, **e):
    pre = ('K=/opt/keycloak/bin/kcadm.sh; $K config credentials --server "$SERVER" --realm master '
           '--user "${ADM_USER:-$KC_BOOTSTRAP_ADMIN_USERNAME}" --password "${ADM_PASS:-$KC_BOOTSTRAP_ADMIN_PASSWORD}" '
           '>/dev/null 2>&1; ')
    e = {"SERVER": SERVER, **ADM, **e}
    args = ["docker", "exec", "-i"] + sum((["-e", f"{k}={v}"] for k, v in e.items()), []) + [C, "bash", "-c", pre + script]
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


# A listagem não traz o "config": lê a instância pelo alias (vazio = não existe).
google = json.loads(kc("$K get identity-provider/instances/google -r engenheiro 2>/dev/null || echo null") or "null")
falso = google is not None and "/realms/google-falso/" in google.get("config", {}).get("authorizationUrl", "")
if google is not None and not falso:
    sys.exit("Já existe o IdP 'google' de verdade neste realm: o provedor falso não o substitui.")

if ACAO == "desligar":
    kc('''for u in $($K get users -r engenheiro -l 100000 --fields id --format csv --noquotes); do
  $K delete users/$u/federated-identity/google -r engenheiro >/dev/null 2>&1 || true; done
$K delete identity-provider/instances/google -r engenheiro >/dev/null 2>&1 || true
$K delete realms/google-falso >/dev/null 2>&1 || true''')
    if os.path.exists(SEGREDOS):
        os.remove(SEGREDOS)
    print(f"provedor falso removido de {AMB} (vínculos com ele também)")
    sys.exit(0)

if falso and os.path.exists(SEGREDOS):
    print(f"provedor falso já ligado em {AMB}; senhas em {SEGREDOS}")
    sys.exit(0)
senhas = {u: secrets.token_urlsafe(12) for u in ("dono", "func", "estranho")}
cs = secrets.token_urlsafe(24)
kc('''set -e
$K delete realms/google-falso >/dev/null 2>&1 || true
$K create realms -s realm=google-falso -s enabled=true -s loginTheme=keycloak.v2 >/dev/null
$K create clients -r google-falso -s clientId=distribuidora -s publicClient=false -s secret="$CS" \
   -s "redirectUris=[\\"$PUB/realms/engenheiro/broker/google/endpoint\\"]" -s standardFlowEnabled=true >/dev/null
for u in dono:patrao.teste@exemplo.com.br:"$SD" func:func.teste@exemplo.com.br:"$SF" estranho:estranho.teste@exemplo.com.br:"$SE"; do
  n=${u%%:*}; r=${u#*:}; e=${r%%:*}; p=${r#*:}
  $K create users -r google-falso -s username=$n -s email=$e -s emailVerified=true -s enabled=true \
     -s firstName=Pessoa -s lastName=$n >/dev/null
  $K set-password -r google-falso --username $n --new-password "$p"
done
$K delete identity-provider/instances/google -r engenheiro >/dev/null 2>&1 || true
PB=$PUB/realms/google-falso/protocol/openid-connect
IB=$SERVER/realms/google-falso/protocol/openid-connect
$K create identity-provider/instances -r engenheiro -s alias=google -s providerId=oidc -s enabled=true \
   -s displayName=Google -s trustEmail=false -s storeToken=false \
   -s firstBrokerLoginFlowAlias=google-sem-vinculo -s postBrokerLoginFlowAlias=google-segundo-fator \
   -s config.clientId=distribuidora -s config.clientSecret="$CS" -s config.clientAuthMethod=client_secret_post \
   -s config.authorizationUrl=$PB/auth -s config.tokenUrl=$IB/token -s config.userInfoUrl=$IB/userinfo \
   -s config.jwksUrl=$IB/certs -s config.useJwksUrl=true -s config.validateSignature=true \
   -s config.issuer=$PUB/realms/google-falso -s config.defaultScope="openid email profile" \
   -s config.syncMode=IMPORT -s config.pkceEnabled=true -s config.pkceMethod=S256 >/dev/null
''', CS=cs, PUB=PUBLICO, SD=senhas["dono"], SF=senhas["func"], SE=senhas["estranho"])
fd = os.open(SEGREDOS, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
os.write(fd, "".join(f"GOOGLE_FALSO_{u.upper()}={p}\n" for u, p in senhas.items()).encode())
os.close(fd)
print(f"provedor falso ligado em {AMB} (IdP 'google'); senhas em {SEGREDOS}")
