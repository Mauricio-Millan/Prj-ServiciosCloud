#!/usr/bin/env bash
# Capa de aplicación: backend FastAPI de DerechosPeru en un contenedor, puerto 8080.
# Metadatos de la VM: app-image (imagen en Artifact Registry) y db-ip.
set -euo pipefail

meta() { curl -sf -H 'Metadata-Flavor: Google' "http://metadata.google.internal/computeMetadata/v1/instance/$1"; }
secreto() { gcloud secrets versions access latest --secret="$1"; }
IMAGEN=$(meta attributes/app-image)
DB_IP=$(meta attributes/db-ip)

if ! command -v docker >/dev/null; then
  apt-get update
  apt-get install -y docker.io
fi

# Una asignación por secreto: si uno falla, el script se detiene
DB_PASS=$(secreto db-password) # hexadecimal: va dentro de la URL sin escapar
JWT=$(secreto supabase-jwt-secret)
SERVICE_KEY=$(secreto supabase-service-role-key)
GROQ=$(secreto groq-api-key)

ENV_FILE=$(mktemp)
trap 'rm -f "$ENV_FILE"' EXIT
cat >"$ENV_FILE" <<ENV
DATABASE_URL=postgresql+asyncpg://appuser:$DB_PASS@$DB_IP:5432/derechosperu
SUPABASE_JWT_SECRET=$JWT
SUPABASE_SERVICE_ROLE_KEY=$SERVICE_KEY
GROQ_API_KEY=$GROQ
DEBUG=false
PORT=8080
ENV

REGISTRO=${IMAGEN%%/*}
gcloud auth print-access-token | docker login -u oauth2accesstoken --password-stdin "https://$REGISTRO"
docker pull "$IMAGEN"
docker rm -f app 2>/dev/null || true
docker run -d --name app --restart always --env-file "$ENV_FILE" -p 8080:8080 \
  --log-opt max-size=10m --log-opt max-file=3 "$IMAGEN"

if ! dpkg -s google-cloud-ops-agent >/dev/null 2>&1; then
  curl -sSfO https://dl.google.com/cloudagents/add-google-cloud-ops-agent-repo.sh
  bash add-google-cloud-ops-agent-repo.sh --also-install
fi
