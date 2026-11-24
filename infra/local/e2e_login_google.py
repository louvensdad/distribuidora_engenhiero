#!/usr/bin/env python3
"""Login social com 2ª etapa (ADR-035) contra o Keycloak LOCAL real, sem depender do Google.

Um realm "google-falso" no mesmo Keycloak faz o papel do Google (mesmo protocolo OIDC) e o IdP "google-teste" usa os
MESMOS fluxos da produção (google-primeiro-acesso / google-segundo-fator, criados por configurar-login.sh). Prova:
  1. a tela de login tem o botão do provedor;
  2. conta do "Google" com o e-mail do patrão entra NA CONTA DO PATRÃO, mas só depois do código do autenticador;
  3. conta do "Google" sem usuário correspondente é recusada e nenhum usuário é criado;
  4. a senha do patrão continua pedindo o código.
Ao fim, remove o realm falso e o IdP de teste e devolve o e-mail do patrão. Senhas aleatórias, nada é impresso.
Uso: ENGENHEIRO_SENHA_LOCAL=... python3 -I infra/local/e2e_login_google.py   (rodar antes configurar-login.sh local)
"""
import html, json, os, re, secrets, subprocess, sys, time, urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from e2e_login_web import API, SENHA, call, browser, form_action, totp  # noqa: E402

KC = "http://localhost:8180"
C = "engenheiro-local-keycloak-1"
RAIZ = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOTP_FILE = os.path.join(RAIZ, "apps/web-admin/e2e/.auth/totp-patrao.txt")
EMAIL_TESTE = "patrao.teste@exemplo.com.br"
falhas = []


def check(cond, msg):
    print(("PASS " if cond else "FAIL ") + msg)
    if not cond:
        falhas.append(msg)


def kc(script, **env):
    """kcadm dentro do container (admin do realm master local); devolve stdout."""
    pre = ('K=/opt/keycloak/bin/kcadm.sh; $K config credentials --server http://localhost:8180 --realm master '
           '--user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" >/dev/null 2>&1; ')
    args = ["docker", "exec", "-i"] + sum((["-e", f"{k}={v}"] for k, v in env.items()), []) + [C, "bash", "-c", pre + script]
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def patrao():
    return json.loads(kc("$K get users -r engenheiro -q username=patrao -q exact=true"))[0]


def passos(op, s, h, page, segredo_otp):
    """Segue o IdP até o callback da API, resolvendo o cadastro/entrada do código. Devolve (s, h, page, pediu_codigo)."""
    pediu = False
    for _ in range(12):
        if s == 302 and h["Location"].startswith(API + "/login/oauth2/code/"):
            return s, h, page, pediu
        if s in (302, 303):
            s, h, page = call(op, urllib.parse.urljoin(KC, h["Location"]))
        elif s == 200 and 'name="totpSecret"' in page:
            pediu = True
            sec = html.unescape(re.search(r'name="totpSecret"[^>]*value="([^"]+)"', page).group(1))
            segredo_otp[0] = sec
            os.makedirs(os.path.dirname(TOTP_FILE), exist_ok=True)
            fd = os.open(TOTP_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            os.write(fd, sec.encode()); os.close(fd)
            s, h, page = call(op, form_action(page), {"totp": totp(sec), "totpSecret": sec, "userLabel": "e2e-google",
                                                      "mode": ""})
        elif s == 200 and 'name="otp"' in page:
            pediu = True
            time.sleep(30 - time.time() % 30 + 1)  # código novo (o IdP recusa reutilizar a janela)
            s, h, page = call(op, form_action(page), {"otp": totp(segredo_otp[0]), "login": "Entrar"})
        else:
            return s, h, page, pediu
    return s, h, page, pediu


def entrar_pelo_provedor(usuario, senha, segredo_otp):
    op, jar = browser()
    s, h, _ = call(op, API + "/oauth2/authorization/engenheiro")
    s, h, page = call(op, h["Location"])
    m = re.search(r'id="social-google-teste"[^>]*href="([^"]+)"', page) or \
        re.search(r'href="([^"]+)"[^>]*id="social-google-teste"', page)
    check(m is not None, f"tela de login mostra o botão do provedor ({usuario})")
    s, h, page = call(op, urllib.parse.urljoin(KC, html.unescape(m.group(1))))
    while s in (302, 303):
        s, h, page = call(op, urllib.parse.urljoin(KC, h["Location"]))
    assert "/realms/google-falso/" in form_action(page), "não chegou no provedor de teste"
    s, h, page = call(op, form_action(page), {"username": usuario, "password": senha, "credentialId": ""})
    s, h, page, pediu = passos(op, s, h, page, segredo_otp)
    return op, s, h, page, pediu


def main():
    ant = patrao()
    email_antes = ant.get("email")
    tinha_otp = any(c["type"] == "otp" for c in json.loads(kc(f"$K get users/{ant['id']}/credentials -r engenheiro")))
    segredo = [open(TOTP_FILE).read().strip() if tinha_otp and os.path.exists(TOTP_FILE) else None]
    if tinha_otp and not segredo[0]:
        sys.exit("patrão tem autenticador local sem segredo salvo em apps/web-admin/e2e/.auth — rode definir-senhas-locais.sh")
    sd, se, cs = secrets.token_urlsafe(18), secrets.token_urlsafe(18), secrets.token_urlsafe(24)
    try:
        kc('''set -e
$K create realms -s realm=google-falso -s enabled=true >/dev/null 2>&1
$K create clients -r google-falso -s clientId=distribuidora -s publicClient=false -s secret="$CS" \
   -s 'redirectUris=["http://localhost:8180/realms/engenheiro/broker/google-teste/endpoint"]' -s standardFlowEnabled=true >/dev/null
$K create users -r google-falso -s username=dono -s email="$EM" -s emailVerified=true -s enabled=true \
   -s firstName=Dono -s lastName=Teste >/dev/null
$K set-password -r google-falso --username dono --new-password "$SD"
$K create users -r google-falso -s username=estranho -s email=estranho.teste@exemplo.com.br -s emailVerified=true \
   -s enabled=true -s firstName=Pessoa -s lastName=Estranha >/dev/null
$K set-password -r google-falso --username estranho --new-password "$SE"
B=http://localhost:8180/realms/google-falso/protocol/openid-connect
$K create identity-provider/instances -r engenheiro -s alias=google-teste -s providerId=oidc -s enabled=true \
   -s displayName="Google (teste)" -s trustEmail=true -s storeToken=false \
   -s firstBrokerLoginFlowAlias=google-primeiro-acesso -s postBrokerLoginFlowAlias=google-segundo-fator \
   -s config.clientId=distribuidora -s config.clientSecret="$CS" -s config.clientAuthMethod=client_secret_post \
   -s config.authorizationUrl=$B/auth -s config.tokenUrl=$B/token -s config.userInfoUrl=$B/userinfo \
   -s config.jwksUrl=$B/certs -s config.useJwksUrl=true -s config.validateSignature=true \
   -s config.issuer=http://localhost:8180/realms/google-falso -s config.defaultScope="openid email profile" \
   -s config.syncMode=IMPORT -s config.pkceEnabled=true -s config.pkceMethod=S256 >/dev/null
$K update users/$UIDP -r engenheiro -s email="$EM" -s emailVerified=true
''', CS=cs, SD=sd, SE=se, EM=EMAIL_TESTE, UIDP=ant["id"])

        # 2. Conta do "Google" com o e-mail do patrão: entra como patrão, só depois do código.
        op, s, h, page, pediu = entrar_pelo_provedor("dono", sd, segredo)
        check(pediu, "depois do provedor, o IdP pediu o código do autenticador (2ª etapa)")
        ok = s == 302 and h["Location"].startswith(API + "/login/oauth2/code/")
        check(ok, "login pelo provedor concluído")
        if ok:
            call(op, h["Location"])
            s, _, body = call(op, API + "/api/v1/me/capabilities")
            me = json.loads(body)
            check(s == 200 and me.get("admin") and me.get("user", {}).get("display_name", "") != "",
                  f"sessão é a do patrão (admin={me.get('admin')})")
        links = json.loads(kc(f"$K get users/{ant['id']}/federated-identity -r engenheiro"))
        check([l["identityProvider"] for l in links] == ["google-teste"], "conta do provedor ligada ao usuário patrão existente")

        # 3. Conta sem usuário correspondente: recusada, nada criado.
        _, s, h, page, pediu = entrar_pelo_provedor("estranho", se, segredo)
        recusou = not (s == 302 and h.get("Location", "").startswith(API + "/login/oauth2/code/"))
        msg = re.search(r'kc-feedback-text">\s*([^<]+)', page or "") or re.search(r'class="instruction">\s*([^<]+)', page or "")
        check(recusou and not pediu, f"conta sem usuário recusada: {msg and msg.group(1).strip()}")
        criados = json.loads(kc("$K get users -r engenheiro -q email=estranho.teste@exemplo.com.br"))
        check(criados == [], "nenhum usuário criado pelo provedor")

        # 4. Senha do patrão continua com 2ª etapa.
        op, jar = browser()
        s, h, _ = call(op, API + "/oauth2/authorization/engenheiro")
        s, h, page = call(op, h["Location"])
        s, h, page = call(op, form_action(page), {"username": "patrao", "password": SENHA, "credentialId": ""})
        s, h, page, pediu = passos(op, s, h, page, segredo)
        check(pediu and s == 302, "usuário e senha do patrão também pedem o código")
    finally:
        kc('''$K delete identity-provider/instances/google-teste -r engenheiro >/dev/null 2>&1 || true
$K delete realms/google-falso >/dev/null 2>&1 || true
if [ -n "$EA" ]; then $K update users/$UIDP -r engenheiro -s email="$EA"
else $K update users/$UIDP -r engenheiro -s email= -s emailVerified=false; fi''', UIDP=ant["id"], EA=email_antes or "")
        print("limpeza: provedor de teste removido; e-mail do patrão restaurado")
    print("RESULTADO:", "PASS" if not falhas else f"FAIL ({len(falhas)})")
    sys.exit(1 if falhas else 0)


if __name__ == "__main__":
    main()
