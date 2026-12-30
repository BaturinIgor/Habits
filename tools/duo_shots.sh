#!/bin/bash
# Снимки экранов на симуляторе iPhone Duo в разных положениях.
# Запускается только в GitHub Actions (workflow duo.yml).
# Аргументы: приложение, папка для снимков, файл со списком экранов, язык.
set -uo pipefail
APP="$1"; OUT="$2"; LIST="$3"; LANG_CODE="${4:-en}"
BUNDLE=com.personal.habits
mkdir -p "$OUT"
xcrun simctl install "$HINGE_DEVICE" "$APP" || exit 1
xcrun simctl status_bar "$HINGE_DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100 || true

failed=0
shoot() { # имя снимка, экран
  xcrun simctl launch --terminate-running-process "$HINGE_DEVICE" "$BUNDLE" \
    -uitest -design -design-screen "$2" -AppleLanguages "($LANG_CODE)" -AppleLocale en_US > /dev/null || { failed=$((failed+1)); return; }
  sleep 4
  hinge screenshot "$OUT/$1.png" || failed=$((failed+1))
}

for pose in closed open open-turned book; do
  case "$pose" in
    closed) angle=0; orient=portrait ;;
    open) angle=180; orient=portrait ;;
    open-turned) angle=180; orient=landscape-left ;;
    book) angle=110; orient=portrait ;;
  esac
  echo "== $pose"
  xcrun simctl launch "$HINGE_DEVICE" "$BUNDLE" -uitest -design > /dev/null || true
  hinge "$angle" --wait || hinge "$angle" --wait || { echo "::warning::$pose: fold not confirmed"; failed=$((failed+1)); }
  hinge orient "$orient" || echo "::warning::$pose: orientation not confirmed"
  hinge posture || true
  while read -r screen; do shoot "$screen-$pose" "$screen" < /dev/null; done < <(sed 's/#.*//' "$LIST" | tr -d ' ' | grep -v '^$')
done
echo "failed: $failed"
[ "$(ls "$OUT"/*.png 2>/dev/null | wc -l)" -gt 0 ]
