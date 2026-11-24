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
$A shell input tap 540 1438; sleep 9                      # "Entrar com segurança" do app
tocar username; sleep 1; $A shell input text "$2"; sleep 1
tocar password; sleep 1; $A shell input text "$(cat ~/.config/engenheiro/senha-local)"; sleep 1
$A shell input keyevent 4; sleep 1                        # fecha o teclado antes de achar o botão
tocar kc-login; sleep 15
$A shell dumpsys activity activities | grep -m1 topResumedActivity
# Só guarda a captura se o login passou: app em primeiro plano E fora da tela de entrada.
if $A shell dumpsys activity activities | grep -m1 topResumedActivity | grep -q "$1/" \
   && ! { $A shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; $A shell cat /sdcard/u.xml | grep -q 'Entrar com segurança'; }; then
  $A exec-out screencap -p > docs/evidence/telas-mobile/$3.png
else
  echo "login não concluiu (app fora do primeiro plano ou ainda na tela de entrada): captura não salva"; exit 1
fi
