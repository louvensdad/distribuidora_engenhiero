#!/usr/bin/env python3
"""Convites e primeiro acesso (ADR-039) na HOMOLOGAÇÃO, pela borda TLS, como navegador e apps reais.

Mesmos critérios do e2e local (infra/local/e2e_convites.py): pré-cadastro sem acesso, convite direcionado com e-mail,
destinatário errado recusado, link usado, login real no app com a senha nova, novo patrão sem destinatário com aprovação
e 2ª etapa obrigatória, conclusões simultâneas (uma conta só), conta existente sem duplicar, token fora da auditoria e
"Esqueci a senha". O e-mail da homologação vai para o Mailpit do compose (sem porta publicada, lido por docker exec):
CAPTURADO, não entregue —
prova o envio ao SMTP, não a entrega real (essa depende do SMTP de produção). Nada de senha, token ou código é
impresso. Remove do Keycloak da homologação as contas de teste (@convite.teste) ao fim.
Uso: python3 -I infra/homologacao/convites.py
"""
import hashlib
import html
import json
import os
import re
import secrets
import subprocess
import sys
import threading
import time
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sessao  # noqa: E402
from sessao import ENV, LOGIN, SITE, browser, call, cookie, form_action, totp  # noqa: E402

MAIL_C = "engenheiro-homolog-mailpit-1"
SUF = secrets.token_hex(3)
SENHA_NOVA = "Convite-" + secrets.token_urlsafe(12)
KC_C, PG_C = "engenheiro-homolog-keycloak-1", "engenheiro-homolog-postgres-1"
falhas = []


def check(ok, msg):
    print(("  ✓ " if ok else "  ✗ ") + msg)
    if not ok:
        falhas.append(msg)
    return ok


def kc(script, **env):
    pre = ('K=/opt/keycloak/bin/kcadm.sh; $K config credentials --server http://localhost:8080 --realm master '
           '--user admin-homolog --password "$ADM" >/dev/null 2>&1; ')
    args = ["docker", "exec", "-i", "-e", "ADM=" + ENV["KC_ADMIN_PASSWORD"]]
    for k, v in env.items():
        args += ["-e", f"{k}={v}"]
    return subprocess.run(args + [KC_C, "bash", "-c", pre + script], capture_output=True, text=True).stdout


def psql(sql):
    return subprocess.run(["docker", "exec", PG_C, "psql", "-U", "engenheiro", "-d", "engenheiro", "-Atc", sql],
                          capture_output=True, text=True).stdout


def mail(path):
    out = subprocess.run(["docker", "exec", MAIL_C, "wget", "-qO-", "http://localhost:8025/api/v1" + path],
                         capture_output=True, text=True).stdout
    return json.loads(out)


def mail_text(to, prefix):
    for _ in range(30):
        for m in mail("/messages?limit=100")["messages"]:
            if any(t["Address"] == to for t in m["To"]) and m["Subject"].startswith(prefix):
                return mail("/message/" + m["ID"])["Text"]
        time.sleep(1)
    return None


def mail_count(to):
    msgs = mail("/messages?limit=300")["messages"]
    return sum(1 for m in msgs if any(t["Address"] == to for t in m["To"]))


def req(op, path, body=None, headers=None):
    h = dict(headers or {})
    s, _, txt = call(op, SITE + path, None if body is None else json.dumps(body), h)
    try:
        return s, json.loads(txt) if txt else {}
    except ValueError:
        return s, {}


def pub(step, body):
    return req(browser()[0], "/api/v1/public/team-invites/" + step, body)


def code_of(email):
    return re.search(r"\b(\d{6})\b", mail_text(email, "Código") or "").group(1)


def first_access(token, name, email, password=SENHA_NOVA):
    s, d = pub("data", {"token": token, "name": name, "email": email, "privacy_accepted": True})
    if s != 200:
        return s, d, {}
    s, d = pub("verify-email", {"token": token, "code": code_of(email)})
    if s != 200:
        return s, d, {}
    _, summary = pub("summary", {"token": token})
    s, d = pub("complete", {"token": token, "password": password, "password_confirmation": password})
    return s, d, summary


def b64url(b):
    import base64
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def app_login(client, scheme, username, password):
    """Login como o app (AppAuth, PKCE S256); cadastra o autenticador se o IdP exigir. Devolve (token, cadastrou2fa)."""
    op, _ = browser()
    verifier = b64url(secrets.token_bytes(32))
    redirect = scheme + ":/oauth2redirect"
    q = urllib.parse.urlencode({"client_id": client, "response_type": "code", "scope": "openid", "redirect_uri": redirect,
                                "code_challenge": b64url(hashlib.sha256(verifier.encode()).digest()),
                                "code_challenge_method": "S256", "state": secrets.token_hex(8), "prompt": "login"})
    s, h, page = call(op, LOGIN + "/realms/engenheiro/protocol/openid-connect/auth?" + q)
    s, h, page = call(op, form_action(page), {"username": username, "password": password, "credentialId": ""},
                      {"form": True})
    secret, cadastrou = None, False
    for _ in range(6):
        if s == 302 and h["Location"].startswith(redirect):
            break
        if s == 302:
            s, h, page = call(op, h["Location"])
        elif s == 200 and 'name="totpSecret"' in page:
            secret = html.unescape(re.search(r'name="totpSecret"[^>]*value="([^"]+)"', page).group(1))
            cadastrou = True
            s, h, page = call(op, form_action(page), {"totp": totp(secret), "totpSecret": secret,
                                                      "userLabel": "convites-homolog", "mode": ""}, {"form": True})
        else:
            return None, cadastrou
    code = urllib.parse.parse_qs(urllib.parse.urlparse(h["Location"]).query)["code"][0]
    s, _, txt = call(op, LOGIN + "/realms/engenheiro/protocol/openid-connect/token",
                     {"grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "client_id": client,
                      "code_verifier": verifier}, {"form": True})
    return (json.loads(txt)["access_token"] if s == 200 else None), cadastrou


def bearer(tok, path, body=None):
    return req(browser()[0], path, body, {"Authorization": "Bearer " + tok, "Content-Type": "application/json"})


def main():
    print("Convites e primeiro acesso — HOMOLOGAÇÃO", SITE)
    opw, jar, s, _ = sessao.login("patrao")
    check(s in (200, 302), "patrão entra no site (senha + código)")
    xsrf = {"X-XSRF-TOKEN": cookie(jar, "XSRF-TOKEN").value, "Content-Type": "application/json"}

    def post(path, body):
        return req(opw, path, body, xsrf)

    e1, e2, e3, e4 = (f"{n}.{SUF}@convite.teste" for n in ("balcao", "patrao2", "corrida", "existente"))
    tokens = []
    try:
        s, pre = post("/api/v1/team/invites", {"display_name": "Só Nome " + SUF})
        check(s == 201 and pre.get("account_status") == "INCOMPLETE" and pre.get("link") is None,
              "pré-cadastro só com nome: sem acesso nem link")

        s, inv = post("/api/v1/team/invites", {"display_name": "Ana Convite", "email": e1, "role_template": "BALCAO"})
        token = (inv.get("link") or "#").split("#", 1)[1]
        tokens.append(token)
        check(s == 201 and inv["link"].startswith(SITE + "/primeiro-acesso/#"), "convite com link individual (HTTPS)")
        m = mail_text(e1, "Convite")
        check(m is not None and token in m, "e-mail do convite enviado ao SMTP da homologação (Mailpit) com o link")
        s, land = pub("inspect", {"token": token})
        check(land.get("status") == "READY" and e1 not in json.dumps(land), "abrir o link não consome o convite")
        check(pub("inspect", {"token": token})[1].get("status") == "READY", "abrir de novo: continua válido")
        s, _ = pub("data", {"token": token, "name": "Ana Convite", "email": "outro." + e1, "privacy_accepted": True})
        check(s == 403, "destinatário errado não usa convite direcionado")
        s, d, _ = first_access(token, "Ana Convite", e1)
        check(s == 200 and d.get("status") == "ACTIVE", f"primeiro acesso concluído ({d.get('status')})")
        check(pub("inspect", {"token": token})[1].get("status") == "USED", "link já utilizado depois de concluir")
        t, _ = app_login("engenheiro-retirada", "br.com.engenheiro.retirada", e1, SENHA_NOVA)
        s, me = bearer(t, "/api/v1/me/capabilities") if t else (0, {})
        check(s == 200 and me.get("role_template") == "BALCAO" and not me.get("admin"),
              "pessoa nova entra no app Retirada com a própria senha e o perfil preparado")

        s, inv2 = post("/api/v1/team/invites", {"display_name": "Patrão Convidado", "role_template": "ADMIN"})
        t2 = inv2["link"].split("#", 1)[1]
        tokens.append(t2)
        s, d, summary = first_access(t2, "Patrão Convidado", e2)
        check(d.get("status") == "AWAITING_APPROVAL" and summary.get("full_access") is True,
              "patrão sem destinatário: conferência mostra acesso completo e aguarda aprovação")
        tp, cad = app_login("engenheiro-gestao", "br.com.engenheiro.gestao", e2, SENHA_NOVA)
        check(tp is not None and cad, "novo patrão cadastra a verificação em 2 etapas no primeiro login")
        check(tp is not None and bearer(tp, "/api/v1/me/capabilities")[0] == 403, "antes da aprovação: sem acesso a dados")
        s, det = req(opw, "/api/v1/team/invites/" + inv2["id"])
        s, ap = post(f"/api/v1/team/invites/{inv2['id']}/approve", {"access_version": det["invite"]["access_version"]})
        check(s == 200 and ap.get("account_status") == "ACTIVE", "patrão atual aprova (versão conferida)")
        s, me2 = bearer(tp, "/api/v1/me/capabilities")
        _, me1 = req(opw, "/api/v1/me/capabilities")
        check(s == 200 and me2.get("admin") and me2.get("capabilities") == me1.get("capabilities"),
              "novo patrão tem o mesmo acesso completo do patrão atual")

        s, inv3 = post("/api/v1/team/invites", {"display_name": "Corrida", "email": e3, "role_template": "MOTORISTA"})
        t3 = inv3["link"].split("#", 1)[1]
        tokens.append(t3)
        pub("data", {"token": t3, "name": "Corrida", "email": e3, "privacy_accepted": True})
        pub("verify-email", {"token": t3, "code": code_of(e3)})
        res = []
        ths = [threading.Thread(target=lambda: res.append(
            pub("complete", {"token": t3, "password": SENHA_NOVA, "password_confirmation": SENHA_NOVA})[0]))
            for _ in range(4)]
        [th.start() for th in ths]
        [th.join() for th in ths]
        n = len(json.loads(kc(f"$K get users -r engenheiro -q email={e3} -q exact=true") or "[]"))
        check(res.count(200) == 1 and n == 1, f"4 conclusões ao mesmo tempo → 1 sucesso ({sorted(res)}), {n} conta")

        kc(f'$K create users -r engenheiro -s username={e4} -s email={e4} -s emailVerified=true -s enabled=true '
           f'-s firstName=Pessoa -s lastName=Existente >/dev/null && '
           f'$K set-password -r engenheiro --username {e4} --new-password "$P"', P=SENHA_NOVA)
        s, inv4 = post("/api/v1/team/invites", {"display_name": "Pessoa Existente", "email": e4,
                                                "role_template": "CONTADOR"})
        t4 = inv4["link"].split("#", 1)[1]
        tokens.append(t4)
        s, d, _ = first_access(t4, "Pessoa Existente", e4, password="Outra-Senha-" + secrets.token_hex(6))
        check(d.get("status") == "EXISTING_ACCOUNT", "e-mail com conta existente: nada é criado")
        tc, _ = app_login("engenheiro-contabil", "br.com.engenheiro.contabil", e4, SENHA_NOVA)
        s, done = bearer(tc, "/api/v1/public/team-invites/complete-existing", {"token": t4}) if tc else (0, {})
        n4 = len(json.loads(kc(f"$K get users -r engenheiro -q email={e4} -q exact=true") or "[]"))
        check(s == 200 and done.get("status") == "ACTIVE" and n4 == 1, "conta existente vinculada sem duplicar")

        dump = psql("select coalesce(string_agg(changes::text,' '),'') from audit_events "
                    "where occurred_at > now() - interval '30 minutes'") + \
            psql("select coalesce(string_agg(details::text,' '),'') from team_invite_events "
                 "where created_at > now() - interval '30 minutes'")
        check(bool(dump) and all(tk not in dump for tk in tokens), "nenhum token de convite em auditoria/histórico")

        op, _ = browser()
        q = urllib.parse.urlencode({"client_id": "engenheiro-retirada", "response_type": "code", "scope": "openid",
                                    "redirect_uri": "br.com.engenheiro.retirada:/oauth2redirect",
                                    "code_challenge": b64url(hashlib.sha256(b"x" * 43).digest()),
                                    "code_challenge_method": "S256"})
        s, h, page = call(op, LOGIN + "/realms/engenheiro/protocol/openid-connect/auth?" + q)
        m = re.search(r'href="([^"]*reset-credentials[^"]*)"', page)
        antes = mail_count(e1)
        if m:
            s, h, page = call(op, urllib.parse.urljoin(LOGIN, html.unescape(m.group(1))))
            call(op, form_action(page), {"username": e1}, {"form": True})
        chegou = False
        for _ in range(15):
            if mail_count(e1) > antes:
                chegou = True
                break
            time.sleep(1)
        check(m is not None and chegou, "\"Esqueci a senha\" envia o e-mail de redefinição ao SMTP da homologação")
    finally:
        kc('for u in $($K get users -r engenheiro -q email=convite.teste --fields id,email --format csv --noquotes '
           '| grep "@convite.teste" | cut -d, -f1); do $K delete users/$u -r engenheiro >/dev/null 2>&1; done')
        print("limpeza: contas de teste @convite.teste removidas do Keycloak da homologação")
    print("RESULTADO:", "PASS" if not falhas else f"FAIL ({len(falhas)})")
    sys.exit(1 if falhas else 0)


if __name__ == "__main__":
    main()
