#!/usr/bin/env bash
# Canal de correo, uptime check, alertas y dashboard
# Uso: ALERT_EMAIL=correo@ejemplo.com bash scripts/09-monitoreo.sh
source "$(dirname "$0")/config.sh"
: "${ALERT_EMAIL:?Define ALERT_EMAIL con el correo que recibirá las alertas}"

CANAL=$(gcloud beta monitoring channels list --filter='displayName="correo-dc"' --format='value(name)')
[ -n "$CANAL" ] || CANAL=$(gcloud beta monitoring channels create --display-name=correo-dc \
  --type=email --channel-labels=email_address="$ALERT_EMAIL" --format='value(name)')

IP=$(gcloud compute addresses describe ip-web --global --format='value(address)')
CHECK=$(gcloud monitoring uptime list-configs --filter='displayName="uptime-web"' --format='value(name)')
[ -n "$CHECK" ] || CHECK=$(gcloud monitoring uptime create uptime-web --resource-type=uptime-url \
  --resource-labels=host="$IP",project_id="$PROJECT_ID" --path=/health --port=80 --period=1 \
  --format='value(name)')
CHECK_ID="${CHECK##*/}"

# alerta <nombre> <filtro> <umbral> <comparación> <agregación JSON> [duración]
alerta() {
  local existente
  existente=$(gcloud monitoring policies list --filter="displayName=\"$1\"" --format='value(name)')
  [ -z "$existente" ] || return 0
  local archivo
  archivo=$(mktemp ./.alerta.XXXXXX) # ruta relativa: también la entiende gcloud en Windows
  cat >"$archivo" <<JSON
{
  "displayName": "$1",
  "combiner": "OR",
  "notificationChannels": ["$CANAL"],
  "conditions": [{
    "displayName": "$1",
    "conditionThreshold": {
      "filter": "$2",
      "thresholdValue": $3,
      "comparison": "$4",
      "duration": "${6:-120s}",
      "aggregations": [$5]
    }
  }]
}
JSON
  gcloud monitoring policies create --policy-from-file="$archivo"
  rm -f "$archivo"
}

MEDIA='{"alignmentPeriod": "60s", "perSeriesAligner": "ALIGN_MEAN"}'
CAIDA='{"alignmentPeriod": "1200s", "perSeriesAligner": "ALIGN_NEXT_OLDER", "crossSeriesReducer": "REDUCE_COUNT_FALSE", "groupByFields": ["resource.label.*"]}'

alerta "CPU alta" \
  'metric.type=\"compute.googleapis.com/instance/cpu/utilization\" AND resource.type=\"gce_instance\"' \
  0.8 COMPARISON_GT "$MEDIA"
alerta "RAM alta" \
  'metric.type=\"agent.googleapis.com/memory/percent_used\" AND resource.type=\"gce_instance\" AND metric.labels.state=\"used\"' \
  85 COMPARISON_GT "$MEDIA"
alerta "Disco lleno" \
  'metric.type=\"agent.googleapis.com/disk/percent_used\" AND resource.type=\"gce_instance\" AND metric.labels.state=\"used\"' \
  85 COMPARISON_GT "$MEDIA"
alerta "Web caida" \
  "metric.type=\\\"monitoring.googleapis.com/uptime_check/check_passed\\\" AND resource.type=\\\"uptime_url\\\" AND metric.labels.check_id=\\\"$CHECK_ID\\\"" \
  1 COMPARISON_GT "$CAIDA" 60s

[ -n "$(gcloud monitoring dashboards list --filter='displayName="Datacenter GCP"' --format='value(name)')" ] ||
  gcloud monitoring dashboards create --config-from-file="$SCRIPTS_DIR/dashboard.json"

echo "Monitoreo listo."
