#!/usr/bin/env bash
# APIs, VPC, subredes, Cloud Router y Cloud NAT
source "$(dirname "$0")/config.sh"

gcloud services enable compute.googleapis.com sqladmin.googleapis.com iap.googleapis.com \
  secretmanager.googleapis.com monitoring.googleapis.com logging.googleapis.com \
  storage.googleapis.com iam.googleapis.com oslogin.googleapis.com \
  cloudresourcemanager.googleapis.com artifactregistry.googleapis.com

existe compute networks describe $VPC ||
  gcloud compute networks create $VPC --subnet-mode=custom

for par in mgmt:$RANGE_MGMT web:$RANGE_WEB app:$RANGE_APP db:$RANGE_DB; do
  nombre="subnet-${par%%:*}"
  existe compute networks subnets describe $nombre --region=$REGION ||
    gcloud compute networks subnets create $nombre --network=$VPC --region=$REGION \
      --range="${par#*:}" --enable-private-ip-google-access
done

existe compute routers describe router-dc --region=$REGION ||
  gcloud compute routers create router-dc --network=$VPC --region=$REGION

existe compute routers nats describe nat-dc --router=router-dc --region=$REGION ||
  gcloud compute routers nats create nat-dc --router=router-dc --region=$REGION \
    --auto-allocate-nat-external-ips --nat-all-subnet-ip-ranges

# La red default se conserva, pero sin SSH ni RDP abiertos a Internet
for r in default-allow-ssh default-allow-rdp; do
  if existe compute firewall-rules describe $r; then
    gcloud compute firewall-rules update $r --disabled
  fi
done

echo "Red lista."
