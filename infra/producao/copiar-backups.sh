#!/usr/bin/env bash
# Cópia FORA DO VPS dos backups de produção (ADR-038): puxa por SSH os backups prontos que ainda não estão aqui,
# confere o SHA256SUMS de cada um e guarda 90 dias. Os arquivos continuam cifrados (chave privada só no cofre).
# Rodado pelo timer de usuário engenheiro-copiar-backups (instalar-backup.sh); também pode ser chamado à mão.
set -euo pipefail
HOST=${ENGENHEIRO_PROD_HOST:-root@179.236.91.37}
DEST=${ENGENHEIRO_BACKUPS_PRODUCAO:-$HOME/.local/state/engenheiro/backups-producao}
mkdir -p "$DEST" && chmod 700 "$DEST"
rsync -a --ignore-existing --exclude='*.parcial' -e "ssh -i $HOME/.ssh/engenheiro_vps_ed25519 -o IdentitiesOnly=yes -o ConnectTimeout=20" \
  "$HOST:/var/backups/engenheiro/" "$DEST/"
for d in "$DEST"/engenheiro-*/; do
  (cd "$d" && sha256sum -c --quiet SHA256SUMS) || { echo "✗ integridade: $d"; exit 4; }
done
find "$DEST" -maxdepth 1 -name 'engenheiro-*' -type d -mtime +90 -exec rm -rf {} +
echo "backups de produção aqui: $(ls -d "$DEST"/engenheiro-*/ 2>/dev/null | wc -l) (último: $(ls -d "$DEST"/engenheiro-*/ 2>/dev/null | tail -1 | xargs -r basename))"
