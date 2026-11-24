#!/usr/bin/env python3
"""Mede, na HOMOLOGAÇÃO, o atraso da atualização automática (ADR-033; alvo de `arquitetura/01`: até 5 s).

Duas contas do último ensaio do piloto entram pelo client OIDC do próprio app (PKCE):
- observador (coordenador, app Entregas) faz o que o app faz: consulta `/api/v1/changes` a cada 3 s e, quando a marca
  muda, recarrega a tela (`GET /api/v1/orders`);
- autor (balconista, app Retirada) cadastra um cliente fictício em momentos aleatórios.
Atraso de cada amostra = fim da recarga do observador − resposta da mutação do autor.
uso: python3 -I infra/homologacao/medir_atualizacao.py [amostras=20]
Nada de senha ou token é impresso. Cria clientes fictícios "Medição atualização (ensaio) N".
"""
import base64
import glob
import hashlib
import json
import os
import random
import secrets
import statistics
import sys
import threading
import time
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sessao import LOGIN, SITE, browser, call, form_action  # noqa: E402


class Conta:
    def __init__(self, op, token):
        self.op, self.token = op, token

    def req(self, path, body=None, idem=False):
        h = {"Authorization": "Bearer " + self.token}
        if body is not None:
            h["Content-Type"] = "application/json"
        s, hd, txt = call(self.op, SITE + path, None if body is None else json.dumps(body), h)
        try:
            return s, (json.loads(txt) if txt else {}), hd
        except ValueError:
            return s, {}, hd


def app_login(client, scheme, username, senha):
    """Como o app (AppAuth): PKCE S256 no client público do app; a conta já trocou a senha no ensaio."""
    op, _ = browser()
    b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()  # noqa: E731
    verifier = b64(secrets.token_bytes(32))
    redirect = scheme + ":/oauth2redirect"
    q = urllib.parse.urlencode({"client_id": client, "response_type": "code", "scope": "openid", "redirect_uri": redirect,
                                "code_challenge": b64(hashlib.sha256(verifier.encode()).digest()),
                                "code_challenge_method": "S256", "state": secrets.token_hex(8)})
    s, h, page = call(op, LOGIN + "/realms/engenheiro/protocol/openid-connect/auth?" + q)
    s, h, page = call(op, form_action(page), {"username": username, "password": senha, "credentialId": ""}, {"form": True})
    for _ in range(4):
        if s == 302 and h["Location"].startswith(redirect):
            break
        if s != 302:
            sys.exit(f"{client}: login de {username} não concluiu (HTTP {s})")
        s, h, page = call(op, h["Location"])
    code = urllib.parse.parse_qs(urllib.parse.urlparse(h["Location"]).query)["code"][0]
    s, _, txt = call(op, LOGIN + "/realms/engenheiro/protocol/openid-connect/token",
                     {"grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "client_id": client,
                      "code_verifier": verifier}, {"form": True})
    if s != 200:
        sys.exit(f"{client}: troca do código por token falhou (HTTP {s})")
    return Conta(op, json.loads(txt)["access_token"])

INTERVALO = 3.0
N = int(sys.argv[1]) if len(sys.argv) > 1 else 20

contas = json.load(open(sorted(glob.glob(os.path.expanduser("~/.config/engenheiro/homologacao/ensaio/*.json")))[-1]))
b = contas["BALCAO"]
c = contas["COORDENADOR_ENTREGAS"]
autor = app_login("engenheiro-retirada", "br.com.engenheiro.retirada", b["usuario"], b["senha"])
obs = app_login("engenheiro-entregas", "br.com.engenheiro.entregas", c["usuario"], c["senha"])

vistos = []  # instantes em que o observador terminou uma recarga provocada por marca nova
parar = threading.Event()


def observador():
    marca = None
    while not parar.is_set():
        t0 = time.monotonic()
        s, j, _ = obs.req("/api/v1/changes")
        if s == 200:
            m = j.get("watermark")
            if marca is not None and m != marca:
                obs.req("/api/v1/orders?limit=25")  # a recarga da tela
                vistos.append(time.monotonic())
            marca = m
        parar.wait(max(0.0, INTERVALO - (time.monotonic() - t0)))


th = threading.Thread(target=observador, daemon=True)
th.start()
time.sleep(INTERVALO + 1)
atrasos = []
for i in range(N):
    time.sleep(random.uniform(4.0, 7.0))  # fora de fase com a consulta do observador
    antes = len(vistos)
    s, _, _ = autor.req("/api/v1/customers", {"name": f"Medição atualização (ensaio) {i + 1}"})
    t_mut = time.monotonic()
    if s != 201:
        print(f"amostra {i + 1}: mutação recusada (HTTP {s})")
        continue
    limite = t_mut + 15
    while len(vistos) == antes and time.monotonic() < limite:
        time.sleep(0.02)
    if len(vistos) == antes:
        print(f"amostra {i + 1}: observador NÃO viu a mudança em 15 s")
        continue
    atrasos.append(vistos[antes] - t_mut)
parar.set()
if not atrasos:
    sys.exit("nenhuma amostra")
a = sorted(atrasos)
p95 = a[max(0, int(round(0.95 * len(a))) - 1)]
print(f"amostras {len(a)}/{N} · intervalo de consulta {INTERVALO:.0f} s")
print(f"atraso mín {a[0]:.2f} s · mediana {statistics.median(a):.2f} s · p95 {p95:.2f} s · máx {a[-1]:.2f} s")
print("RESULTADO:", "PASS (p95 ≤ 5 s)" if p95 <= 5.0 else "FAIL (p95 > 5 s)")
