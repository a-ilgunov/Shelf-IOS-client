#!/bin/bash
# Shows how far the stand build has got: ./progress.sh  (reads build.log written by start.sh)
cd "$(dirname "$0")"
LOG=${1:-build.log}
[ -e "$LOG" ] || { echo "Нет $LOG: сборка ещё не запускалась (./start.sh)"; exit 1; }

echo "Скачивание образов (слои больше 5 МБ):"
grep -oE 'sha256:[0-9a-f]{12}[0-9a-f]* [0-9.]+[kMG]?B / [0-9.]+[kMG]?B [0-9.]+s' "$LOG" | awk '
function mb(v,  u, n) { u = v; sub(/[0-9.]+/, "", u); n = v + 0
  if (u == "kB") return n / 1024; if (u == "GB") return n * 1024; if (u == "B") return n / 1048576; return n }
{ id = substr($1, 8, 12); got[id] = mb($2); total[id] = mb($4); t = $5; sub(/s$/, "", t); secs[id] = t + 0 }
END {
  shown = 0
  for (id in total) {
    if (total[id] < 5) continue
    shown = 1
    if (got[id] >= total[id]) { printf "  %s  %4.0f МБ  готово\n", id, total[id]; continue }
    speed = got[id] / (secs[id] > 0 ? secs[id] : 1)
    left = (total[id] - got[id]) / (speed > 0 ? speed : 0.001)
    printf "  %s  %4.0f из %4.0f МБ (%2.0f%%), ~%.0f КБ/с, осталось ~%d мин\n", id, got[id], total[id], 100 * got[id] / total[id], speed * 1024, left / 60 + 1
  }
  if (!shown) print "  нечего скачивать или скачивание ещё не началось"
}'

echo
echo "Community (Gradle):"
if [ -f cache/gradle-bin.zip.part ] && [ ! -f cache/gradle-bin.zip ]; then
  got=$(stat -f %z cache/gradle-bin.zip.part)
  total=$(cat cache/gradle-bin.size 2>/dev/null || echo 0)
  if [ "$total" -gt 0 ] 2>/dev/null; then
    echo "  скачивается Gradle на Мак: $((got / 1048576)) из $((total / 1048576)) МБ ($((got * 100 / total))%)"
  else
    echo "  скачивается Gradle на Мак: $((got / 1048576)) МБ"
  fi
fi
STEP=$(grep -oE '^#[0-9]+ \[[^]]*\] RUN (chmod \+x gradlew|--mount=type=cache)' "$LOG" | tail -1 | cut -d' ' -f1)
if [ -z "$STEP" ]; then
  echo "  сборка ещё не началась"
elif grep -qE "^$STEP DONE" "$LOG"; then
  echo "  собран"
elif grep -qE "^$STEP ERROR" "$LOG"; then
  echo "  ошибка сборки, см. $LOG"
else
  echo "  Gradle готов, идёт сборка: скачиваются зависимости и компиляция"
  LAST=$(grep -E "^$STEP [0-9.]+ " "$LOG" | tail -1 | cut -d' ' -f3- | cut -c1-100)
  [ -n "$LAST" ] && echo "  последняя строка: $LAST"
fi

echo
echo "Сервисы (через шлюз localhost:8080):"
UP=0
check() {
  code=$(curl -s -o /dev/null -m 3 -w "%{http_code}" "http://localhost:8080/api/v1/$2")
  case $code in 2*|4*) echo "  ✅ $1"; UP=$((UP + 1));; 000) echo "  ⏳ $1 — шлюз не запущен";; *) echo "  ⏳ $1 — ещё собирается ($code)";; esac
}
check "User Service" health
check "Catalog" catalog/categories
check "Community" communities

if [ "$UP" = 3 ]; then echo; echo "Стенд полностью запущен."; fi
