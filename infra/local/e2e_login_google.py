#!/usr/bin/env python3
"""Login social (ADR-037) ponta a ponta contra o Keycloak e a API LOCAIS reais, sem depender do Google.

Um realm "google-falso" no mesmo Keycloak faz o papel do Google (mesmo protocolo OIDC) e é cadastrado como o IdP
"google" com os MESMOS fluxos que configurar-login.sh aplica (google-sem-vinculo / google-segundo-fator). Os apps são
simulados como o AppAuth faz: client público, Authorization Code + PKCE S256, state e nonce conferidos; o site usa o
BFF da API. Cenários do pedido:
  1. pessoa convidada (vinculou em Minha conta) entra pelo Google com as MESMAS permissões, no app e no site;
  2. conta Google não vinculada não entra e não acessa dados;
  3. conta Google com o MESMO e-mail do patrão não é vinculada a ele;
  4. bloqueio pelo patrão: Google e senha recusados, refresh recusado, token já emitido recusado pela API;
  6. usuário e senha continuam funcionando (balcão no app; patrão no site com o código);
  7. cancelamento e erro no Google mostram mensagem útil.
  + desvincular só com senha, sessões/dispositivos com encerramento, histórico com usuário real e forma de entrada.
Ao fim desfaz tudo (vínculos, autenticador criado para o balcão, realm/IdP falso, e-mail do patrão, bloqueio).
Uso: ENGENHEIRO_SENHA_LOCAL=... python3 -I infra/local/e2e_login_google.py   (rodar antes configurar-login.sh local)
"""
import base64, hashlib, html, json, os, re, secrets, subprocess, sys, time, urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from e2e_login_web import API, SENHA, call, browser, form_action, totp  # noqa: E402

KC = "http://localhost:8180"
REALM = KC + "/realms/engenheiro"
C = "engenheiro-local-keycloak-1"
RAIZ = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOTP_FILE = os.path.join(RAIZ, "apps/web-admin/e2e/.auth/totp-patrao.txt")
TOTP_LAST = os.path.join(RAIZ, "apps/web-admin/e2e/.auth/totp-patrao.last")
EMAIL_PATRAO = "patrao.teste@exemplo.com.br"
APP = "engenheiro-retirada"
APP_REDIR = "br.com.engenheiro.retirada:/oauth2redirect"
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


def user(username):
    return json.loads(kc(f"$K get users -r engenheiro -q username={username} -q exact=true"))[0]


def links(uid):
    return [l["identityProvider"] for l in json.loads(kc(f"$K get users/{uid}/federated-identity -r engenheiro"))]


def psql(sql):
    return subprocess.run(["docker", "exec", "engenheiro-local-postgres-1", "psql", "-U", "engenheiro", "-d", "engenheiro",
                           "-tAc", sql], check=True, capture_output=True, text=True).stdout.strip()


def feedback(page):
    m = re.search(r'(?:kc-feedback-text|pf-v5-c-alert__title|instruction|kc-error-message)[^>]*>\s*(?:<[^>]+>\s*)*([^<]{10,})',
                  page or "")
    return html.unescape(m.group(1).strip()) if m else ""


# ------------------------------------------------------------------ código do autenticador (uma janela por uso)
class Otp:
    def __init__(self, secret, last_file=None):
        self.secret, self.last_file = secret, last_file
        self.last = int(open(last_file).read().strip()) if last_file and os.path.exists(last_file) else 0

    def code(self):
        while int(time.time() // 30) <= self.last:
            time.sleep(30 - time.time() % 30 + 1)
        self.last = int(time.time() // 30)
        if self.last_file:
            open(self.last_file, "w").write(str(self.last))
        return totp(self.secret)


def follow(op, s, h, page, otp, stop, criado=None):
    """Segue redirecionamentos e telas do IdP até uma URL que comece com `stop`. Resolve o código do autenticador e,
    se a conta ainda não tem autenticador (2ª etapa depois do Google), cadastra um e guarda em criado[0]."""
    for _ in range(15):
        loc = h.get("Location", "") if s in (302, 303) else ""
        if loc.startswith(stop):
            return s, h, page
        if s in (302, 303):
            s, h, page = call(op, urllib.parse.urljoin(KC, loc))
        elif s == 200 and 'name="totpSecret"' in page:
            sec = html.unescape(re.search(r'name="totpSecret"[^>]*value="([^"]+)"', page).group(1))
            criado[0] = Otp(sec)
            s, h, page = call(op, form_action(page), {"totp": criado[0].code(), "totpSecret": sec,
                                                      "userLabel": "e2e-login-social", "mode": ""})
        elif s == 200 and 'name="otp"' in page:
            o = otp or (criado and criado[0])
            s, h, page = call(op, form_action(page), {"otp": o.code(), "login": "Entrar"})
        else:
            return s, h, page
    return s, h, page


def falso_google(op, s, h, page, usuario, senha):
    """Na página do provedor: entra (usuario) — ou devolve a URL da página para simular cancelamento."""
    while s in (302, 303) and not h["Location"].startswith(APP_REDIR):
        s, h, page = call(op, urllib.parse.urljoin(KC, h["Location"]))
    if s == 200 and "/realms/engenheiro/" in (form_action(page) if "<form" in page else ""):
        # Confirmação do IdP antes de vincular (ação idp_link): "Continuar".
        print("  (IdP pediu confirmação: " + feedback(page)[:80] + ")")
        s, h, page = call(op, form_action(page), {"accept": "", "continue": ""})
        while s in (302, 303) and not h["Location"].startswith(APP_REDIR):
            s, h, page = call(op, urllib.parse.urljoin(KC, h["Location"]))
    if "<form" not in (page or "") or "/realms/google-falso/" not in form_action(page):
        print("  não chegou no provedor de teste:", s, h.get("Location", "")[:200], feedback(page)[:120])
        return s, h, page
    return call(op, form_action(page), {"username": usuario, "password": senha, "credentialId": ""})


# ------------------------------------------------------------------ app (AppAuth): PKCE + state + nonce
def b64(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def app_start(op, **extra):
    v = secrets.token_urlsafe(48)
    st, nonce = secrets.token_urlsafe(16), secrets.token_urlsafe(16)
    q = dict(client_id=APP, redirect_uri=APP_REDIR, response_type="code", scope="openid profile",
             code_challenge=b64(hashlib.sha256(v.encode()).digest()), code_challenge_method="S256", state=st,
             nonce=nonce, **extra)
    s, h, page = call(op, REALM + "/protocol/openid-connect/auth?" + urllib.parse.urlencode(q))
    return (v, st, nonce), s, h, page


def app_finish(op, ctx, s, h):
    v, st, nonce = ctx
    loc = h.get("Location", "") if s in (302, 303) else ""
    if not loc.startswith(APP_REDIR):
        return None, loc
    q = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)
    if "code" not in q:
        return None, loc
    assert q["state"] == [st], "state diferente"
    s, _, body = call(op, REALM + "/protocol/openid-connect/token", {
        "grant_type": "authorization_code", "client_id": APP, "redirect_uri": APP_REDIR, "code": q["code"][0],
        "code_verifier": v})
    t = json.loads(body)
    assert s == 200, body
    idt = json.loads(base64.urlsafe_b64decode(t["id_token"].split(".")[1] + "=="))
    assert idt.get("nonce") == nonce, "nonce diferente"
    return t, loc


def claims(tok):
    return json.loads(base64.urlsafe_b64decode(tok.split(".")[1] + "=="))


def refresh(t):
    s, _, body = call(browser()[0], REALM + "/protocol/openid-connect/token",
                      {"grant_type": "refresh_token", "client_id": APP, "refresh_token": t["refresh_token"]})
    return s


def api(tok, path, method="GET"):
    s, _, body = call(browser()[0], API + path, "{}" if method == "POST" else None,
                      {"Authorization": "Bearer " + tok["access_token"]}, method)
    return s, (json.loads(body) if body.strip().startswith(("{", "[")) else body)


def app_senha(usuario, criado=None):
    op, _ = browser()
    ctx, s, h, page = app_start(op, prompt="login")
    s, h, page = call(op, form_action(page), {"username": usuario, "password": SENHA, "credentialId": ""})
    s, h, page = follow(op, s, h, page, None, APP_REDIR, criado)
    t, _ = app_finish(op, ctx, s, h)
    return op, t, page


def app_google(usuario, senha, criado, op=None):
    op = op or browser()[0]
    ctx, s, h, page = app_start(op, kc_idp_hint="google", prompt="login")
    s, h, page = falso_google(op, s, h, page, usuario, senha)
    s, h, page = follow(op, s, h, page, None, APP_REDIR, criado)
    t, loc = app_finish(op, ctx, s, h)
    return t, page, loc


# ------------------------------------------------------------------ site (BFF)
def xsrf(jar):
    return next((c.value for c in jar if c.name == "XSRF-TOKEN"), "")


def web_post(op, jar, path, body=None, headers=None):
    call(op, API + "/bff/session")
    hd = {"X-XSRF-TOKEN": xsrf(jar), **(headers or {})}
    s, _, b = call(op, API + path, json.dumps(body or {}), hd, "POST")
    return s, (json.loads(b) if b.strip().startswith(("{", "[")) else b)


def web_callback(op, s, h):
    if s == 302 and h.get("Location", "").startswith(API + "/login/oauth2/code/"):
        s, h, _ = call(op, h["Location"])
        return h.get("Location", "")
    return None


def main():
    pat, bal = user("patrao"), user("balcao")
    if json.loads(kc("$K get identity-provider/instances -r engenheiro --fields alias")) not in ([],):
        if any(i["alias"] == "google" for i in json.loads(kc("$K get identity-provider/instances -r engenheiro --fields alias"))):
            sys.exit("Já existe um IdP 'google' no realm local (Google real?). Este teste não o substitui.")
    otp_pat = Otp(open(TOTP_FILE).read().strip(), TOTP_LAST)
    email_antes = pat.get("email")
    sd, sf, se, cs = (secrets.token_urlsafe(18) for _ in range(4))
    criado = [None]  # autenticador cadastrado no balcão pela 2ª etapa do Google (removido no fim)
    bal_uid = psql(f"select id from app_users where external_subject = '{bal['id']}'")
    try:
        kc('''set -e
$K create realms -r master -s realm=google-falso -s enabled=true >/dev/null 2>&1
$K create clients -r google-falso -s clientId=distribuidora -s publicClient=false -s secret="$CS" \
   -s 'redirectUris=["http://localhost:8180/realms/engenheiro/broker/google/endpoint"]' -s standardFlowEnabled=true >/dev/null
for u in dono:"$EM":"$SD" func:func.teste@exemplo.com.br:"$SF" estranho:estranho.teste@exemplo.com.br:"$SE"; do
  n=${u%%:*}; r=${u#*:}; e=${r%%:*}; p=${r#*:}
  $K create users -r google-falso -s username=$n -s email=$e -s emailVerified=true -s enabled=true \
     -s firstName=Pessoa -s lastName=$n >/dev/null
  $K set-password -r google-falso --username $n --new-password "$p"
done
B=http://localhost:8180/realms/google-falso/protocol/openid-connect
$K create identity-provider/instances -r engenheiro -s alias=google -s providerId=oidc -s enabled=true \
   -s displayName=Google -s trustEmail=false -s storeToken=false \
   -s firstBrokerLoginFlowAlias=google-sem-vinculo -s postBrokerLoginFlowAlias=google-segundo-fator \
   -s config.clientId=distribuidora -s config.clientSecret="$CS" -s config.clientAuthMethod=client_secret_post \
   -s config.authorizationUrl=$B/auth -s config.tokenUrl=$B/token -s config.userInfoUrl=$B/userinfo \
   -s config.jwksUrl=$B/certs -s config.useJwksUrl=true -s config.validateSignature=true \
   -s config.issuer=http://localhost:8180/realms/google-falso -s config.defaultScope="openid email profile" \
   -s config.syncMode=IMPORT -s config.pkceEnabled=true -s config.pkceMethod=S256 >/dev/null
$K update users/$UIDP -r engenheiro -s email="$EM" -s emailVerified=true
''', CS=cs, SD=sd, SF=sf, SE=se, EM=EMAIL_PATRAO, UIDP=pat["id"])
        time.sleep(61)  # a API guarda o estado do Google por 60 s

        # --- botão e opções públicas
        s, _, b = call(browser()[0], API + "/api/v1/login-options")
        opts = json.loads(b)
        check(s == 200 and opts.get("google") == "CONFIGURADO", f"opções públicas: Google {opts}")
        op, _ = browser()
        _, s, h, page = app_start(op)
        check('id="social-google"' in page and "ou com usuário e senha" in page,
              "tela de login tem 'Entrar com Google' e 'usuário e senha'")

        # --- 6. senha no app (balcão)
        op_bal, t_senha, _ = app_senha("balcao")
        check(t_senha is not None and "idp" not in claims(t_senha["access_token"]), "balcão entra com usuário e senha no app")
        s, me_senha = api(t_senha, "/api/v1/me/capabilities")
        check(s == 200 and me_senha["user"]["id"] == bal_uid, "API reconhece o balcão (senha)")

        # --- 2/3. Google sem vínculo (mesmo e-mail do patrão / estranho) e nada criado nem vinculado
        for quem, senha in (("dono", sd), ("estranho", se)):
            t, page, loc = app_google(quem, senha, criado)
            msg = feedback(page)
            check(t is None and "Convite necessário" in msg, f"Google sem vínculo ({quem}) recusado: {msg[:90]}")
        check(links(pat["id"]) == [], "e-mail igual ao do patrão NÃO vinculou a conta Google a ele")
        check(json.loads(kc("$K get users -r engenheiro -q email=estranho.teste@exemplo.com.br")) == [] and
              json.loads(kc("$K get users -r engenheiro -q email=func.teste@exemplo.com.br")) == [],
              "nenhum usuário criado pelo Google")

        # --- 7. cancelamento e erro no "Google"
        for erro, esperado in (("access_denied", "cancelada"), ("temporarily_unavailable", "Não foi possível")):
            op, _ = browser()
            ctx, s, h, page = app_start(op, kc_idp_hint="google", prompt="login")
            while s in (302, 303) and "/realms/google-falso/" not in h["Location"]:
                s, h, page = call(op, urllib.parse.urljoin(KC, h["Location"]))
            q = urllib.parse.parse_qs(urllib.parse.urlparse(h["Location"]).query)
            s, h, page = call(op, q["redirect_uri"][0] + "?" + urllib.parse.urlencode(
                {"error": erro, "state": q["state"][0]}))
            s, h, page = follow(op, s, h, page, None, APP_REDIR)
            loc = h.get("Location", "") if s in (302, 303) else ""
            texto = feedback(page) or urllib.parse.parse_qs(urllib.parse.urlparse(loc).query).get("error", [""])[0]
            check(esperado in texto or (loc.startswith(APP_REDIR) and "error=" in loc),
                  f"Google respondeu {erro}: '{texto[:90]}'")

        # --- 1. vincular em Minha conta (já autenticado com senha) e entrar pelo Google com as mesmas permissões
        ctx, s, h, page = app_start(op_bal, kc_action="idp_link:google")
        s, h, page = falso_google(op_bal, s, h, page, "func", sf)
        s, h, page = follow(op_bal, s, h, page, None, APP_REDIR, criado)
        t_link, loc = app_finish(op_bal, ctx, s, h)
        check(t_link is not None and "kc_action_status=success" in loc, f"vínculo pelo app (idp_link): {loc[:120]}")
        check(links(bal["id"]) == ["google"], "conta Google ligada ao usuário interno do balcão")
        s, lm = api(t_senha, "/api/v1/me/login-methods/google/confirm-link", "POST")
        check(s == 200 and lm["social"][0]["linked"], "API confirma o vínculo e registra no histórico")

        t_g, page, _ = app_google("func", sf, criado)
        check(t_g is not None and claims(t_g["access_token"]).get("idp") == "google",
              f"balcão entra pelo Google (2ª etapa: {'cadastrou autenticador' if criado[0] else 'código'})")
        s, me_g = api(t_g, "/api/v1/me/capabilities")
        check(s == 200 and me_g["user"]["id"] == bal_uid and not me_g["admin"]
              and me_g["capabilities"] == me_senha["capabilities"] and me_g["branch"] == me_senha["branch"]
              and me_g["client_id"] == APP, "Google: mesmo usuário, unidade, app e permissões da senha; sem admin")
        hist = psql(f"select string_agg(changes->>'method', ',') from audit_events where action='auth.login' "
                    f"and actor_user_id='{bal_uid}' and occurred_at > now() - interval '10 minutes'")
        check("GOOGLE" in hist and "PASSWORD" in hist, f"histórico: usuário interno real e forma de entrada ({hist})")

        # --- sessões e dispositivos
        s, ses = api(t_g, "/api/v1/me/sessions")
        atual = [x for x in ses if x["current"]] if s == 200 else []
        check(s == 200 and len(ses) >= 2 and atual and atual[0]["method"] == "GOOGLE",
              f"Minha conta lista {len(ses) if s == 200 else s} sessões; atual = Google")
        sid_senha = claims(t_senha["access_token"])["sid"]
        s, _ = api(t_g, f"/api/v1/me/sessions/{sid_senha}/end", "POST")
        check(s == 204 and api(t_senha, "/api/v1/me/capabilities")[0] == 401 and refresh(t_senha) == 400,
              "encerrar a sessão da senha: token recusado na hora e refresh recusado")

        # --- site: patrão vincula e entra pelo Google (código do autenticador depois)
        opw, jar = browser()
        s, h, _ = call(opw, API + "/oauth2/authorization/engenheiro")
        s, h, page = call(opw, h["Location"])
        s, h, page = call(opw, form_action(page), {"username": "patrao", "password": SENHA, "credentialId": ""})
        s, h, page = follow(opw, s, h, page, otp_pat, API + "/login/oauth2/code/")
        check(web_callback(opw, s, h) is not None, "patrão entra no site com usuário, senha e código")
        s, h, _ = call(opw, API + "/oauth2/authorization/engenheiro?vincular=google")
        check(urllib.parse.parse_qs(urllib.parse.urlparse(h.get("Location", "")).query).get("kc_action") == ["idp_link:google"], "site pede o vínculo ao IdP (kc_action)")
        s, h, page = call(opw, h["Location"])
        s, h, page = falso_google(opw, s, h, page, "dono", sd)
        s, h, page = follow(opw, s, h, page, otp_pat, API + "/login/oauth2/code/")
        volta = web_callback(opw, s, h)
        check(volta is not None and volta.endswith("minha-conta?vinculo=google"), f"site volta a Minha conta: {volta}")
        s, lm = web_post(opw, jar, "/api/v1/me/login-methods/google/confirm-link")
        check(s == 200 and lm["social"][0]["linked"] and links(pat["id"]) == ["google"], "patrão vinculado pelo site")

        opg, jarg = browser()
        s, h, _ = call(opg, API + "/oauth2/authorization/engenheiro?idp=google")
        check("kc_idp_hint=google" in h.get("Location", ""), "Entrar com Google no site vai direto ao Google")
        s, h, page = call(opg, h["Location"])
        s, h, page = falso_google(opg, s, h, page, "dono", sd)
        s, h, page = follow(opg, s, h, page, otp_pat, API + "/login/oauth2/code/")
        check(web_callback(opg, s, h) is not None, "patrão entra pelo Google no site (com o código)")
        s, _, b = call(opg, API + "/api/v1/me/capabilities")
        me_p = json.loads(b) if s == 200 else {}
        check(s == 200 and me_p.get("admin") is True and me_p["user"]["id"] != bal_uid, "sessão do site é a do patrão")

        # --- 4. bloqueio pelo patrão
        ver = psql(f"select version from memberships where user_id = '{bal_uid}'")
        s, _ = web_post(opw, jar, f"/api/v1/users/{bal_uid}/status", {"status": "DISABLED", "reason": "teste login social"},
                        {"If-Match": f'"{ver}"'})
        check(s == 200, "patrão bloqueia o balcão")
        check(api(t_g, "/api/v1/me/capabilities")[0] in (401, 403) and refresh(t_g) == 400,
              "bloqueado: token já emitido recusado pela API e refresh recusado pelo IdP")
        t, page, _ = app_google("func", sf, criado)
        check(t is None and "bloqueada" in feedback(page), f"bloqueado: Google recusado ({feedback(page)[:60]})")
        _, t, page = app_senha("balcao", criado)
        check(t is None and "bloqueada" in feedback(page), "bloqueado: senha recusada")
        ver = psql(f"select version from memberships where user_id = '{bal_uid}'")
        s, _ = web_post(opw, jar, f"/api/v1/users/{bal_uid}/status", {"status": "ACTIVE", "reason": "fim do teste"},
                        {"If-Match": f'"{ver}"'})
        check(s == 200, "patrão reativa o balcão")

        # --- desvincular (com senha) e o Google volta a ser recusado
        op3, t3, _ = app_senha("balcao", criado)
        s, lm = api(t3, "/api/v1/me/login-methods/google/unlink", "POST")
        check(s == 200 and not lm["social"][0]["linked"] and links(bal["id"]) == [], "balcão desvincula o Google")
        t, page, _ = app_google("func", sf, criado)
        check(t is None and "Convite necessário" in feedback(page), "depois de desvincular, o Google é recusado")
    finally:
        cred = [c["id"] for c in json.loads(kc(f"$K get users/{bal['id']}/credentials -r engenheiro"))
                if c.get("userLabel") == "e2e-login-social"]
        kc('''for p in google; do $K delete users/$UP/federated-identity/$p -r engenheiro >/dev/null 2>&1 || true
$K delete users/$UB/federated-identity/$p -r engenheiro >/dev/null 2>&1 || true; done
for c in $CRED; do $K delete users/$UB/credentials/$c -r engenheiro >/dev/null 2>&1 || true; done
$K update users/$UB -r engenheiro -s enabled=true >/dev/null 2>&1 || true
$K delete identity-provider/instances/google -r engenheiro >/dev/null 2>&1 || true
$K delete realms/google-falso >/dev/null 2>&1 || true
if [ -n "$EA" ]; then $K update users/$UP -r engenheiro -s email="$EA"
else $K update users/$UP -r engenheiro -s email= -s emailVerified=false; fi''',
           UP=pat["id"], UB=bal["id"], CRED=" ".join(cred), EA=email_antes or "")
        psql(f"update memberships set status='ACTIVE' where user_id = '{bal_uid}' and status <> 'ACTIVE'")
        print("limpeza: vínculos, autenticador de teste, provedor falso e e-mail do patrão restaurados; balcão ativo")
    print("RESULTADO:", "PASS" if not falhas else f"FAIL ({len(falhas)})")
    sys.exit(1 if falhas else 0)


if __name__ == "__main__":
    main()
