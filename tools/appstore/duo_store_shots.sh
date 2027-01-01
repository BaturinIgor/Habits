#!/bin/bash
# Скриншоты iPhone Duo для App Store с подписями из captions.tsv: четыре на внутреннем экране, два на внешнем.
# Запускается только в GitHub Actions (appstore-screenshots.yml), после hinge.
# Аргументы: приложение, папка, языки как в captions.tsv (без них все).
set -uo pipefail
APP="$1"; OUT="$2"; shift 2
CAPTIONS=docs/appstore/screenshots/captions.tsv
LANGS=("$@")
[ ${#LANGS[@]} -eq 0 ] && LANGS=(en-US ru de-DE es-ES fr-FR hi id it ja ko pl pt-BR tr zh-Hans)
BUNDLE=com.personal.habits
mkdir -p build/raw
swiftc -O tools/appstore/duo_compose.swift -o build/compose || exit 1
xcrun simctl install "$HINGE_DEVICE" "$APP" || exit 1
xcrun simctl status_bar "$HINGE_DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100 || true
# В приложении тоже утро: питомец не спит. Etc/GMT считает в обратную сторону.
h=$(date -u +%H); n=$(( 9 - 10#$h )); [ "$n" -lt -12 ] && n=$(( n + 24 ))
if [ "$n" -ge 0 ]; then export SIMCTL_CHILD_TZ="Etc/GMT-$n"; else export SIMCTL_CHILD_TZ="Etc/GMT+$(( -n ))"; fi

caption() { # язык, номер, строка подписи (0 или 1)
  python3 - "$CAPTIONS" "$@" <<'P'
import csv, sys
path, lang, num, part = sys.argv[1:]
rows = csv.DictReader((l for l in open(path, encoding="utf-8") if l.strip() and not l.startswith("#")), delimiter="\t")
print(next(r[lang] for r in rows if r["num"] == num).split("|")[int(part)].strip())
P
}
locale_for() {
  case "$1" in
    hi) echo hi_IN ;; ja) echo ja_JP ;; ko) echo ko_KR ;; zh-Hans) echo zh_CN ;;
    *-*) echo "${1/-/_}" ;;
    *) echo "${1}_$(echo "$1" | tr '[:lower:]' '[:upper:]')" ;;
  esac
}
take() { # холст, затем «номер:подпись:экран[:флаг]»
  local canvas="$1"; shift
  for lang in "${LANGS[@]}"; do
    mkdir -p "$OUT/$lang"
    local app_lang="$lang"
    case "$lang" in pt-BR|zh-Hans) ;; *) app_lang="${lang%%-*}" ;; esac
    for item in "$@"; do
      IFS=: read -r n num screen flag <<< "$item"
      local raw="build/raw/$lang-$n.png" ok=""
      for try in 1 2 3; do
        xcrun simctl launch --terminate-running-process "$HINGE_DEVICE" "$BUNDLE" -uitest -design \
          -design-screen "$screen" $flag -AppleLanguages "($app_lang)" -AppleLocale "$(locale_for "$lang")" \
          > /dev/null < /dev/null || exit 1
        sleep $((3 + try * 2))
        hinge screenshot "$raw" < /dev/null > /dev/null || exit 1
        # Изредка симулятор снимает пустой экран: такой файл очень маленький.
        [ "$(stat -f %z "$raw")" -gt 220000 ] && { ok=1; break; }
        echo "$lang $screen: пустой снимок, попытка $try ($(stat -f %z "$raw"))"
      done
      [ -n "$ok" ] || { echo "::error::$lang $screen: экран пустой"; exit 1; }
      build/compose "$raw" "$OUT/$lang/$n-$screen.png" "$(caption "$lang" "$num" 0)" "$(caption "$lang" "$num" 1)" \
        zenhab "$canvas" || exit 1
    done
    echo "$lang: $(ls "$OUT/$lang" | wc -l)"
  done
}
hinge orient portrait || true
hinge open --wait || hinge open --wait || exit 1
# Первый запуск после установки долгий, и экран остаётся белым: прогреваем до съёмки.
xcrun simctl launch "$HINGE_DEVICE" "$BUNDLE" -uitest -design > /dev/null < /dev/null || exit 1
sleep 25
take duo-inner 1:01:today:-design-open 2:05:stats 3:02:pet 4:08:words
hinge close --wait || hinge close --wait || exit 1
take duo-outer 5:01:today 6:02:pet
