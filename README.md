# Migración de un datacenter tradicional a Google Cloud

Infraestructura del **Caso C** y despliegue de [DerechosPeru](https://github.com/Mauricio-Millan/DerechosPeru)
(Angular 20, FastAPI y PostgreSQL con pgvector).

![Arquitectura](docs/arquitectura.png)

```
Internet → Balanceador externo → mig-web (Nginx + Angular)        subnet-web  10.10.1.0/24
             → Balanceador interno → mig-app (FastAPI, 8080)      subnet-app  10.10.2.0/24
               → Cloud SQL PostgreSQL 17 HA (PSC, 5432)           subnet-db   10.10.3.0/24
Administración → IAP → bastion                                    subnet-mgmt 10.10.0.0/24
```

## Contenido

| Ruta | Qué es |
|---|---|
| `scripts/` | Despliegue con Google Cloud CLI, en orden numérico, y limpieza |
| `scripts/db/preparar_volcado.py` | Convierte el volcado de Supabase para Cloud SQL |
| `startup/` | Scripts de arranque de las máquinas |
| `app/derechosperu-gcp.patch` | Cambios de la aplicación necesarios en Google Cloud |
| `docs/` | Diagrama editable (draw.io) y su imagen |

> La infraestructura original se creó desde la consola web. Los scripts reproducen su configuración;
> se revisaron contra el proyecto y se probaron con un `gcloud` simulado, **no ejecutándolos en un proyecto vacío**.

## Requisitos

- Proyecto de Google Cloud con facturación y alerta de presupuesto, y rol **Propietario**.
- Cuota en la región de al menos **8 instancias** (6 en reposo y 2 durante las actualizaciones).
- `gcloud` (con el componente `beta`), `docker`, Node 20.19 o superior con `npm`, Python 3, `openssl`
  y las herramientas de PostgreSQL 17 (`pg_dump`, `psql`).
- Terminal bash: Cloud Shell, Linux, macOS o **Git Bash** en Windows (no PowerShell).
- Un proyecto de Supabase (autenticación y almacenamiento de PDF) y una clave de Groq (chat).

Los recursos **consumen crédito** mientras existan, sobre todo Cloud SQL en alta disponibilidad,
los balanceadores, Cloud NAT y las máquinas.

## 1. Preparar la aplicación

Desde la carpeta que contiene este repositorio:

```bash
INFRA=$(pwd)
git clone https://github.com/Mauricio-Millan/DerechosPeru.git ../DerechosPeru
cd ../DerechosPeru
git checkout -b gcp 216b630
git apply "$INFRA/app/derechosperu-gcp.patch"
ENTORNO=FrontDerechosPeru/src/environments/environment.prod.ts
sed -i.bak "s|apiUrl: .*|apiUrl: '/api',|" $ENTORNO && rm $ENTORNO.bak
cd "$INFRA"
```

El parche hace que el backend registre en Cloud SQL a cada usuario en su primer acceso, y `sed` hace que
el frontend llame a `/api` en el mismo origen. El parche también cambia el modelo del asistente a
`openai/gpt-oss-120b`; si Groq lo retira, actualícelo en `BackDerechosPeru/app/services/chat_service.py`. Para usar otro proyecto de Supabase, cambie `supabaseUrl` y
`supabaseAnonKey` en `FrontDerechosPeru/src/environments/environment.prod.ts`.

## 2. Exportar los datos de Supabase

Guarde los archivos **fuera del repositorio**: contienen datos personales. Use la cadena de conexión en
modo sesión (puerto 5432).

```bash
mkdir -p ../volcado
read -r -s -p "Cadena de conexión de Supabase: " SUPABASE_DB_URL; echo
pg_dump "$SUPABASE_DB_URL" --schema=public --no-owner --no-privileges -f ../volcado/supabase_public.sql
psql "$SUPABASE_DB_URL" -c "\copy (select id, email from auth.users) to '../volcado/auth_users.tsv'"
```

## 3. Desplegar

```bash
gcloud auth login                       # no hace falta en Cloud Shell
gcloud config set project ID_DEL_PROYECTO

bash scripts/01-red.sh                  # APIs, VPC, subredes, Cloud NAT
bash scripts/02-iam.sh                  # cuentas de servicio; opcional: MIEMBROS="correo1 correo2"
bash scripts/03-acceso.sh               # firewall y bastion
bash scripts/04-datos.sh                # Cloud SQL (tarda), secretos, Artifact Registry, buckets
APP_DIR=../DerechosPeru bash scripts/05-app.sh      # imagen (unos 3 GB) y frontend
DUMP_DIR=../volcado bash scripts/06-bd.sh           # importar datos: una sola vez
bash scripts/07-computo.sh              # plantillas, grupos y balanceadores (HTTP y HTTPS)
bash scripts/08-discos.sh               # servidor de archivos e instantáneas
ALERT_EMAIL=correo@ejemplo.com bash scripts/09-monitoreo.sh
```

`04-datos.sh` pide sin mostrarlos tres secretos: `supabase-jwt-secret`, `supabase-service-role-key` y
`groq-api-key`. También acepta las variables `SUPABASE_JWT_SECRET`, `SUPABASE_SERVICE_ROLE_KEY` y
`GROQ_API_KEY`. La contraseña de la base se genera sola y queda solo en Secret Manager.

Si un script de infraestructura falla a medias, corrija la causa y vuelva a ejecutarlo: omite lo que ya
existe (excepto `06-bd.sh`, que requiere la base vacía). Un cambio en un recurso existente no se vuelve a aplicar.

Región por defecto: `southamerica-west1`. Para otra, `export REGION=...` antes de **todos** los scripts,
incluido el de limpieza.

## 4. Verificar

Espere entre 5 y 10 minutos.

```bash
IP=$(gcloud compute addresses describe ip-web --global --format='value(address)')
curl -s "http://$IP/api/estadisticas"
```

Debe devolver los totales de títulos, capítulos y artículos. La aplicación está en la dirección `https://`
que imprime `07-computo.sh`; el certificado tarda de 5 a 60 minutos en activarse. Para iniciar sesión, añada
esa dirección en Supabase (Authentication → URL Configuration).

## 5. Pruebas de resiliencia

Acceso a las máquinas privadas (desde Cloud Shell):

```bash
gcloud compute ssh bastion --zone=southamerica-west1-a --tunnel-through-iap --command=true  # crea la clave
eval "$(ssh-agent -s)" && ssh-add ~/.ssh/google_compute_engine
gcloud compute ssh bastion --zone=southamerica-west1-a --tunnel-through-iap --ssh-flag=-A
ssh IP_INTERNA_DE_LA_VM
```

| Prueba | Cómo | Resultado esperado |
|---|---|---|
| Aislamiento de la base | En una VM web y en una de aplicación: `timeout 5 bash -c '</dev/tcp/10.10.3.10/5432' && echo ABIERTO \|\| echo BLOQUEADO` | Web bloqueada, aplicación abierta |
| Autorreparación | En una VM web: `sudo systemctl stop nginx` | El grupo la recrea |
| Caída de zona (simulada) | `gcloud compute instances stop VM_WEB VM_APP --zone=southamerica-west1-b` | La otra zona atiende y se recrean |
| Failover de la base | `gcloud sql instances failover pg-dc` | Corte breve y cambio de zona |
| Carga | Ver el comando siguiente | `mig-app` pasa de 2 a 3 |
| Recuperación de datos | Crear un disco desde una instantánea de `disco-datos` y montarlo en otra VM | Los datos están presentes |

Carga de 8 consultas simultáneas durante 8 minutos:

```bash
fin=$(( $(date +%s) + 480 ))
for i in $(seq 1 8); do
  ( while [ $(date +%s) -lt $fin ]; do
      curl -s -o /dev/null -w '%{http_code} %{time_total}\n' --max-time 30 -H 'Content-Type: application/json' \
        --data '{"texto":"derechos al ser detenido"}' "http://$IP/api/consulta"
    done ) &
done > carga.log; wait; cut -d' ' -f1 carga.log | sort | uniq -c
```

La primera consulta de cada máquina tarda unos 20 s porque carga el modelo.

## 6. Limpieza

```bash
bash scripts/99-limpieza.sh
```

Pide confirmar el ID del proyecto y borra todo, **incluidos datos y backups**. Revise al final que las
listas salgan vacías y borre la carpeta del volcado.

## Limitaciones

- HTTPS usa un dominio de pruebas de `sslip.io` (o `DOMINIO=...` si se tiene uno). El puerto 80 sigue
  abierto sin redirección a HTTPS.
- En el despliegue original el Ops Agent del bastion se instaló con una política de la consola; aquí lo
  instala el script de arranque.
- `srv-archivos` es una sola máquina, recuperable desde instantáneas.
