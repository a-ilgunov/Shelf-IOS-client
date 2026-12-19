#!/bin/sh
# One PostgreSQL instance with a logical database per service (section 2.3 of the architecture document).
set -e
for db in users catalog community collection moderation; do
  psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres -c "CREATE DATABASE $db"
done
# User Service has no migration runner: apply its schema.
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d users -f /migrations/user.sql
