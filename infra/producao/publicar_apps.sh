#!/usr/bin/env bash
# Publica os APKs de produção na página /aplicativos (ADR-040): copia SÓ os APKs assinados e o manifesto.json de uma
# pasta gerada por construir_apps.sh producao para /opt/engenheiro/aplicativos no VPS. Confere antes: ambiente
# producao, certificado = chave de produção, sha256 de cada arquivo. A chave de assinatura nunca sai desta máquina.
# A versão anterior fica em aplicativos.anterior (voltar: publicar_apps.sh --voltar).
# O manifesto publicado ganha "publicado_em" (UTC): a data mostrada em cada cartão da área Aplicativos.
# uso: infra/producao/publicar_apps.sh ~/.local/state/engenheiro/artefatos/apps-producao-<commit>
#      infra/producao/publicar_apps.sh --homologacao <mesma pasta>   (mesmos APKs na homologação local, para validar)
#      infra/producao/publicar_apps.sh --voltar
set -euo pipefail
HOST=${ENGENHEIRO_PROD_HOST:-root@179.236.91.37}
R=/opt/engenheiro
SSH=(ssh -i "$HOME/.ssh/engenheiro_vps_ed25519" -o IdentitiesOnly=yes -o ConnectTimeout=15 "$HOST")
if [[ "${1:-}" == "--voltar" ]]; then
  "${SSH[@]}" "set -e; cd $R; test -d aplicativos.anterior; rm -rf aplicativos.novo; cp -a aplicativos.anterior aplicativos.novo
               rm -rf aplicativos/*; cp -a aplicativos.novo/. aplicativos/; rm -rf aplicativos.novo"
  echo "versão anterior dos APKs de volta em $R/aplicativos"; exit 0
fi
DESTINO=producao
if [[ "${1:-}" == "--homologacao" ]]; then DESTINO=homologacao; shift; fi
D=${1:?pasta apps-producao-<commit>}
P=${ENGENHEIRO_PRODUCAO_DIR:-$HOME/.config/engenheiro/producao}
PASS=$(sed -n 's/^ANDROID_KEYSTORE_PASSWORD=//p' "$P/.env")
CERT=$(keytool -list -keystore "$P/android/producao.jks" -storepass "$PASS" -alias producao 2>/dev/null \
  | grep -o 'SHA-256[^:]*: .*' | sed 's/.*: //; s/://g' | tr 'A-F' 'a-f')
python3 -I - "$D" "$CERT" <<'PY'
import hashlib, json, os, sys
d, cert = sys.argv[1:]
m = json.load(open(os.path.join(d, "manifesto.json")))
assert len(m) == 4, "manifesto sem os 4 apps"
for a in m:
    f = os.path.join(d, a["arquivo"])
    assert a["ambiente"] == "producao", a["arquivo"] + ": não é de produção"
    assert a["certificado_sha256"] == cert, a["arquivo"] + ": certificado diferente da chave de produção"
    assert hashlib.sha256(open(f, "rb").read()).hexdigest() == a["sha256"], a["arquivo"] + ": sha256 não confere"
    print(f"  ✓ {a['app']} {a['versao']} (build {a['build']})")
PY
# Pacote a publicar: só *.apk e o manifesto com a data de publicação (sem chave, sem .env).
PKG=$(mktemp -d); trap 'rm -rf "$PKG"' EXIT
cp "$D"/*.apk "$PKG"/
python3 -I - "$D/manifesto.json" "$PKG/manifesto.json" <<'PY'
import datetime, json, sys
m = json.load(open(sys.argv[1]))
agora = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
for a in m:
    a["publicado_em"] = agora
json.dump(m, open(sys.argv[2], "w"), ensure_ascii=False, indent=1)
PY
if [[ "$DESTINO" == homologacao ]]; then
  H=${ENGENHEIRO_HOMOLOG_DIR:-$HOME/.config/engenheiro/homologacao}
  # A pasta é do root (criada pelo Docker na montagem): troca o conteúdo por um contêiner, no lugar.
  docker run --rm -v "$H/aplicativos:/d" -v "$PKG:/s:ro" alpine:3.22 sh -c \
    'rm -rf /d/* && cp /s/* /d/ && chmod 755 /d && chmod 644 /d/* && ls -l /d | tail -n +2'
  echo "publicado na homologação: $H/aplicativos"; exit 0
fi
"${SSH[@]}" "set -e; cd $R; mkdir -p aplicativos; rm -rf aplicativos.novo; mkdir aplicativos.novo"
(cd "$PKG" && tar -cf - ./*.apk manifesto.json) | "${SSH[@]}" "tar -C $R/aplicativos.novo -xf - && chmod 644 $R/aplicativos.novo/* && chmod 755 $R/aplicativos.novo"
"${SSH[@]}" "set -e; cd $R; rm -rf aplicativos.anterior; cp -a aplicativos aplicativos.anterior
             rm -rf aplicativos/*; cp -a aplicativos.novo/. aplicativos/; rm -rf aplicativos.novo; ls -l aplicativos | tail -n +2"
echo "publicado: https://$(sed -n 's/^PROD_DOMINIO=//p' "$P/servidor.env")/aplicativos"
