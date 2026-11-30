#!/usr/bin/env bash
# Sobe (ou para) a pilha local inteira: Postgres + Keycloak (docker), API :8081, site (Vite) :4200 e, opcionalmente,
# o emulador Android com adb reverse. Não redefine senhas nem TOTP; nenhum segredo é gravado em arquivo.
#
# uso (na raiz do repo):
#   infra/local/subir-tudo.sh            # banco, Keycloak, API e site
#   infra/local/subir-tudo.sh --emulador # idem + emulador engenheiro_api36 (sem janela) e adb reverse 8180/8081
#   infra/local/subir-tudo.sh --tudo     # idem + emulador COM janela, os 4 apps (debug) compilados e instalados,
#                                        # app Retirada aberto e o site no navegador. --sem-build reaproveita os APKs.
#   infra/local/subir-tudo.sh --parar    # para API, site e emulador (os containers continuam; docker compose stop para eles)
#
# Requisitos fora do repo: ~/.config/engenheiro/kc-admin (senha do admin do Keycloak local).
# Logs: ~/.local/state/engenheiro/{api,vite,emulador}.log
set -euo pipefail
cd "$(dirname "$0")/../.."
RAIZ=$PWD
LOGS=~/.local/state/engenheiro
mkdir -p "$LOGS"
ADB=~/Android/Sdk/platform-tools/adb
EMU=~/Android/Sdk/emulator/emulator
FLUTTER=${FLUTTER:-$HOME/development/flutter/bin/flutter}
MODO=${1:-}
SEM_BUILD=""; [[ " $* " == *" --sem-build "* ]] && SEM_BUILD=1

pid_na_porta() { ss -ltnpH "sport = :$1" 2>/dev/null | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2; }
espera() { # espera <descrição> <comando> <segundos>
  for _ in $(seq 1 "$3"); do eval "$2" >/dev/null 2>&1 && { echo "  ✓ $1"; return 0; }; sleep 1; done
  echo "  ✗ $1 não respondeu em $3 s (veja $LOGS)"; return 1
}

if [[ "$MODO" == "--parar" ]]; then
  for p in 8081 4200; do pid=$(pid_na_porta $p); [[ -n "$pid" ]] && kill "$pid" && echo "parado :$p (pid $pid)"; done
  "$ADB" devices 2>/dev/null </dev/null | grep -q emulator- && "$ADB" emu kill >/dev/null 2>&1 </dev/null && echo "emulador desligado"
  exit 0
fi

echo "1/4 Postgres e Keycloak (docker compose)"
KC_ADMIN_PASSWORD="$(cat ~/.config/engenheiro/kc-admin)" docker compose -f infra/local/docker-compose.yml up -d >/dev/null
espera "Keycloak :8180" "curl -sf http://localhost:8180/realms/engenheiro/.well-known/openid-configuration" 120

echo "2/4 API :8081 (perfil local)"
if [[ -n "$(pid_na_porta 8081)" ]]; then
  echo "  já rodando (pid $(pid_na_porta 8081)); para recompilar: --parar e rodar de novo"
else
  # Segredo do client web lido do Keycloak local e passado só no ambiente do processo.
  SEGREDO=$(docker exec engenheiro-local-keycloak-1 sh -c '
    K=/opt/keycloak/bin/kcadm.sh
    $K config credentials --server http://localhost:8180 --realm master \
      --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" >/dev/null 2>&1
    ID=$($K get clients -r engenheiro -q clientId=engenheiro-web --fields id --format csv --noquotes)
    $K get clients/$ID/client-secret -r engenheiro --fields value --format csv --noquotes')
  # Criação de contas de funcionários (ADR-027): só se o client de serviço existir (definir-provisionamento-local.sh).
  SEGREDO_PROV=$(docker exec engenheiro-local-keycloak-1 sh -c '
    K=/opt/keycloak/bin/kcadm.sh
    ID=$($K get clients -r engenheiro -q clientId=engenheiro-provisioner --fields id --format csv --noquotes 2>/dev/null)
    [ -n "$ID" ] && $K get clients/$ID/client-secret -r engenheiro --fields value --format csv --noquotes || true')
  PROV_ID=""; [[ -n "$SEGREDO_PROV" ]] && PROV_ID=engenheiro-provisioner
  (cd services/api && ./mvnw -q -o clean package -DskipTests 2>&1 | tail -5 || ./mvnw -q clean package -DskipTests)
  # exec + todas as saídas redirecionadas: nada fica preso ao terminal de quem chamou.
  (cd services/api && PORT=8081 SPRING_PROFILES_ACTIVE=local ENGENHEIRO_WEB_CLIENT_SECRET="$SEGREDO" \
    SPRING_MAIL_HOST=localhost SPRING_MAIL_PORT=1025 ENGENHEIRO_MAIL_FROM=nao-responda@distribuidora.local \
    ENGENHEIRO_PROVISIONER_CLIENT_ID="$PROV_ID" ENGENHEIRO_PROVISIONER_CLIENT_SECRET="$SEGREDO_PROV" \
    exec nohup java -jar target/engenheiro-api-0.1.0-SNAPSHOT.jar) >"$LOGS/api.log" 2>&1 </dev/null &
  disown
  unset SEGREDO SEGREDO_PROV
  espera "API pronta" "curl -sf http://localhost:8081/actuator/health/readiness" 120
  grep -oE 'now at version v[0-9]+|Schema "public" is up to date[^"]*' "$LOGS/api.log" | tail -1 | sed 's/^/  migrations: /' || true
fi

echo "3/4 Site (Vite) :4200"
if [[ -n "$(pid_na_porta 4200)" ]]; then
  echo "  já rodando"
else
  (cd apps/web-admin && exec nohup node node_modules/.bin/vite --port 4200 --strictPort) >"$LOGS/vite.log" 2>&1 </dev/null &
  disown
  espera "site em http://localhost:4200" "curl -sf http://localhost:4200/" 60
fi

echo "4/4 Emulador Android"
"$ADB" start-server >/dev/null 2>&1 </dev/null || true
if [[ "$MODO" == "--emulador" || "$MODO" == "--tudo" ]]; then
  if ! "$ADB" devices 2>/dev/null | grep -q "emulator-.*device$"; then
    JANELA=(-no-window); [[ "$MODO" == "--tudo" ]] && JANELA=()   # --tudo: com janela, para usar os apps
    nohup "$EMU" -avd engenheiro_api36 "${JANELA[@]}" -no-audio -no-snapshot-save -gpu swiftshader_indirect -memory 3072 \
      >"$LOGS/emulador.log" 2>&1 </dev/null &
    disown
    espera "emulador ligado" "[ \"\$($ADB shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')\" = 1 ]" 240
  else
    echo "  ✓ já ligado"
  fi
  "$ADB" reverse tcp:8180 tcp:8180 >/dev/null && "$ADB" reverse tcp:8081 tcp:8081 >/dev/null && echo "  ✓ adb reverse 8180/8081"
else
  echo "  (pulado; use --emulador ou --tudo para os apps)"
fi

if [[ "$MODO" == "--tudo" ]]; then
  echo "5/5 Apps (debug, falam com a pilha local pelo adb reverse)"
  for par in mobile-owner:gestao mobile-counter:retirada mobile-delivery:entregas mobile-accountant:contabil; do
    app=${par%%:*}; pkg=br.com.engenheiro.${par##*:}
    apk="apps/$app/build/app/outputs/flutter-apk/app-debug.apk"
    if [[ -z "$SEM_BUILD" || ! -f "$apk" ]]; then
      echo "  … compilando $app (log em $LOGS/build-$app.log)"
      (cd "apps/$app" && "$FLUTTER" build apk --debug >"$LOGS/build-$app.log" 2>&1 \
        && (cd android && ./gradlew --stop >/dev/null 2>&1 || true)) \
        || { echo "  ✗ $app não compilou (veja $LOGS/build-$app.log)"; continue; }   # libera a RAM entre um e outro
    fi
    # APK de release (outra assinatura) instalado antes impede o debug: desinstala e instala de novo.
    if "$ADB" install -r "$apk" >/dev/null 2>&1 </dev/null \
       || { "$ADB" uninstall "$pkg" >/dev/null 2>&1 </dev/null; "$ADB" install "$apk" >/dev/null 2>&1 </dev/null; }; then
      echo "  ✓ $pkg instalado"
    else
      echo "  ✗ $pkg não instalou"
    fi
  done
  "$ADB" shell monkey -p br.com.engenheiro.retirada -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 </dev/null \
    && echo "  ✓ app Retirada aberto no emulador"
  command -v xdg-open >/dev/null && xdg-open http://localhost:4200 >/dev/null 2>&1 </dev/null &
fi

cat <<EOF

Pronto. Site: http://localhost:4200 (entre pelo site com o usuário patrao) · API: http://localhost:8081 · Keycloak: http://localhost:8180
Testes: (cd services/api && ./mvnw verify) · (cd apps/web-admin && npx -y npm@11.21.1 test)
        (cd apps/web-admin && ENGENHEIRO_SENHA_LOCAL="\$(cat ~/.config/engenheiro/senha-local)" npx playwright test)
Se o container do Keycloak tiver sido recriado (senhas perdidas):
        ENGENHEIRO_SENHA_LOCAL="\$(cat ~/.config/engenheiro/senha-local)" infra/local/definir-senhas-locais.sh
Parar: infra/local/subir-tudo.sh --parar
EOF
