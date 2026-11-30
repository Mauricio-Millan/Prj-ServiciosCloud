#!/usr/bin/env bash
# Cloud SQL PostgreSQL en HA con Private Service Connect, secretos, Artifact Registry y buckets
source "$(dirname "$0")/config.sh"

# Backups guardados en la multirregión "us" para sobrevivir a la caída de la región
existe sql instances describe $SQL_INSTANCE ||
  gcloud sql instances create $SQL_INSTANCE --database-version=$PG_VERSION \
    --edition=enterprise --tier=db-custom-1-3840 --region=$REGION \
    --availability-type=REGIONAL --storage-type=SSD --storage-size=10GB --storage-auto-increase \
    --no-assign-ip --enable-private-service-connect --allowed-psc-projects="$PROJECT_ID" \
    --ssl-mode=ENCRYPTED_ONLY --database-flags=cloudsql.iam_authentication=on \
    --backup-start-time=10:00 --backup-location=us --retained-backups-count=7 \
    --enable-point-in-time-recovery --retained-transaction-log-days=7 \
    --deletion-protection --retain-backups-on-delete --final-backup --final-backup-retention-days=30 \
    --enable-password-policy --password-policy-complexity=COMPLEXITY_DEFAULT \
    --password-policy-min-length=8 --password-policy-disallow-username-substring

existe sql databases describe $DB_NAME --instance=$SQL_INSTANCE ||
  gcloud sql databases create $DB_NAME --instance=$SQL_INSTANCE

# La contraseña se genera aquí y solo queda en Secret Manager.
# Hexadecimal porque va dentro de una URL; el sufijo cumple la política de complejidad.
existe secrets describe $DB_SECRET ||
  printf '%s-Ab9' "$(openssl rand -hex 24 | tr -d '\r\n')" |
    gcloud secrets create $DB_SECRET --replication-policy=automatic --data-file=-

PASS=$(gcloud secrets versions access latest --secret=$DB_SECRET)
if gcloud sql users list --instance=$SQL_INSTANCE --format='value(name)' | grep -qx $DB_USER; then
  gcloud sql users set-password $DB_USER --instance=$SQL_INSTANCE --password="$PASS"
else
  gcloud sql users create $DB_USER --instance=$SQL_INSTANCE --password="$PASS"
fi

# Secretos externos: variable de entorno (supabase-jwt-secret -> SUPABASE_JWT_SECRET) o se piden sin mostrarlos
for secreto in $SECRETOS_EXTERNOS; do
  existe secrets describe $secreto && continue
  variable=$(echo "$secreto" | tr 'a-z-' 'A-Z_')
  valor="${!variable:-}"
  if [ -z "$valor" ]; then
    read -r -s -p "Valor de $secreto: " valor || true
    echo
  fi
  [ -n "$valor" ] || { echo "Falta el valor de $secreto" >&2; exit 1; }
  printf '%s' "$valor" | gcloud secrets create $secreto --replication-policy=automatic --data-file=-
done

for secreto in $DB_SECRET $SECRETOS_EXTERNOS; do
  gcloud secrets add-iam-policy-binding $secreto \
    --member="serviceAccount:$(sa_email sa-app)" --role=roles/secretmanager.secretAccessor >/dev/null
done

existe artifacts repositories describe $AR_REPO --location=$REGION ||
  gcloud artifacts repositories create $AR_REPO --repository-format=docker --location=$REGION
gcloud artifacts repositories add-iam-policy-binding $AR_REPO --location=$REGION \
  --member="serviceAccount:$(sa_email sa-app)" --role=roles/artifactregistry.reader >/dev/null

# Endpoint privado dentro de subnet-db
existe compute addresses describe ip-sql --region=$REGION ||
  gcloud compute addresses create ip-sql --region=$REGION --subnet=subnet-db --addresses=$DB_IP

ADJUNTO=$(gcloud sql instances describe $SQL_INSTANCE --format='value(pscServiceAttachmentLink)')
existe compute forwarding-rules describe psc-sql --region=$REGION ||
  gcloud compute forwarding-rules create psc-sql --region=$REGION --network=$VPC \
    --address=ip-sql --target-service-attachment="$ADJUNTO"

# Buckets: artefactos (leídos por las VMs) separados de los backups
for bucket in "$BUCKET_APP" "$BUCKET_BACKUP"; do
  existe storage buckets describe "$bucket" ||
    gcloud storage buckets create "$bucket" --location=us \
      --uniform-bucket-level-access --public-access-prevention
  gcloud storage buckets update "$bucket" --versioning
done
gcloud storage buckets update "$BUCKET_BACKUP" --lifecycle-file="$SCRIPTS_DIR/lifecycle.json"

for sa in sa-web sa-app; do
  gcloud storage buckets add-iam-policy-binding "$BUCKET_APP" \
    --member="serviceAccount:$(sa_email $sa)" --role=roles/storage.objectViewer >/dev/null
done

# Cloud SQL necesita leer el bucket para importar el volcado de Supabase
SQL_SA=$(gcloud sql instances describe $SQL_INSTANCE --format='value(serviceAccountEmailAddress)')
gcloud storage buckets add-iam-policy-binding "$BUCKET_BACKUP" \
  --member="serviceAccount:$SQL_SA" --role=roles/storage.objectViewer >/dev/null

echo "Datos listos. PostgreSQL en $DB_IP:5432, base $DB_NAME, usuario $DB_USER."
