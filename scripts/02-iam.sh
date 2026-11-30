#!/usr/bin/env bash
# Service Accounts con privilegios mínimos y acceso de los integrantes
# Opcional: MIEMBROS="correo1 correo2" bash scripts/02-iam.sh
source "$(dirname "$0")/config.sh"

CUENTAS="sa-web sa-app sa-files sa-bastion"

for sa in $CUENTAS; do
  existe iam service-accounts describe "$(sa_email $sa)" ||
    gcloud iam service-accounts create $sa --display-name="$sa"
done

sleep 20 # IAM tarda en propagar las cuentas recién creadas

for sa in $CUENTAS; do
  for rol in roles/logging.logWriter roles/monitoring.metricWriter; do
    gcloud projects add-iam-policy-binding "$PROJECT_ID" \
      --member="serviceAccount:$(sa_email $sa)" --role=$rol --condition=None >/dev/null
  done
done

# Integrantes que no son Owner
for correo in ${MIEMBROS:-}; do
  for rol in roles/reader roles/compute.admin roles/compute.osAdminLogin roles/iap.tunnelResourceAccessor \
    roles/monitoring.editor roles/cloudsql.admin roles/storage.admin; do
    gcloud projects add-iam-policy-binding "$PROJECT_ID" \
      --member="user:$correo" --role=$rol --condition=None >/dev/null
  done
  for sa in $CUENTAS; do
    gcloud iam service-accounts add-iam-policy-binding "$(sa_email $sa)" \
      --member="user:$correo" --role=roles/iam.serviceAccountUser >/dev/null
  done
done

echo "IAM listo."
