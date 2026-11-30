#!/usr/bin/env bash
# Login móvel no emulador (adb). Rodar na raiz do repo, com adb reverse 8180/8081 e ENGENHEIRO_SENHA_LOCAL em ~/.config/engenheiro/senha-local.
# uso: e2e_login_mobile.sh <pacote> <usuario> <nome-captura>
# Os campos do Keycloak são achados pelo resource-id no `uiautomator dump` (username, password, kc-login), não por
# coordenada fixa: a tela de login mudou com o tema da ADR-035 e as coordenadas antigas erravam os campos.
# Cada campo por toque (o Tab não troca de campo com o teclado flutuante). A senha só passa pelo adb.
set -uo pipefail
A=~/Android/Sdk/platform-tools/adb

# Centro do nó com o resource-id dado na tela atual ("x y"), ou vazio.
centro() {
  $A shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1
  $A shell cat /sdcard/u.xml | python3 -I -c '
import re, sys
m = re.search(r"<node[^>]*resource-id=\"" + re.escape(sys.argv[1]) + r"\"[^>]*bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", sys.stdin.read())
if m:
    x1, y1, x2, y2 = map(int, m.groups()); print((x1 + x2) // 2, (y1 + y2) // 2)' "$1"
}
# Espera até 30 s pelo campo (o Custom Tab demora a carregar com o emulador recém-ligado).
tocar() {
  local p="" i
  for i in $(seq 1 10); do p=$(centro "$1"); [ -n "$p" ] && break; sleep 3; done
  [ -n "$p" ] || { echo "campo $1 não encontrado na tela"; exit 1; }
  $A shell input tap $p
}

$A shell am force-stop com.android.chrome; $A shell am force-stop "$1"
$A shell monkey -p "$1" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 5
# "Entrar com usuário e senha" do app: desce quando "Entrar com Google" aparece em cima (ADR-037).
if curl -fsS http://localhost:8081/api/v1/login-options 2>/dev/null | grep -q '"CONFIGURADO"'; then
  $A shell input tap 540 1666
else
  $A shell input tap 540 1438
fi
sleep 9
tocar username; sleep 1; $A shell input text "$2"; sleep 1
tocar password; sleep 1; $A shell input text "$(cat ~/.config/engenheiro/senha-local)"; sleep 1
$A shell input keyevent 4; sleep 1                        # fecha o teclado antes de achar o botão
tocar kc-login; sleep 8
# Segunda etapa (patrão): código TOTP do segredo LOCAL salvo pelo Playwright (apps/web-admin/e2e/.auth/totp-<usuario>.txt),
# sem repetir a janela já usada (.last compartilhado com o Playwright). O código só passa pelo adb.
if [ -n "$(centro otp)" ]; then
  SEG=apps/web-admin/e2e/.auth/totp-$2.txt
  [ -f "$SEG" ] || { echo "pede código e não há segredo local em $SEG"; exit 1; }
  COD=$(python3 -I - "$SEG" "apps/web-admin/e2e/.auth/totp-$2.last" <<'PY'
import hmac, hashlib, struct, sys, time
seg, last = sys.argv[1], sys.argv[2]
try: ult = int(open(last).read().strip())
except Exception: ult = -1
c = int(time.time() // 30)
if c <= ult:
    time.sleep((ult + 1) * 30 - time.time() + 0.5); c = int(time.time() // 30)
open(last, "w").write(str(c))
h = hmac.new(open(seg, encoding="utf-8").read().encode(), struct.pack(">Q", c), hashlib.sha1).digest()
o = h[-1] & 15
print(str((struct.unpack(">I", h[o:o + 4])[0] & 0x7fffffff) % 1000000).zfill(6))
PY
)
  tocar otp; sleep 1; $A shell input text "$COD"; sleep 1
  $A shell input keyevent 4; sleep 1
  tocar kc-login
fi
sleep 12
$A shell dumpsys activity activities | grep -m1 topResumedActivity
# Só guarda a captura se o login passou: app em primeiro plano E fora da tela de entrada.
if $A shell dumpsys activity activities | grep -m1 topResumedActivity | grep -q "$1/" \
   && ! { $A shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; $A shell cat /sdcard/u.xml | grep -q 'Entrar com usuário e senha'; }; then
  $A exec-out screencap -p > docs/evidence/telas-mobile/$3.png
else
  echo "login não concluiu (app fora do primeiro plano ou ainda na tela de entrada): captura não salva"; exit 1
fi
