#!/usr/bin/env bash
set -euo pipefail

DB_HOST="${DB_HOST:-localhost}"
DB_PORT="${DB_PORT:-5432}"
DB_NAME="${DB_NAME:-app}"
DB_USER="${DB_USER:-app}"

MIGRATIONS_DIR="$(cd "$(dirname "$0")/../db/migrations" && pwd)"

echo "Applying migrations from: ${MIGRATIONS_DIR}"

for file in $(ls -1 ${MIGRATIONS_DIR}/*.sql | sort); do
  echo "Applying $file"
  PGPASSWORD="${DB_PASSWORD:-app}" psql \
    -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" \
    -v ON_ERROR_STOP=1 -f "$file"
done

echo "All migrations applied."

