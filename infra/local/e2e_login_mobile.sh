#!/usr/bin/env bash
# Login móvel no emulador (adb). Rodar na raiz do repo, com adb reverse 8180/8081 e ENGENHEIRO_SENHA_LOCAL em ~/.config/engenheiro/senha-local.
# uso: e2e_login_mobile.sh <pacote> <usuario> <nome-captura>
A=~/Android/Sdk/platform-tools/adb
$A shell am force-stop com.android.chrome; $A shell am force-stop "$1"
$A shell monkey -p "$1" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 5
$A shell input tap 540 1438; sleep 9
# Cada campo por toque (o Tab não troca de campo com o teclado flutuante do emulador com janela, e a senha ia parar
# no campo de usuário — visível na captura). Senha nunca vai para a linha de comando de outro processo além do adb.
$A shell input tap 600 1076; sleep 1; $A shell input text "$2"; sleep 1
$A shell input tap 600 1308; sleep 1
$A shell input text "$(cat ~/.config/engenheiro/senha-local)"; sleep 1
$A shell input keyevent 4; sleep 1; $A shell input tap 540 1542; sleep 15   # fecha o teclado e toca em "Sign In"
$A shell dumpsys activity activities | grep -m1 topResumedActivity
# Só guarda a captura se o login passou (tela de login não vai para a evidência).
if $A shell dumpsys activity activities | grep -m1 topResumedActivity | grep -q "$1/"; then
  $A exec-out screencap -p > docs/evidence/telas-mobile/$3.png
else
  echo "login não concluiu: o app não voltou ao primeiro plano (captura não salva)"; exit 1
fi
