#!/usr/bin/env bash
# BORRA toda la infraestructura, incluidos base de datos, backups, discos y snapshots
source "$(dirname "$0")/config.sh"

echo "Se borrará TODO en el proyecto '$PROJECT_ID', incluidos los datos y backups."
read -r -p "Escribe el ID del proyecto para confirmar: " respuesta
[ "$respuesta" = "$PROJECT_ID" ] || { echo "Cancelado."; exit 1; }

set +e # continuar aunque un recurso ya no exista
borrar() { gcloud "$@" --quiet; }

# Monitoreo (las alertas antes que su canal)
for nombre in "CPU alta" "RAM alta" "Disco lleno" "Web caida"; do
  for id in $(gcloud monitoring policies list --filter="displayName=\"$nombre\"" --format='value(name)'); do
    borrar monitoring policies delete "$id"
  done
done
for id in $(gcloud monitoring uptime list-configs --filter='displayName="uptime-web"' --format='value(name)'); do
  borrar monitoring uptime delete "$id"
done
for id in $(gcloud monitoring dashboards list --filter='displayName="Datacenter GCP"' --format='value(name)'); do
  borrar monitoring dashboards delete "$id"
done
for id in $(gcloud beta monitoring channels list --filter='displayName="correo-dc"' --format='value(name)'); do
  borrar beta monitoring channels delete "$id"
done

# Balanceadores y cómputo
borrar compute forwarding-rules delete fr-web-https --global
borrar compute target-https-proxies delete proxy-web-https --global
borrar compute ssl-certificates delete cert-web --global
borrar compute forwarding-rules delete fr-web --global
borrar compute target-http-proxies delete proxy-web --global
borrar compute url-maps delete um-web --global
borrar compute backend-services delete be-web --global
borrar compute addresses delete ip-web --global
borrar compute forwarding-rules delete fr-app --region=$REGION
borrar compute backend-services delete be-app --region=$REGION
for capa in web app; do
  borrar compute instance-groups managed delete mig-$capa --region=$REGION
  borrar compute instance-templates delete tpl-$capa-v2 --region=$REGION
  borrar compute health-checks delete hc-$capa --global
done
borrar compute addresses delete ip-app --region=$REGION

# Discos, snapshots (incluidos los restaurados a mano) y bastion
borrar compute instances delete srv-restaurado --zone=$ZONE_B
borrar compute instances delete srv-archivos --zone=$ZONE_A
borrar compute instances delete bastion --zone=$ZONE_A
borrar compute disks delete disco-datos --zone=$ZONE_A
borrar compute disks delete disco-restaurado --zone=$ZONE_B
for s in $(gcloud compute snapshots list --filter='sourceDisk~disco-datos' --format='value(name)'); do
  borrar compute snapshots delete "$s"
done
borrar compute resource-policies delete snap-datos --region=$REGION

# Datos (el endpoint antes que la instancia)
borrar compute forwarding-rules delete psc-sql --region=$REGION
borrar compute addresses delete ip-sql --region=$REGION
borrar sql instances patch $SQL_INSTANCE --no-deletion-protection
borrar sql instances delete $SQL_INSTANCE
for secreto in $DB_SECRET $SECRETOS_EXTERNOS; do
  borrar secrets delete $secreto
done
borrar artifacts repositories delete $AR_REPO --location=$REGION
borrar storage rm --recursive --all-versions "$BUCKET_APP"
borrar storage rm --recursive --all-versions "$BUCKET_BACKUP"

# Red
for r in fw-iap-bastion fw-bastion-ssh fw-lb-web fw-web-app fw-hc-app fw-app-db fw-deny-db; do
  borrar compute firewall-rules delete $r
done
borrar compute routers delete router-dc --region=$REGION
for s in mgmt web app db; do
  borrar compute networks subnets delete subnet-$s --region=$REGION
done
borrar compute networks delete $VPC

# IAM
for sa in sa-web sa-app sa-files sa-bastion; do
  for rol in roles/logging.logWriter roles/monitoring.metricWriter; do
    borrar projects remove-iam-policy-binding "$PROJECT_ID" \
      --member="serviceAccount:$(sa_email $sa)" --role=$rol --condition=None >/dev/null
  done
  borrar iam service-accounts delete "$(sa_email $sa)"
done

echo
echo "Revisa que no quede nada (las listas deben salir vacías):"
gcloud compute instances list
gcloud compute disks list
gcloud compute snapshots list
gcloud compute forwarding-rules list
gcloud compute addresses list
gcloud sql instances list
# Cloud SQL conserva copias tras el borrado (30 días): revisarlas y borrarlas si no se necesitan
gcloud sql backups list --instance=-
