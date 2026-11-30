#!/usr/bin/env bash
# Servidor de archivos (rehost) con disco de datos y snapshots programados
source "$(dirname "$0")/config.sh"

existe compute resource-policies describe snap-datos --region=$REGION ||
  gcloud compute resource-policies create snapshot-schedule snap-datos --region=$REGION \
    --hourly-schedule=4 --start-time=00:00 --max-retention-days=7 --storage-location=us

existe compute disks describe disco-datos --zone=$ZONE_A ||
  gcloud compute disks create disco-datos --zone=$ZONE_A --size=10GB --type=pd-balanced

gcloud compute disks describe disco-datos --zone=$ZONE_A --format='value(resourcePolicies)' |
  grep -q snap-datos ||
  gcloud compute disks add-resource-policies disco-datos --zone=$ZONE_A --resource-policies=snap-datos

existe compute instances describe srv-archivos --zone=$ZONE_A ||
  gcloud compute instances create srv-archivos --zone=$ZONE_A --machine-type=e2-micro \
    --subnet=subnet-app --no-address "${IMAGE[@]}" --shielded-secure-boot \
    --service-account="$(sa_email sa-files)" --scopes=cloud-platform \
    --metadata=enable-oslogin=TRUE \
    --metadata-from-file=startup-script="$STARTUP_DIR/files.sh" \
    --disk=name=disco-datos,device-name=datos,mode=rw,auto-delete=no

echo "Discos listos."
