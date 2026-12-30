# Скрипты App Store Connect

Всё запускается вручную: Actions -> нужный workflow -> Run workflow. Репозиторий публичный,
поэтому скрипты печатают в лог только ID, статусы и HTTP-коды (без тел ответов, ключей и профилей).

Общие секреты: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (ключ App Store Connect API),
переменная `APP_BUNDLE_ID` (по умолчанию `com.baturinigor.zenhab`).
Зависимости: `pip install -r tools/appstore/requirements.txt`.

| Workflow | Скрипт | Что делает |
|---|---|---|
| App Store | — | Сборка, подпись, загрузка в App Store Connect |
| App Store texts | `asc_whats_new.py` | Создаёт версию, заполняет тексты и «Что нового», прикрепляет сборку |
| App Store provisioning | `asc_provision_watch.py` | Проверяет и создаёт bundle ID, App Groups, iCloud и профили для Apple Watch и расширения уведомлений (секреты не пишет) |
| App Store screenshots | `asc_screenshots.py` | Загружает скриншоты по всем языкам |
| App Store submit | `asc_submit.py` | Проверяет версию и отправляет на ревью |
| App Store offers | `asc_offers.py` | Бесплатная неделя, новогодние promotional offer и offer code для Pro Yearly, сводка цен |
| App Store prices | `asc_prices.py` | Цены месяца, года и покупки навсегда: выше в странах с высоким доходом, прежние в остальных |

Порядок выпуска версии: App Store -> App Store texts (с номером сборки) -> App Store screenshots ->
вручную App Privacy (если менялось) -> App Store submit с `confirm=yes`.

## Роль ключа API

- Профили, bundle ID и сертификаты (provisioning) требуют доступа к Certificates, Identifiers & Profiles.
  Надёжно работает ключ с ролью **Admin**. С ролью App Manager может вернуть 403: тогда нужен Admin-ключ.
- Скриншоты, тексты, отправка на ревью: **Admin** или **App Manager**.

## Расширение уведомлений (семейные группы, 1.7.3)

`HabitsNotifications` запускается на каждый push от iCloud об изменениях в семейной группе: забирает
изменения, снимает повторы напоминаний, обновляет виджет и пишет «Дима отметил…». Ему нужен
bundle ID `<APP_ID>.notifications` с App Groups и iCloud (тот же контейнер `iCloud.<APP_ID>`).

1. Actions -> App Store provisioning (`dry_run` выключен): создаёт bundle ID и включает App Groups и iCloud
   (`--targets all`).
2. API не умеет привязывать группу и контейнер, поэтому один раз вручную: developer.apple.com ->
   Identifiers -> `<APP_ID>.notifications` -> App Groups -> отметить `group.<APP_ID>`; iCloud -> Edit ->
   отметить `iCloud.<APP_ID>` -> Save. Затем запустить provisioning ещё раз: профиль
   «ZenHab Notifications App Store» пересоздастся с группой и контейнером.
3. Сборка App Store сама берёт этот профиль через API (`--targets notifications --install`).

Служебные push (правка привычки, своя отметка с другого устройства) без особого права Apple
показываются тихой строкой в Центре уведомлений. Право `com.apple.developer.usernotifications.filtering`
выдают по заявке: developer.apple.com/contact/request/notification-service. Когда оно появится в профиле,
поставь переменную репозитория `FAMILY_PUSH_FILTERING=1`: такие push станут невидимыми.

## App Store provisioning (часы)

Скрипт `asc_provision_watch.py` (всё идемпотентно):

1. Регистрирует `<APP_ID>.watchkitapp` и `<APP_ID>.watchkitapp.widget` (платформа iOS), если их нет.
2. Включает на них capability App Groups.
3. Находит сертификат Apple Distribution: тот, что лежит в `DIST_CERT_P12`, иначе самый свежий.
4. Создаёт профили App Store «ZenHab Watch App Store» и «ZenHab Watch Widget App Store» или берёт
   существующие, если они действующие, с тем же сертификатом и с группой. Удаляет и пересоздаёт только
   свои непригодные профили (тот же bundle ID и тип App Store: недействительные, истёкшие, без группы,
   на другой сертификат). Профиль, который ещё действует, но истекает меньше чем через 14 дней,
   не удаляется: используется с предупреждением, а после истечения следующий запуск создаст новый.
   Если профиль с таким именем выписан на другой bundle ID или другого типа, скрипт его не трогает
   и останавливается с предупреждением.
5. Дальше по режиму:
   - `--dry-run` — ничего не меняет, показывает план;
   - `--create` — только создаёт недостающее в Apple (так работает workflow);
   - `--install` — для сборки: кладёт оба профиля в `~/Library/MobileDevice/Provisioning Profiles`
     (и в папку Xcode) под именем `<UUID>.mobileprovision` и пишет только их имена в `$GITHUB_ENV`
     (`WATCH_PROFILE_NAME`, `WATCH_WIDGET_PROFILE_NAME`) и `$GITHUB_OUTPUT`
     (`watch_profile_name`, `watch_widget_profile_name`);
   - `--out DIR` — локально записывает `.mobileprovision` в папку;
   - `--store-secrets` — по желанию и только локально: кладёт профили в секреты `PROFILE_WATCH*` через твой `gh`.

Секреты `PROFILE_WATCH` и `PROFILE_WATCH_WIDGET` и токен с правом записи секретов **не нужны**:
сборка берёт или создаёт профили сама при каждом запуске. Workflow «App Store provisioning»
нужен, чтобы заранее проверить (`dry_run`, включён по умолчанию) или создать всё в Apple.

**Ручной шаг: группа App Group.** В App Store Connect API нет способа привязать конкретную группу
к bundle ID, можно только включить capability. Поэтому первый запуск, скорее всего, закончится
предупреждением, и профиль без группы скрипт не установит. Нужно один раз для каждого из двух ID:
developer.apple.com/account/resources/identifiers -> `<APP_ID>.watchkitapp` -> App Groups ->
Configure (или Edit) -> отметить `group.<APP_ID>` -> Continue -> Save. Затем запустить workflow
ещё раз (без `dry_run`): профили пересоздадутся уже с группой.

### Подключение к сборке (appstore.yml в ветке часов)

В main таргетов часов пока нет, поэтому `appstore.yml` здесь не меняется. При слиянии ветки
`claude/project-thread-hdy2nz` шаг «Install certificate and profiles» должен ставить профили часов
из секретов, только если они заданы, а иначе брать их через API:

1. В шаге «Check secrets» убрать `PROFILE_WATCH` и `PROFILE_WATCH_WIDGET` из обязательных.
2. В `env:` шага «Install certificate and profiles» добавить:

```yaml
          ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}
          ASC_ISSUER_ID: ${{ secrets.ASC_ISSUER_ID }}
          ASC_KEY_P8: ${{ secrets.ASC_KEY_P8 }}
```

   (`PROFILE_WATCH`, `PROFILE_WATCH_WIDGET`, `DIST_CERT_P12`, `DIST_CERT_PASSWORD` там уже есть.)
3. Две строки `install_profile "$PROFILE_WATCH" ...` и `install_profile "$PROFILE_WATCH_WIDGET" ...`
   заменить на:

```bash
          if [ -n "${PROFILE_WATCH:-}" ] && [ -n "${PROFILE_WATCH_WIDGET:-}" ]; then
            install_profile "$PROFILE_WATCH" "$APP_ID.watchkitapp" WATCH_PROFILE_NAME
            install_profile "$PROFILE_WATCH_WIDGET" "$APP_ID.watchkitapp.widget" WATCH_WIDGET_PROFILE_NAME
          else
            echo "Секретов PROFILE_WATCH* нет, беру профили часов через App Store Connect API"
            python3 -m venv "$RUNNER_TEMP/asc-venv"
            "$RUNNER_TEMP/asc-venv/bin/pip" install -q -r tools/appstore/requirements.txt
            APP_BUNDLE_ID="$APP_ID" "$RUNNER_TEMP/asc-venv/bin/python" tools/appstore/asc_provision_watch.py --install
          fi
```

`--install` сам пишет `WATCH_PROFILE_NAME` и `WATCH_WIDGET_PROFILE_NAME` в `$GITHUB_ENV`,
поэтому шаги Archive и Export IPA не меняются. Ключу API для этого нужна роль Admin
(см. «Роль ключа API»).

### Локальный запуск на Mac

```bash
pip3 install -r tools/appstore/requirements.txt
export ASC_KEY_ID=... ASC_ISSUER_ID=...
export ASC_KEY_P8="$(cat ~/Downloads/AuthKey_XXXX.p8)"
# необязательно, чтобы профиль был на тот же сертификат, что в секрете DIST_CERT_P12:
# export DIST_CERT_P12="$(base64 -i cert.p12)" DIST_CERT_PASSWORD=...
python3 tools/appstore/asc_provision_watch.py --dry-run                 # посмотреть план
python3 tools/appstore/asc_provision_watch.py --out ~/Desktop/watch-profiles
# по желанию: ещё и положить в секреты репозитория своим gh (нужен gh auth login)
python3 tools/appstore/asc_provision_watch.py --out ~/Desktop/watch-profiles --store-secrets
```

## App Store screenshots

Папка (`dir` в репозитории или zip по ссылке `zip_url`):

```
<dir>/en-US/01.png 02.png ...     iPhone 1320x2868 (make_screenshots.py)
<dir>/en-US/watch/01.png ...      Apple Watch, по желанию
<dir>/ru/...                      имена папок = коды языков, как в docs/appstore/metadata
```

- Тип экрана берётся из размера: 1320x2868, 1290x2796, 1260x2736 -> `APP_IPHONE_67` (в API так
  называется слот iPhone 6.9"; отдельного `APP_IPHONE_69` нет). Часы: 422x514 и 410x502 -> Ultra,
  416x496 -> Series 10, 396x484 -> Series 7, 368x448 -> Series 4.
- Набор, где уже лежат те же файлы в том же порядке (MD5), не трогается. Иначе сначала загружаются
  новые, и только когда Apple их обработала, удаляются старые. При сбое уже загруженные новые
  убираются, и в наборе остаются только старые.
  Если старых и новых вместе больше 10 (лимит набора), старые приходится удалить сначала; при сбое
  скрипт пишет, что набор пустой или неполный, и просит запустить ещё раз.
- Запросы повторяются при 429, 5xx и сетевых ошибках (POST — только при 429, чтобы не создать дубль).
- Если не нашлось ни одной папки языка, скрипт завершается с ошибкой. Внутри zip папка с языками
  ищется сама (общая верхняя папка, `__MACOSX` и скрытые файлы пропускаются, символические ссылки
  запрещены). Если языки нашлись в нескольких папках, берётся первая с предупреждением.
- При 429 пауза берётся из заголовка Retry-After (не больше 60 с).
- Языки без папки пропускаются: App Store покажет скриншоты основного языка.
- По умолчанию `dry_run` включён: только список изменений. `prune` удаляет наборы других размеров
  iPhone/часов (например, старый 6.5"), чтобы везде показывались новые.

Локально: `python3 tools/appstore/asc_screenshots.py --version 1.6 --dir appstore-shots --dry-run`.

## App Store submit

Проверяет: состояние версии, прикреплённую обработанную сборку (и ответ про шифрование),
тексты для всех 14 языков из `docs/appstore/metadata` (описание, ключевые слова, URL поддержки,
«Что нового», название, ссылка на политику), скриншоты iPhone у основного языка и что все
скриншоты обработаны. Затем создаёт (или берёт незавершённую) отправку на ревью, добавляет версию
и отправляет. Незавершённая отправка берётся, только если в ней нет других версий; если там,
например, 1.5, скрипт останавливается и просит убрать её из отправки. Без `confirm=yes` только
проверяет и завершается с ошибкой.

## App Store offers

Скрипт `asc_offers.py` (KAN-170, KAN-124), всё идемпотентно, `dry_run` включён по умолчанию.
Входы `intro`, `promo`, `code` включают шаги; сводка цен печатается всегда.

- **Цены:** у monthly, yearly и lifetime сравнивает территории продажи (availability) с территориями,
  где задана текущая цена, и пишет, где цены нет.
- **intro:** бесплатная неделя (`FREE_TRIAL`, `ONE_WEEK`) для Pro Yearly в каждой территории продажи,
  где её ещё нет. Вводное предложение по правилам Apple получают только новые подписчики группы.
  Если в территории уже другое вводное предложение, скрипт его не трогает и предупреждает.
- **promo:** promotional offer `newyear2027` («New Year 2027 price»), `PAY_UP_FRONT`, `ONE_YEAR`.
  Приложение только читает его цену (`NewYearOffer.priceOfferID`).
- **code:** offer code `NEWYEAR2027` с теми же условиями, для new, existing и expired,
  `STACK_WITH_INTRO_OFFERS`, и custom code `NEWYEAR2027` на 10000 погашений до 2027-01-11
  (Apple гасит код в 00:00 PT в день expirationDate, поэтому 10.01 код работает весь день).
  Дату у custom code поменять нельзя: API принимает в PATCH только `active`. Если у активной партии
  другая дата, скрипт заводит новую партию с той же строкой и деактивирует старую.

Цена со скидкой в каждой территории: ближайшая price point не выше половины текущей цены yearly.
Уже заведённые предложения (по `offerCode`, имени offer code и custom code) пропускаются, поэтому
после успешного запуска следующий `dry_run` пишет «план пустой». Условия задаются константами в
начале скрипта и должны совпадать с `Habits/Features/NewYearOffer.swift` и `HabitsTests/Habits.storekit`.

## App Store prices

Скрипт `asc_prices.py`, `dry_run` включён по умолчанию, в pull request идёт только пробный прогон.
Цены в США заданы в `TARGET` (месяц $2.99, год $24.99, навсегда $49.99), список стран, где цена
поднимается, в `RAISE`. В этих странах ставится цена, которую Apple считает равной американской.
В остальных территориях цена не меняется; Турция, Казахстан, Бразилия и Индия названы в `MUST_KEEP`.

- **Подписки:** цена создаётся с `preserveCurrentPrice`, нынешние подписчики платят по-старому.
  Перед записью скрипт спрашивает Apple (price change preview) и меняет только там, где ответ
  `INCREASE_PRESERVABLE`. Месячная меняется с `MONTHLY_START` (цену без даты начала Apple у одобренной подписки не принимает), годовая с `YEARLY_START` (после новогодней акции).
  Запланированную цену до её начала можно удалить, действующую удалить нельзя: только назначить новую.
- **Навсегда:** расписание цен заменяется целиком, в каждой территории цена ручная.
- Цену скрипт не понижает. Повторный запуск пишет «план пустой».

## Что остаётся вручную

- **App Privacy** («Конфиденциальность приложения»): публичного API нет. Ответы см. в
  `docs/appstore/privacy-and-rating.md`, опубликовать в App Store Connect -> App Privacy -> Publish.
  Скрипт отправки об этом только предупреждает.
- **Привязка App Group** к bundle ID часов (см. выше), один раз.
- Подключение `--install` к `appstore.yml` при слиянии ветки часов (сниппет выше).
- Встроенные покупки, которые отправляются впервые, выбираются на странице версии
  (In-App Purchases) — см. `docs/appstore/in-app-purchases.md`.
- Ответ про экспортное шифрование, если в сборке нет `ITSAppUsesNonExemptEncryption`.

## Тесты

```bash
python3 -m unittest discover -s tools/appstore/tests -v
```

Настоящий API не вызывается: HTTP подменён, проверяются тела запросов и решения
(переиспользовать / пересоздать / пропустить). Тесты запускаются в workflow Tests (job `appstore-tools`).
