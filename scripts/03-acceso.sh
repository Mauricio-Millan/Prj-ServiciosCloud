#!/usr/bin/env bash
# Reglas de firewall por Service Account y Bastion Host
source "$(dirname "$0")/config.sh"

WEB=$(sa_email sa-web)
APP=$(sa_email sa-app)
FILES=$(sa_email sa-files)
BASTION=$(sa_email sa-bastion)

# regla <nombre> <opciones...>
regla() {
  local nombre=$1; shift
  existe compute firewall-rules describe "$nombre" ||
    gcloud compute firewall-rules create "$nombre" --network=$VPC "$@"
}

regla fw-iap-bastion --direction=INGRESS --action=ALLOW --rules=tcp:22 \
  --source-ranges=$IAP_RANGE --target-service-accounts="$BASTION"
regla fw-bastion-ssh --direction=INGRESS --action=ALLOW --rules=tcp:22 \
  --source-service-accounts="$BASTION" --target-service-accounts="$WEB,$APP,$FILES"
regla fw-lb-web --direction=INGRESS --action=ALLOW --rules=tcp:80 \
  --source-ranges=$HC_RANGES --target-service-accounts="$WEB"
regla fw-web-app --direction=INGRESS --action=ALLOW --rules=tcp:8080 \
  --source-service-accounts="$WEB" --target-service-accounts="$APP"
regla fw-hc-app --direction=INGRESS --action=ALLOW --rules=tcp:8080 \
  --source-ranges=$HC_RANGES --target-service-accounts="$APP"

# Base de datos: solo la capa de aplicación puede salir hacia ella
regla fw-app-db --direction=EGRESS --action=ALLOW --rules=tcp:5432 --priority=900 \
  --destination-ranges=$DB_IP/32 --target-service-accounts="$APP"
regla fw-deny-db --direction=EGRESS --action=DENY --rules=all --priority=1000 \
  --destination-ranges=$RANGE_DB

existe compute instances describe bastion --zone=$ZONE_A ||
  gcloud compute instances create bastion --zone=$ZONE_A --machine-type=e2-micro \
    --subnet=subnet-mgmt --no-address "${IMAGE[@]}" --shielded-secure-boot \
    --boot-disk-size=10GB --boot-disk-type=pd-balanced \
    --service-account="$BASTION" --scopes=cloud-platform \
    --metadata=enable-oslogin=TRUE \
    --metadata-from-file=startup-script="$STARTUP_DIR/base.sh"

echo "Acceso listo. Prueba: gcloud compute ssh bastion --zone=$ZONE_A --tunnel-through-iap"
