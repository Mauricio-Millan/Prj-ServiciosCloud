#!/usr/bin/env bash
# Plantillas, grupos regionales con autoescalado y autorreparación, y balanceadores
# Requiere 05-app.sh (imagen y frontend) y 06-bd.sh (datos). Cuota: 8 instancias en la región.
source "$(dirname "$0")/config.sh"

# plantilla <capa> <tipo> <disco> <metadatos>
plantilla() {
  existe compute instance-templates describe tpl-$1-v2 --region=$REGION ||
    gcloud compute instance-templates create tpl-$1-v2 --instance-template-region=$REGION \
      --machine-type=$2 --region=$REGION --subnet=subnet-$1 --no-address "${IMAGE[@]}" \
      --boot-disk-size=$3 --boot-disk-type=pd-balanced --shielded-secure-boot \
      --service-account="$(sa_email sa-$1)" --scopes=cloud-platform \
      --metadata="enable-oslogin=TRUE,$4" \
      --metadata-from-file=startup-script="$STARTUP_DIR/$1-derechos.sh"
}

# grupo <capa> <puerto> <segundos antes de autorreparar una VM nueva>
grupo() {
  existe compute health-checks describe hc-$1 --global ||
    gcloud compute health-checks create http hc-$1 --global --port=$2 --request-path=/health \
      --check-interval=10s --timeout=5s --healthy-threshold=2 --unhealthy-threshold=3
  existe compute instance-groups managed describe mig-$1 --region=$REGION ||
    gcloud compute instance-groups managed create mig-$1 --region=$REGION \
      --zones=$ZONE_A,$ZONE_B --size=2 \
      --template="projects/$PROJECT_ID/regions/$REGION/instanceTemplates/tpl-$1-v2" \
      --target-distribution-shape=BALANCED --instance-redistribution-type=NONE \
      --health-check="projects/$PROJECT_ID/global/healthChecks/hc-$1" --initial-delay=$3 \
      --update-policy-type=proactive --update-policy-max-surge=2 --update-policy-max-unavailable=0
  # La estabilización para reducir queda en su valor por defecto (600 s)
  gcloud compute instance-groups managed set-autoscaling mig-$1 --region=$REGION \
    --min-num-replicas=2 --max-num-replicas=3 --target-cpu-utilization=0.6 --cool-down-period=300
}

# La IP del balanceador interno se reserva antes de crear VMs en la subred
existe compute addresses describe ip-app --region=$REGION ||
  gcloud compute addresses create ip-app --region=$REGION --subnet=subnet-app --addresses=$APP_LB_IP

plantilla app e2-small 20GB "db-ip=$DB_IP,app-image=$IMAGEN"
plantilla web e2-micro 10GB "app-ip=$APP_LB_IP,front-url=$FRONT_URL"
grupo app 8080 600 # la imagen es grande: el primer arranque la descarga
grupo web 80 300

# Balanceador interno (capa de aplicación)
existe compute backend-services describe be-app --region=$REGION ||
  gcloud compute backend-services create be-app --region=$REGION \
    --load-balancing-scheme=internal --protocol=TCP --health-checks=hc-app --global-health-checks
gcloud compute backend-services describe be-app --region=$REGION --format='value(backends)' | grep -q mig-app ||
  gcloud compute backend-services add-backend be-app --region=$REGION \
    --instance-group=mig-app --instance-group-region=$REGION
existe compute forwarding-rules describe fr-app --region=$REGION ||
  gcloud compute forwarding-rules create fr-app --region=$REGION \
    --load-balancing-scheme=internal --network=$VPC --subnet=subnet-app \
    --address=ip-app --ip-protocol=TCP --ports=8080 \
    --backend-service=be-app --backend-service-region=$REGION

# Balanceador de aplicaciones externo (capa web)
gcloud compute instance-groups managed set-named-ports mig-web --region=$REGION --named-ports=http:80
existe compute addresses describe ip-web --global ||
  gcloud compute addresses create ip-web --global
existe compute backend-services describe be-web --global ||
  gcloud compute backend-services create be-web --global \
    --load-balancing-scheme=EXTERNAL_MANAGED --protocol=HTTP --port-name=http --timeout=30s \
    --health-checks=hc-web
gcloud compute backend-services describe be-web --global --format='value(backends)' | grep -q mig-web ||
  gcloud compute backend-services add-backend be-web --global \
    --instance-group=mig-web --instance-group-region=$REGION \
    --balancing-mode=UTILIZATION --max-utilization=0.8
existe compute url-maps describe um-web --global ||
  gcloud compute url-maps create um-web --global --default-service=be-web
existe compute target-http-proxies describe proxy-web --global ||
  gcloud compute target-http-proxies create proxy-web --global --url-map=um-web
existe compute forwarding-rules describe fr-web --global ||
  gcloud compute forwarding-rules create fr-web --global \
    --load-balancing-scheme=EXTERNAL_MANAGED --address=ip-web \
    --target-http-proxy=proxy-web --ports=80

IP=$(gcloud compute addresses describe ip-web --global --format='value(address)')

# HTTPS con certificado administrado por Google. Sin dominio propio se usa sslip.io (resuelve a la IP).
# Con dominio propio: DOMINIO=app.ejemplo.com, y su registro A debe apuntar a la IP antes del certificado.
DOMINIO="${DOMINIO:-${IP//./-}.sslip.io}"
existe compute ssl-certificates describe cert-web --global ||
  gcloud compute ssl-certificates create cert-web --domains=$DOMINIO --global
existe compute target-https-proxies describe proxy-web-https --global ||
  gcloud compute target-https-proxies create proxy-web-https --url-map=um-web --ssl-certificates=cert-web
existe compute forwarding-rules describe fr-web-https --global ||
  gcloud compute forwarding-rules create fr-web-https --global --load-balancing-scheme=EXTERNAL_MANAGED \
    --address=ip-web --target-https-proxy=proxy-web-https --ports=443

echo "Cómputo listo. El certificado tarda de 5 a 60 minutos; luego abre: https://$DOMINIO"
