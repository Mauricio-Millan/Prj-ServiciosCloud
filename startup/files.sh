#!/usr/bin/env bash
# Servidor de archivos: monta el disco de datos
set -euo pipefail
DISCO=/dev/disk/by-id/google-datos

# Formatear SOLO si el disco no tiene sistema de archivos (blkid devuelve 2)
codigo=0
blkid -p "$DISCO" >/dev/null || codigo=$?
if [ "$codigo" -eq 2 ]; then
  mkfs.ext4 "$DISCO"
elif [ "$codigo" -ne 0 ]; then
  echo "No se pudo leer $DISCO (blkid $codigo)" >&2
  exit 1
fi

mkdir -p /srv/datos
grep -q "$DISCO" /etc/fstab || echo "$DISCO /srv/datos ext4 defaults,nofail 0 2" >>/etc/fstab
mountpoint -q /srv/datos || mount /srv/datos

# Cada arranque agrega una línea: sirve como dato nuevo para la prueba de recuperación
echo "Arranque del servidor: $(date -Is)" >>/srv/datos/prueba.txt
sync

if ! dpkg -s google-cloud-ops-agent >/dev/null 2>&1; then
  curl -sSfO https://dl.google.com/cloudagents/add-google-cloud-ops-agent-repo.sh
  bash add-google-cloud-ops-agent-repo.sh --also-install
fi

echo "=== VERIFICACION ==="
df -h /srv/datos
cat /srv/datos/prueba.txt
echo "Ops Agent: $(systemctl is-active google-cloud-ops-agent || true)"
