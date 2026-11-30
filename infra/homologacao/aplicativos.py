#!/usr/bin/env python3
"""Área "Aplicativos" (ADR-040) na HOMOLOGAÇÃO, pela borda TLS, com os APKs REAIS publicados por publicar_apps.sh.

1) Sem login: lista e APK recusados (401). 2) Patrão: lista os quatro e baixa os quatro; cada arquivo baixado confere
com o que a tela mostra (sha256, tamanho, e pacote/versão/build lidos de dentro do APK). 3) Balconista e contador
(contas do ensaio, entrando pelo site): só o app do próprio vínculo; os outros 403. 4) Persistência: reinicia o
contêiner da API e baixa de novo, mesmo sha256. Nada de senha ou token é impresso.
Uso: python3 -I infra/homologacao/aplicativos.py
"""
import glob
import hashlib
import html
import json
import os
import re
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sessao  # noqa: E402
from sessao import D, LOGIN, SITE, browser, call, form_action  # noqa: E402

BT = sorted(glob.glob(os.path.expanduser("~/Android/Sdk/build-tools/*")))[-1]
APPS = ["engenheiro-gestao", "engenheiro-retirada", "engenheiro-entregas", "engenheiro-contabil"]
falhas = []


def check(ok, msg):
    print(("  ✓ " if ok else "  ✗ ") + msg)
    if not ok:
        falhas.append(msg)
    return ok


def login_senha(usuario, senha):
    """Entrada pelo site (BFF) de quem não tem 2ª etapa: usuário e senha na tela do IdP."""
    op, jar = browser()
    s, h, _ = call(op, SITE + "/oauth2/authorization/engenheiro")
    s, h, page = call(op, h["Location"])
    s, h, page = call(op, form_action(page), {"username": usuario, "password": senha, "credentialId": ""}, {"form": True})
    for _ in range(4):
        if s == 302 and h["Location"].startswith(SITE):
            break
        if s == 302:
            s, h, page = call(op, h["Location"])
        else:
            raise AssertionError(f"login {usuario} parou em HTTP {s}")
    call(op, h["Location"])
    return op


def lista(op):
    s, _, b = call(op, SITE + "/api/v1/app-downloads")
    return s, (json.loads(b) if s == 200 else {})


def baixar(op, client):
    try:
        r = op.open(SITE + f"/api/v1/app-downloads/{client}/apk", timeout=180)
        return r.status, r.read(), r.headers
    except Exception as e:  # HTTPError 401/403/404
        return getattr(e, "code", 0), b"", {}


def badging(data):
    with tempfile.NamedTemporaryFile(suffix=".apk") as f:
        f.write(data)
        f.flush()
        out = subprocess.run([BT + "/aapt2", "dump", "badging", f.name], capture_output=True, text=True).stdout
    m = re.search(r"package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'", out)
    return m.groups() if m else (None, None, None)


print("Área Aplicativos — HOMOLOGAÇÃO", SITE)
op0, _ = browser()
check(lista(op0)[0] == 401 and baixar(op0, "engenheiro-retirada")[0] == 401, "sem login: lista e APK recusados (401)")

op, jar, s, _ = sessao.login("patrao")
s, d = lista(op)
itens = {i["client_id"]: i for i in d.get("items", [])}
check(s == 200 and list(itens) == APPS and all(i["available"] for i in itens.values()),
      f"patrão: os quatro apps disponíveis ({', '.join(i['name'] for i in itens.values())})")
pkgs = {"engenheiro-gestao": "br.com.engenheiro.gestao", "engenheiro-retirada": "br.com.engenheiro.retirada",
        "engenheiro-entregas": "br.com.engenheiro.entregas", "engenheiro-contabil": "br.com.engenheiro.contabil"}
sha_antes = {}
for c in APPS:
    st, data, h = baixar(op, c)
    i = itens[c]
    pkg, code, name = badging(data)
    sha = hashlib.sha256(data).hexdigest()
    sha_antes[c] = sha
    check(st == 200 and h.get("Content-Type") == "application/vnd.android.package-archive" and len(data) == i["size_bytes"]
          and sha == i["sha256"] and pkg == pkgs[c] and code == str(i["build"]) and name == i["version"],
          f"patrão baixa {c}: {len(data):,} bytes, sha256 = mostrado, APK {pkg} {name} build {code} = tela "
          f"{i['version']} build {i['build']} (publicado {i['published_at']})".replace(",", "."))

ens = json.load(open(sorted(glob.glob(os.path.join(D, "ensaio", "*.json")))[-1]))
for perfil, proprio in (("BALCAO", "engenheiro-retirada"), ("CONTADOR", "engenheiro-contabil")):
    p = login_senha(ens[perfil]["usuario"], ens[perfil]["senha"])
    s, d = lista(p)
    vistos = [i["client_id"] for i in d.get("items", [])]
    st, data, _ = baixar(p, proprio)
    negados = [baixar(p, c)[0] for c in APPS if c != proprio]
    dados = call(p, SITE + "/api/v1/customers")[0]
    check(s == 200 and vistos == [proprio] and st == 200 and hashlib.sha256(data).hexdigest() == sha_antes[proprio]
          and negados == [403, 403, 403] and dados == 403,
          f"{perfil.lower()} pelo site: vê só {vistos}, baixa o próprio, outros {negados}, dados da empresa {dados}")

subprocess.run(["docker", "restart", "engenheiro-homolog-api-1"], capture_output=True)
for _ in range(60):
    if subprocess.run(["docker", "inspect", "-f", "{{.State.Health.Status}}", "engenheiro-homolog-api-1"],
                      capture_output=True, text=True).stdout.strip() == "healthy":
        break
    time.sleep(3)
op, jar, s, _ = sessao.login("patrao")
s, d = lista(op)
st, data, _ = baixar(op, "engenheiro-entregas")
check(s == 200 and len(d["items"]) == 4 and all(i["available"] for i in d["items"])
      and hashlib.sha256(data).hexdigest() == sha_antes["engenheiro-entregas"],
      "depois de reiniciar o contêiner da API: os quatro continuam publicados e o APK baixado é o mesmo")
aud = subprocess.run(["docker", "exec", "engenheiro-homolog-postgres-1", "psql", "-U", "engenheiro", "-d", "engenheiro",
                      "-Atc", "select coalesce(string_agg(distinct changes::text, ' '), '') from audit_events "
                              "where action = 'apps.download' and occurred_at > now() - interval '15 minutes'"],
                     capture_output=True, text=True).stdout
check("build" in aud and "sha" not in aud and "senha" not in aud and "token" not in aud,
      "downloads auditados só com versão/build (sem dado sensível)")
print("RESULTADO:", "PASS" if not falhas else f"FAIL ({len(falhas)})")
sys.exit(1 if falhas else 0)
