#!/usr/bin/env bash
# Publica la aplicación: imagen del backend en Artifact Registry y Angular en el bucket
# Uso: APP_DIR=/ruta/a/DerechosPeru bash scripts/05-app.sh   (requiere docker, Node y npm)
APP_DIR=$(cd "${APP_DIR:?Define APP_DIR con la carpeta del repositorio DerechosPeru}" && pwd)
source "$(dirname "$0")/config.sh"

grep -q "apiUrl: '/api'" "$APP_DIR/FrontDerechosPeru/src/environments/environment.prod.ts" ||
  { echo "Falta cambiar apiUrl a '/api' en $APP_DIR (ver README)" >&2; exit 1; }

gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet
docker build -t "$IMAGEN" "$APP_DIR/BackDerechosPeru" # unos 3 GB: incluye el modelo de embeddings
docker push "$IMAGEN"

(cd "$APP_DIR/FrontDerechosPeru" && npm ci && npm run build)
gcloud storage rsync --recursive --delete-unmatched-destination-objects \
  "$APP_DIR/FrontDerechosPeru/dist/FrontDerechosPeru/browser" "$FRONT_URL"

echo "Aplicación publicada: $IMAGEN y $FRONT_URL"
