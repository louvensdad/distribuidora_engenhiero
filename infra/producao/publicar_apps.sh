#!/usr/bin/env bash
# Publica os APKs de produção na página /aplicativos (ADR-040): copia SÓ os APKs assinados e o manifesto.json de uma
# pasta gerada por construir_apps.sh producao para /opt/engenheiro/aplicativos no VPS. Confere antes: ambiente
# producao, certificado = chave de produção, sha256 de cada arquivo. A chave de assinatura nunca sai desta máquina.
# A versão anterior fica em aplicativos.anterior (voltar: publicar_apps.sh --voltar).
# uso: infra/producao/publicar_apps.sh ~/.local/state/engenheiro/artefatos/apps-producao-<commit>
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
# Nada além de *.apk e manifesto.json vai ao servidor (sem chave, sem .env).
"${SSH[@]}" "set -e; cd $R; mkdir -p aplicativos; rm -rf aplicativos.novo; mkdir aplicativos.novo"
(cd "$D" && tar -cf - ./*.apk manifesto.json) | "${SSH[@]}" "tar -C $R/aplicativos.novo -xf - && chmod 644 $R/aplicativos.novo/* && chmod 755 $R/aplicativos.novo"
"${SSH[@]}" "set -e; cd $R; rm -rf aplicativos.anterior; cp -a aplicativos aplicativos.anterior
             rm -rf aplicativos/*; cp -a aplicativos.novo/. aplicativos/; rm -rf aplicativos.novo; ls -l aplicativos | tail -n +2"
echo "publicado: https://$(sed -n 's/^PROD_DOMINIO=//p' "$P/servidor.env")/aplicativos"
