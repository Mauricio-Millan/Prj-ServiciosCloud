#!/usr/bin/env bash
# Capa web: Nginx sirve Angular desde el bucket y reenvía /api al balanceador interno.
# Metadatos de la VM: app-ip y front-url (gs://BUCKET/front).
set -euo pipefail

meta() { curl -sf -H 'Metadata-Flavor: Google' "http://metadata.google.internal/computeMetadata/v1/instance/$1"; }
APP_IP=$(meta attributes/app-ip)
FRONT=$(meta attributes/front-url)

if ! command -v nginx >/dev/null; then
  apt-get update
  apt-get install -y nginx
fi

mkdir -p /var/www/app
gcloud storage rsync --recursive "$FRONT" /var/www/app
# El build de Angular genera index.csr.html
cp /var/www/app/index.csr.html /var/www/app/index.html

cat >/etc/nginx/sites-available/default <<NGINX
server {
    listen 80 default_server;
    root /var/www/app;

    location = /health { default_type text/plain; return 200 "OK\n"; }

    location /api/ {
        proxy_pass http://$APP_IP:8080;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        client_max_body_size 25m;   # subida de PDF en la ingesta
        proxy_read_timeout 300s;    # embeddings e ingesta tardan
    }

    location / { try_files \$uri \$uri/ /index.html; }
}
NGINX
nginx -t
systemctl restart nginx

if ! dpkg -s google-cloud-ops-agent >/dev/null 2>&1; then
  curl -sSfO https://dl.google.com/cloudagents/add-google-cloud-ops-agent-repo.sh
  bash add-google-cloud-ops-agent-repo.sh --also-install
fi
