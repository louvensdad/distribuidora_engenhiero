#!/usr/bin/env python3
"""Convites e primeiro acesso (ADR-039) ponta a ponta contra Keycloak, API, Postgres e SMTP (Mailpit) LOCAIS reais.

Sem dublês: o patrão entra no site pelo BFF (senha + código), cria convites; a "pessoa" segue o link público, lê o
código na caixa do Mailpit, cria a senha, e depois entra de verdade pelo app (Authorization Code + PKCE).
Critérios: convite válido/usado, destinatário errado, sem destinatário com aprovação, novo patrão com aprovação e
2ª etapa obrigatória, conclusões simultâneas (uma conta só), conta existente sem duplicar, token fora da auditoria,
e-mail de convite e de "Esqueci a senha" entregues ao SMTP. Limpa as contas de teste (@convite.teste) do Keycloak.
Uso: ENGENHEIRO_SENHA_LOCAL=... python3 -I infra/local/e2e_convites.py
"""
import json, os, re, secrets, subprocess, sys, threading, time, urllib.parse, urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from e2e_login_web import API, SENHA, call, browser, form_action  # noqa: E402
from e2e_login_google import (KC, REALM, Otp, TOTP_FILE, TOTP_LAST, app_finish, app_start, check, claims, falhas,  # noqa: E402
                              follow, kc, psql, web_post, web_callback)

MAIL = "http://localhost:8025/api/v1"
SUF = secrets.token_hex(3)
SENHA_NOVA = "Convite-" + secrets.token_urlsafe(12)


def mail_text(to, subject_prefix, after=0.0):
    for _ in range(30):
        msgs = json.loads(urllib.request.urlopen(MAIL + "/messages?limit=50").read())["messages"]
        for m in msgs:
            if any(t["Address"] == to for t in m["To"]) and m["Subject"].startswith(subject_prefix):
                body = json.loads(urllib.request.urlopen(MAIL + "/message/" + m["ID"]).read())
                return body["Text"]
        time.sleep(1)
    return None


def mail_count(to):
    msgs = json.loads(urllib.request.urlopen(MAIL + "/messages?limit=200").read())["messages"]
    return sum(1 for m in msgs if any(t["Address"] == to for t in m["To"]))


def pub(step, body):
    s, _, b = call(browser()[0], API + "/api/v1/public/team-invites/" + step, json.dumps(body),
                   {"Content-Type": "application/json"}, "POST")
    return s, (json.loads(b) if b.strip().startswith("{") else {})


def first_access(token, name, email, password=SENHA_NOVA):
    s, d = pub("data", {"token": token, "name": name, "email": email, "privacy_accepted": True})
    if s != 200:
        return s, d
    code = re.search(r"\b(\d{6})\b", mail_text(email, "Código") or "").group(1)
    s, d = pub("verify-email", {"token": token, "code": code})
    if s != 200:
        return s, d
    s, summary = pub("summary", {"token": token})
    return pub("complete", {"token": token, "password": password, "password_confirmation": password}) + (summary,)


def app_login(client, redirect, user, password, otp=None):
    """Login real pelo app (PKCE) com usuário e senha; resolve o cadastro do autenticador se o IdP exigir."""
    import e2e_login_google as g
    g.APP, g.APP_REDIR = client, redirect
    op, _ = browser()
    ctx, s, h, page = app_start(op, prompt="login")
    s, h, page = call(op, form_action(page), {"username": user, "password": password, "credentialId": ""})
    criado = [otp]
    s, h, page = follow(op, s, h, page, otp, redirect, criado)
    t, _ = app_finish(op, ctx, s, h)
    return t, criado[0], page


def api(tok, path, method="GET", body=None):
    s, _, b = call(browser()[0], API + path, json.dumps(body or {}) if method == "POST" else None,
                   {"Authorization": "Bearer " + tok["access_token"], "Content-Type": "application/json"}, method)
    return s, (json.loads(b) if b.strip()[:1] in ("{", "[") else b)


def main():
    otp_pat = Otp(open(TOTP_FILE).read().strip(), TOTP_LAST)
    # Patrão entra no site (BFF): senha + código.
    opw, jar = browser()
    s, h, _ = call(opw, API + "/oauth2/authorization/engenheiro")
    s, h, page = call(opw, h["Location"])
    s, h, page = call(opw, form_action(page), {"username": "patrao", "password": SENHA, "credentialId": ""})
    s, h, page = follow(opw, s, h, page, otp_pat, API + "/login/oauth2/code/")
    check(web_callback(opw, s, h) is not None, "patrão entra no site (senha + código)")
    e1, e2, e3, e4 = (f"{n}.{SUF}@convite.teste" for n in ("balcao", "patrao2", "corrida", "existente"))
    try:
        # 1. Pré-cadastro só com nome: sem acesso.
        s, pre = web_post(opw, jar, "/api/v1/team/invites", {"display_name": "Só Nome " + SUF})
        check(s == 201 and pre["account_status"] == "INCOMPLETE" and pre["link"] is None, "pré-cadastro só com nome: sem acesso nem link")

        # 2. Convite direcionado (balcão): e-mail do convite pelo SMTP, primeiro acesso, login real no app.
        s, inv = web_post(opw, jar, "/api/v1/team/invites", {"display_name": "Ana Convite", "email": e1, "role_template": "BALCAO"})
        token = inv["link"].split("#", 1)[1]
        check(s == 201 and "/primeiro-acesso/#" in inv["link"], "convite gerado com link individual")
        convite_mail = mail_text(e1, "Convite")
        check(convite_mail is not None and token in convite_mail, "convite entregue ao SMTP (Mailpit) com o link")
        s, land = pub("inspect", {"token": token})
        check(land.get("status") == "READY" and e1 not in json.dumps(land), "boas-vindas sem e-mail/perfil: " + str(land.get("prepared_name")))
        s, d = pub("data", {"token": token, "name": "Ana Convite", "email": "outro." + e1, "privacy_accepted": True})
        check(s == 403, "destinatário errado não usa convite direcionado")
        r = first_access(token, "Ana Convite", e1)
        check(r[0] == 200 and r[1].get("status") == "ACTIVE", f"primeiro acesso concluído: {r[1]}")
        check(pub("inspect", {"token": token})[1].get("status") == "USED", "link já utilizado depois de concluir")
        t, _, _ = app_login("engenheiro-retirada", "br.com.engenheiro.retirada:/oauth2redirect", e1, SENHA_NOVA)
        s, me = api(t, "/api/v1/me/capabilities") if t else (0, {})
        check(s == 200 and me.get("role_template") == "BALCAO" and not me.get("admin"),
              "nova pessoa entra de verdade no app Retirada com a própria senha e o perfil preparado")

        # 3. Novo patrão sem destinatário: aprovação + 2ª etapa obrigatória; mesmo acesso completo depois.
        s, inv2 = web_post(opw, jar, "/api/v1/team/invites", {"display_name": "Patrão Convidado", "role_template": "ADMIN"})
        t2 = inv2["link"].split("#", 1)[1]
        r = first_access(t2, "Patrão Convidado", e2)
        check(r[1].get("status") == "AWAITING_APPROVAL" and r[2].get("full_access") is True,
              "patrão convidado: conferência mostra acesso completo; aguarda aprovação")
        tp, otp2, page = app_login("engenheiro-gestao", "br.com.engenheiro.gestao:/oauth2redirect", e2, SENHA_NOVA)
        check(tp is not None and otp2 is not None, "novo patrão cadastra a verificação em 2 etapas no primeiro login")
        check(tp is not None and api(tp, "/api/v1/me/capabilities")[0] == 403, "antes da aprovação: nenhuma API de dados")
        s, det = call(opw, API + "/api/v1/team/invites/" + inv2["id"])[0:3:2]
        ver = json.loads(det)["invite"]["access_version"]
        s, ap = web_post(opw, jar, f"/api/v1/team/invites/{inv2['id']}/approve", {"access_version": ver})
        check(s == 200 and ap["account_status"] == "ACTIVE", "outro patrão aprova (versão conferida)")
        s, me2 = api(tp, "/api/v1/me/capabilities")
        s0, _, b0 = call(opw, API + "/api/v1/me/capabilities")
        me1 = json.loads(b0)
        check(s == 200 and me2["admin"] and me2["capabilities"] == me1["capabilities"], "novo patrão = mesmo acesso completo do patrão atual")

        # 4. Conclusões simultâneas: uma conta só.
        s, inv3 = web_post(opw, jar, "/api/v1/team/invites", {"display_name": "Corrida", "email": e3, "role_template": "MOTORISTA"})
        t3 = inv3["link"].split("#", 1)[1]
        pub("data", {"token": t3, "name": "Corrida", "email": e3, "privacy_accepted": True})
        pub("verify-email", {"token": t3, "code": re.search(r"\b(\d{6})\b", mail_text(e3, "Código")).group(1)})
        res = []
        ths = [threading.Thread(target=lambda: res.append(pub("complete", {"token": t3, "password": SENHA_NOVA,
                                                                           "password_confirmation": SENHA_NOVA})[0])) for _ in range(4)]
        [th.start() for th in ths]
        [th.join() for th in ths]
        n_kc = len(json.loads(kc(f"$K get users -r engenheiro -q email={e3} -q exact=true")))
        check(res.count(200) == 1 and n_kc == 1, f"4 conclusões ao mesmo tempo → 1 sucesso ({sorted(res)}), {n_kc} conta no Keycloak")

        # 5. Conta já existente: não duplica; conclui autenticada.
        kc(f'$K create users -r engenheiro -s username={e4} -s email={e4} -s emailVerified=true -s enabled=true '
           f'-s firstName=Pessoa -s lastName=Existente >/dev/null && $K set-password -r engenheiro --username {e4} --new-password "$P"', P=SENHA_NOVA)
        s, inv4 = web_post(opw, jar, "/api/v1/team/invites", {"display_name": "Pessoa Existente", "email": e4, "role_template": "CONTADOR"})
        t4 = inv4["link"].split("#", 1)[1]
        r = first_access(t4, "Pessoa Existente", e4, password="Outra-Senha-123456")
        check(r[1].get("status") == "EXISTING_ACCOUNT", "e-mail com conta existente: nada é criado")
        tc, _, _ = app_login("engenheiro-contabil", "br.com.engenheiro.contabil:/oauth2redirect", e4, SENHA_NOVA)
        s, done = api(tc, "/api/v1/public/team-invites/complete-existing", "POST", {"token": t4})
        n4 = len(json.loads(kc(f"$K get users -r engenheiro -q email={e4} -q exact=true")))
        check(s == 200 and done.get("status") == "ACTIVE" and n4 == 1, "conta existente vinculada ao convite sem duplicar")
        tc2, _, _ = app_login("engenheiro-contabil", "br.com.engenheiro.contabil:/oauth2redirect", e4, SENHA_NOVA)
        check(api(tc2, "/api/v1/me/capabilities")[0] == 200, "conta existente entra no app Contábil com o perfil preparado")

        # 6. Token fora de auditoria e histórico.
        dump = psql("select coalesce(string_agg(changes::text,' '),'') from audit_events where occurred_at > now() - interval '30 minutes'") + \
               psql("select coalesce(string_agg(details::text,' '),'') from team_invite_events where created_at > now() - interval '30 minutes'")
        check(all(tk not in dump for tk in (token, t2, t3, t4)), "nenhum token de convite em auditoria/histórico")
        check("first_access.completed" in psql("select string_agg(distinct action, ',') from audit_events where entity_type='team_invite' and occurred_at > now() - interval '30 minutes'"),
              "auditoria registra a conclusão do primeiro acesso")

        # 7. Recuperação: "Esqueci a senha" do provedor manda e-mail pelo SMTP.
        op, _ = browser()
        import e2e_login_google as g
        g.APP, g.APP_REDIR = "engenheiro-retirada", "br.com.engenheiro.retirada:/oauth2redirect"
        _, s, h, page = app_start(op)
        m = re.search(r'href="([^"]*reset-credentials[^"]*)"', page)
        antes = mail_count(e1)
        if m:
            s, h, page = call(op, urllib.parse.urljoin(KC, m.group(1).replace("&amp;", "&")))
            call(op, form_action(page), {"username": e1})
        chegou = False
        for _ in range(15):
            if mail_count(e1) > antes:
                chegou = True
                break
            time.sleep(1)
        check(m is not None and chegou, "\"Esqueci a senha\" envia o e-mail de redefinição pelo SMTP")
    finally:
        kc('for u in $($K get users -r engenheiro -q email=convite.teste --fields id,email --format csv --noquotes | grep "@convite.teste" | cut -d, -f1); '
           'do $K delete users/$u -r engenheiro >/dev/null 2>&1; done')
        print("limpeza: contas de teste @convite.teste removidas do Keycloak")
    print("RESULTADO:", "PASS" if not falhas else f"FAIL ({len(falhas)})")
    sys.exit(1 if falhas else 0)


if __name__ == "__main__":
    main()
