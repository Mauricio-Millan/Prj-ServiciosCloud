#!/usr/bin/env bash
# Variables comunes. Cada script lo carga con "source".
set -euo pipefail

# Git Bash en Windows: no convertir "/health" en ruta y quitar el \r de la salida de gcloud
export MSYS2_ARG_CONV_EXCL='--path=;--request-path='
case "${OSTYPE:-}" in
  msys* | cygwin*) gcloud() { command gcloud "$@" | tr -d '\r'; } ;;
esac
# Todas las rutas son relativas a la raíz del proyecto
cd "$(dirname "${BASH_SOURCE[0]}")/.."

PROJECT_ID="${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}"
[ -n "$PROJECT_ID" ] || { echo "Define el proyecto: gcloud config set project ID" >&2; exit 1; }
export CLOUDSDK_CORE_PROJECT="$PROJECT_ID"

REGION="${REGION:-southamerica-west1}"
ZONE_A="$REGION-a"
ZONE_B="$REGION-b"

VPC=vpc-dc
RANGE_MGMT=10.10.0.0/24
RANGE_WEB=10.10.1.0/24
RANGE_APP=10.10.2.0/24
RANGE_DB=10.10.3.0/24
APP_LB_IP=10.10.2.100
DB_IP=10.10.3.10

SQL_INSTANCE=pg-dc
# Debe ser igual o mayor que la versión de Supabase (SELECT version();)
PG_VERSION="${PG_VERSION:-POSTGRES_17}"
DB_NAME=derechosperu
DB_USER=appuser
DB_SECRET=db-password
# Secretos externos: los entrega quien despliega (04-datos.sh los pide si no existen)
SECRETOS_EXTERNOS="supabase-jwt-secret supabase-service-role-key groq-api-key"

AR_REPO=derechos

BUCKET_APP="gs://$PROJECT_ID-artefactos"
BUCKET_BACKUP="gs://$PROJECT_ID-backups"
IMAGEN="$REGION-docker.pkg.dev/$PROJECT_ID/$AR_REPO/derechos-back:gcp"
FRONT_URL="$BUCKET_APP/front"

HC_RANGES=130.211.0.0/22,35.191.0.0/16
IAP_RANGE=35.235.240.0/20

IMAGE=(--image-family=debian-12 --image-project=debian-cloud)
SCRIPTS_DIR=scripts
STARTUP_DIR=startup

sa_email() { echo "$1@$PROJECT_ID.iam.gserviceaccount.com"; }

# existe <comando describe...>: permite volver a ejecutar un script que falló a medias
existe() { gcloud "$@" </dev/null >/dev/null 2>&1; }
