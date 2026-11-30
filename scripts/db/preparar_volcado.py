"""Convierte el volcado de Supabase en un SQL importable en Cloud SQL.

Uso: python preparar_volcado.py supabase_public.sql auth_users.tsv salida.sql
El volcado se obtiene con: pg_dump --schema=public --no-owner --no-privileges
"""
import re
import sys

# En Cloud SQL solo se conecta el backend, dueño de las tablas: las políticas RLS de Supabase sobran.
OMITIR = {"SCHEMA", "COMMENT", "POLICY", "ROW SECURITY"}
CABECERA = re.compile(r"^--\n-- (?:Data for )?Name: .*?; Type: ([^;]+);.*\n--\n", re.M)

PREAMBULO = """SET client_encoding = 'UTF8';
CREATE EXTENSION IF NOT EXISTS vector;
CREATE EXTENSION IF NOT EXISTS unaccent;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY, email text);
COPY auth.users (id, email) FROM stdin;
{usuarios}\\.

"""


def convertir(volcado: str, usuarios: str) -> str:
    marcas = list(CABECERA.finditer(volcado))
    if not marcas:
        raise ValueError("no se reconoce el formato de pg_dump")
    partes = [volcado[: marcas[0].start()]]
    for i, m in enumerate(marcas):
        fin = marcas[i + 1].start() if i + 1 < len(marcas) else len(volcado)
        if m.group(1) not in OMITIR:
            partes.append(volcado[m.start() : fin])
    if usuarios and not usuarios.endswith("\n"):
        usuarios += "\n"
    return PREAMBULO.format(usuarios=usuarios) + "".join(partes)


if __name__ == "__main__":
    origen, tsv, salida = sys.argv[1:4]
    with open(origen, encoding="utf-8", newline="") as f:
        volcado = f.read().replace("\r\n", "\n")
    with open(tsv, encoding="utf-8") as f:
        usuarios = f.read()
    with open(salida, "w", encoding="utf-8", newline="\n") as f:
        f.write(convertir(volcado, usuarios))
    print("OK:", salida)
