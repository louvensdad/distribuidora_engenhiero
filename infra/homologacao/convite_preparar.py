#!/usr/bin/env python3
"""Prepara convites na HOMOLOGAÇÃO para o teste no navegador (convite_navegador.mjs) e limpa depois.

  python3 -I infra/homologacao/convite_preparar.py preparar <arquivo.json>   (600; links só neste arquivo)
  python3 -I infra/homologacao/convite_preparar.py limpar

preparar: o patrão (sessão com TOTP) cria (A) convite válido com e-mail, (B) convite reenviado — link antigo e novo,
(C) convite cancelado e (D) convite vencido (validade passada direto no banco da homologação). Nada é impresso.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import convites  # noqa: E402
import sessao  # noqa: E402
from sessao import cookie  # noqa: E402


def preparar(path):
    opw, jar, s, _ = sessao.login("patrao")
    h = {"X-XSRF-TOKEN": cookie(jar, "XSRF-TOKEN").value, "Content-Type": "application/json"}
    suf = convites.SUF

    def novo(nome, perfil, email=None):
        body = {"display_name": nome, "role_template": perfil}
        if email:
            body["email"] = email
        s, inv = convites.req(opw, "/api/v1/team/invites", body, h)
        assert s == 201, f"criar convite: HTTP {s}"
        return inv

    a_mail = f"navegador.{suf}@convite.teste"
    a = novo("Pessoa Navegador", "BALCAO", a_mail)
    b = novo("Pessoa Reenvio", "MOTORISTA", f"reenvio.{suf}@convite.teste")
    s, b2 = convites.req(opw, f"/api/v1/team/invites/{b['id']}/issue", {}, h)
    assert s == 200, f"reenviar: HTTP {s}"
    c = novo("Pessoa Cancelada", "CONTADOR", f"cancelado.{suf}@convite.teste")
    s, _ = convites.req(opw, f"/api/v1/team/invites/{c['id']}/cancel", {}, h)
    assert s == 204, f"cancelar: HTTP {s}"
    d = novo("Pessoa Vencida", "BALCAO", f"vencido.{suf}@convite.teste")
    convites.psql(f"UPDATE team_invites SET expires_at = now() - interval '1 minute' WHERE id = '{d['id']}'")
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.write(fd, json.dumps({"valido": a["link"], "email": a_mail, "id": a["id"], "substituido": b["link"],
                             "novo": b2["link"], "cancelado": c["link"], "vencido": d["link"],
                             "senha": convites.SENHA_NOVA}).encode())
    os.close(fd)
    print("convites preparados (A válido, B reenviado, C cancelado, D vencido)")


def limpar():
    convites.kc('for u in $($K get users -r engenheiro -q email=convite.teste --fields id,email --format csv --noquotes '
                '| grep "@convite.teste" | cut -d, -f1); do $K delete users/$u -r engenheiro >/dev/null 2>&1; done')
    print("limpeza: contas de teste @convite.teste removidas do Keycloak da homologação")


if __name__ == "__main__":
    {"preparar": lambda: preparar(sys.argv[2]), "limpar": limpar}[sys.argv[1]]()
