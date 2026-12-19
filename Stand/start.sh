#!/bin/bash
# Builds and starts the local stand, then fills the catalog with test data.
# Usage: ./start.sh          — start or update
#        ./start.sh --pull   — also update the services' code from GitHub
set -eo pipefail
cd "$(dirname "$0")"
mkdir -p services
fetch() {
  if [ ! -d "services/$1/.git" ]; then
    git clone --depth 1 "$2" "services/$1"
  elif [ "$PULL" = 1 ]; then
    git -C "services/$1" pull --ff-only
  fi
}
[ "$1" = "--pull" ] && PULL=1
fetch user https://github.com/alina965/shelf-user-and-moderation-services.git
fetch catalog https://github.com/Uvanko1/CatalogService.git
fetch community https://github.com/MjolnirQ/Community.git
fetch collection https://github.com/Uvanko1/CollectionService.git

# Community signs post image links for this address and uploads through it too, so it has to work both
# inside Docker and from the phone: the Mac's Wi-Fi IP.
export STAND_HOST=$(ipconfig getifaddr en0 2>/dev/null || echo host.docker.internal)

# Gradle for Community is downloaded here, with resume and the official checksum: inside the build a slow
# connection times out and loses everything downloaded so far.
gradle_dist() {
  local url version
  url=$(sed -n 's/^distributionUrl=//p' services/community/gradle/wrapper/gradle-wrapper.properties | sed 's/\\//g')
  version=$(basename "$url")
  mkdir -p cache
  if [ -f cache/gradle-bin.zip ] && [ "$(cat cache/gradle-bin.version 2>/dev/null)" = "$version" ]; then return 0; fi
  echo "Downloading $version (resumable, progress: ./progress.sh)…"
  curl -fsIL "$url" | awk 'tolower($1) == "content-length:" { size = $2 } END { print size + 0 }' > cache/gradle-bin.size || true
  for attempt in $(seq 1 30); do
    curl -fL --progress-bar --connect-timeout 30 --speed-limit 1024 --speed-time 120 \
      -C - -o cache/gradle-bin.zip.part "$url" && break
    echo "  connection dropped, resuming (attempt $attempt)…"
    sleep 5
  done
  local expected actual
  expected=$(curl -fsL --retry 5 "$url.sha256" || true)
  actual=$(shasum -a 256 cache/gradle-bin.zip.part 2>/dev/null | cut -d' ' -f1 || true)
  if [ -z "$expected" ] || [ "$expected" != "$actual" ]; then
    echo "Gradle checksum mismatch or download incomplete; run ./start.sh again." >&2
    return 1
  fi
  mv cache/gradle-bin.zip.part cache/gradle-bin.zip
  echo "$version" > cache/gradle-bin.version
}

# Build only what is missing (or everything with --pull), one service at a time, so that a service
# that fails to build — e.g. while Docker Hub is unreachable — does not stop the others.
# The build log is kept in build.log for ./progress.sh.
: > build.log
FAILED=""
for service in users moderation catalog collection community; do
  if [ "$PULL" = 1 ] || ! docker image inspect "shelf-$service" > /dev/null 2>&1; then
    if [ "$service" = community ] && ! gradle_dist; then FAILED="$FAILED community"; continue; fi
    echo "Building ${service}… (подробности: tail -f build.log или ./progress.sh)"
    docker compose build "$service" 2>&1 | tee -a build.log > /dev/null || FAILED="$FAILED $service"
  fi
done
READY="db s3 gateway"
for service in users moderation catalog collection community; do
  docker image inspect "shelf-$service" > /dev/null 2>&1 && READY="$READY $service"
done
docker compose up -d --no-build db
until docker compose exec -T db pg_isready -U shelf -q 2>/dev/null; do sleep 2; done
# Databases added after the volume was created, and the schemas of services without a migration runner.
for db in users catalog community collection moderation; do
  docker compose exec -T db psql -U shelf -d postgres -tAc "select 1 from pg_database where datname='$db'" | grep -q 1 \
    || docker compose exec -T db psql -q -U shelf -d postgres -c "create database $db"
done
docker compose exec -T db psql -q -U shelf -d moderation < services/user/moderation-service/migrations/000001_init.sql
if docker image inspect shelf-collection > /dev/null 2>&1; then
  docker run --rm --entrypoint cat shelf-collection /app/migrate.sql | docker compose exec -T db psql -q -U shelf -d collection
fi
docker compose up -d --no-build $READY

if [[ " $READY " == *" catalog "* ]]; then
echo "Waiting for Catalog Service to create its tables…"
for i in $(seq 1 60); do
  if docker compose exec -T db psql -U shelf -d catalog -tAc "select to_regclass('public.catalog_objects')" 2>/dev/null | grep -q catalog_objects; then
    docker compose exec -T db psql -q -U shelf -d catalog < ../Tools/catalog-test-data.sql
    break
  fi
  sleep 3
done
fi

echo
curl -s localhost:8080/api/v1/health && echo "  ← User Service"
curl -s -o /dev/null -w "%{http_code}  ← Catalog Service\n" localhost:8080/api/v1/catalog/categories
curl -s -o /dev/null -w "%{http_code}  ← Community Service\n" localhost:8080/api/v1/communities
curl -s -o /dev/null -w "%{http_code}  ← Collection Service (401 — нужен вход, это нормально)\n" -X POST localhost:8080/api/v1/collections
curl -s -o /dev/null -w "%{http_code}  ← Moderation Service (401 — нужен вход, это нормально)\n" localhost:8080/api/v1/moderation/catalog-submissions
IP=$(ipconfig getifaddr en0 2>/dev/null || echo "<IP Мака>")
echo
echo "Симулятор:  http://localhost:8080/api/v1"
echo "iPhone:     http://$IP:8080/api/v1   (Мак и iPhone в одной Wi-Fi сети)"
if [ -n "$FAILED" ]; then
  echo
  echo "Не собрались:$FAILED (подробности в build.log). Запустите ./start.sh ещё раз позже."
  exit 1
fi
