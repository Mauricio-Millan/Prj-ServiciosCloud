#!/usr/bin/env bash
# Importa en Cloud SQL los datos exportados de Supabase. Ejecutar UNA sola vez, sobre la base vacía.
# Uso: DUMP_DIR=/ruta bash scripts/06-bd.sh
# DUMP_DIR debe contener supabase_public.sql y auth_users.tsv (ver README) y estar fuera del repositorio.
DUMP_DIR=$(cd "${DUMP_DIR:?Define DUMP_DIR con la carpeta del volcado}" && pwd)
source "$(dirname "$0")/config.sh"

for archivo in supabase_public.sql auth_users.tsv; do
  [ -s "$DUMP_DIR/$archivo" ] || { echo "Falta $DUMP_DIR/$archivo" >&2; exit 1; }
done

PYTHON=$(command -v python3 || command -v python)
"$PYTHON" "$SCRIPTS_DIR/db/preparar_volcado.py" \
  "$DUMP_DIR/supabase_public.sql" "$DUMP_DIR/auth_users.tsv" "$DUMP_DIR/derechosperu.sql"

# Contiene datos personales: queda en el bucket privado de backups
gcloud storage cp "$DUMP_DIR/derechosperu.sql" "$BUCKET_BACKUP/import/derechosperu.sql"
gcloud sql import sql $SQL_INSTANCE "$BUCKET_BACKUP/import/derechosperu.sql" \
  --database=$DB_NAME --user=$DB_USER --quiet

echo "Datos importados en $DB_NAME."
