#!/usr/bin/env bash
# Liga o backup da PRODUÇÃO (ADR-038). Idempotente.
#  - Par de chaves GnuPG de backup em ~/.config/engenheiro/producao/backup-gpg (privada SÓ aqui → copiar ao cofre);
#    o servidor recebe apenas a pública.
#  - Servidor: backup-servidor.sh + timer systemd diário às 06:30 UTC (03:30 em Brasília), 14 dias guardados.
#  - Esta máquina: timer de usuário diário (Persistent: roda ao ligar se perdeu o horário) que puxa os backups por SSH.
set -euo pipefail
cd "$(dirname "$0")/../.."
P=${ENGENHEIRO_PRODUCAO_DIR:-$HOME/.config/engenheiro/producao}
HOST=${ENGENHEIRO_PROD_HOST:-root@179.236.91.37}
SSH=(ssh -i "$HOME/.ssh/engenheiro_vps_ed25519" -o IdentitiesOnly=yes -o ConnectTimeout=15 "$HOST")
export GNUPGHOME="$P/backup-gpg"
mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
if ! gpg --batch --list-secret-keys backup@canaengenheiro >/dev/null 2>&1; then
  gpg --batch --quiet --passphrase '' --quick-generate-key "Backup Distribuidora Engenheiro <backup@canaengenheiro>" \
      rsa4096 encrypt never
  echo "par de chaves de backup criado em $GNUPGHOME (guarde a privada no cofre)"
fi
gpg --batch --armor --export backup@canaengenheiro | "${SSH[@]}" "umask 077; mkdir -p /opt/engenheiro/.gnupg-backup && \
  GNUPGHOME=/opt/engenheiro/.gnupg-backup gpg --batch --quiet --import && mkdir -p /var/backups/engenheiro && chmod 700 /var/backups/engenheiro"
"${SSH[@]}" "cat > /opt/engenheiro/backup-servidor.sh && chmod 700 /opt/engenheiro/backup-servidor.sh" < infra/producao/backup-servidor.sh
"${SSH[@]}" "cat > /etc/systemd/system/engenheiro-backup.service <<'U'
[Unit]
Description=Backup diário cifrado da Distribuidora Engenheiro (ADR-038)
After=docker.service
[Service]
Type=oneshot
ExecStart=/opt/engenheiro/backup-servidor.sh
U
cat > /etc/systemd/system/engenheiro-backup.timer <<'U'
[Unit]
Description=Backup diário às 06:30 UTC (03:30 em Brasília)
[Timer]
OnCalendar=*-*-* 06:30:00 UTC
Persistent=true
RandomizedDelaySec=300
[Install]
WantedBy=timers.target
U
systemctl daemon-reload && systemctl enable --now engenheiro-backup.timer >/dev/null 2>&1 && systemctl is-active engenheiro-backup.timer"
U=$HOME/.config/systemd/user; mkdir -p "$U"
cat > "$U/engenheiro-copiar-backups.service" <<U2
[Unit]
Description=Cópia dos backups de produção para fora do VPS (ADR-038)
[Service]
Type=oneshot
ExecStart=$PWD/infra/producao/copiar-backups.sh
U2
cat > "$U/engenheiro-copiar-backups.timer" <<'U2'
[Unit]
Description=Copia diária dos backups de produção (recupera o atraso ao ligar)
[Timer]
OnCalendar=*-*-* 08:00:00
OnBootSec=10min
Persistent=true
[Install]
WantedBy=timers.target
U2
systemctl --user daemon-reload && systemctl --user enable --now engenheiro-copiar-backups.timer >/dev/null 2>&1
SRV=$("${SSH[@]}" systemctl is-active engenheiro-backup.timer)
echo "timers: servidor $SRV · cópia local $(systemctl --user is-active engenheiro-copiar-backups.timer)"
