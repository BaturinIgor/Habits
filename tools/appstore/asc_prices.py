#!/usr/bin/env python3
"""Цены Pro в App Store Connect: поднять в странах с высоким доходом, в остальных не трогать.

Решение владельца от 31.12.2026: в США месяц $2.99, год $24.99, навсегда $49.99. В странах из RAISE
ставится цена, которую Apple считает равной американской (equalizations). Во всех остальных
территориях (Турция, Казахстан, Бразилия, Индия и другие) цена остаётся прежней.

- Подписки: новая цена создаётся отдельно в каждой территории с `preserveCurrentPrice`, поэтому
  нынешние подписчики продолжают платить по-старому. До этого Apple спрашивают через
  subscriptionPriceChangePreviews, и территория меняется, только если ответ INCREASE_PRESERVABLE.
- Годовая меняется с YEARLY_START, после новогодней акции (`NewYearOffer.lastDay`): её экран
  зачёркивает обычную цену рядом с «−50%», и обычная цена не должна вырасти посреди акции.
  Запланированную цену до её начала можно удалить в App Store Connect.
- Покупка навсегда: расписание цен заменяется целиком. Базовая территория USA, в каждой территории
  цена задана вручную: в RAISE новая, в остальных та же price point, что была.
- Цену никогда не понижаем: где пересчитанная цена не выше текущей, территория пропускается.

Повторный запуск ничего не меняет: где новая цена уже стоит или запланирована, территория
пропускается. Репозиторий публичный: печатаем только ID, цены, HTTP-коды и коды ошибок Apple.

Переменные окружения: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, APP_BUNDLE_ID.

    python3 tools/appstore/asc_prices.py --dry-run
    python3 tools/appstore/asc_prices.py --apply
"""
import argparse
import base64
import datetime as dt
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_offers as offers  # noqa: E402
from asc_common import DEFAULT_BUNDLE_ID, ApiError, Client, find_app  # noqa: E402

BASE = "USA"
TARGET = {"monthly": "2.99", "yearly": "24.99", "lifetime": "49.99"}
# Первый день новой цены годовой подписки. Акция идёт по 10.01 по местному времени человека,
# поэтому берём 12.01: к этому дню она закончилась в любом часовом поясе.
YEARLY_START = "2027-01-12"
# У одобренной подписки Apple не принимает цену без даты начала (409 STATE_ERROR), поэтому
# месячная меняется с ближайшей даты.
MONTHLY_START = "2027-01-01"
START = {"monthly": MONTHLY_START, "yearly": YEARLY_START}

# Где поднимаем: США и Канада, Евросоюз, Великобритания, Швейцария, Норвегия, Исландия,
# богатые страны Азии и Океании, Израиль и страны Персидского залива.
RAISE = frozenset("""
    USA CAN
    AUT BEL BGR HRV CYP CZE DNK EST FIN FRA DEU GRC HUN IRL ITA LVA LTU LUX MLT NLD POL PRT ROU SVK SVN ESP SWE
    GBR CHE NOR ISL
    JPN KOR TWN HKG MAC SGP AUS NZL
    ISR ARE SAU QAT KWT BHR OMN
""".split())
# Страны, которые владелец назвал прямо: здесь цена не меняется никогда.
MUST_KEEP = ("TUR", "KAZ", "BRA", "IND")
assert not RAISE & set(MUST_KEEP)

PRESERVABLE = "INCREASE_PRESERVABLE"


# ---------- чистая логика (юнит-тесты) ----------

def find_point(points, price):
    """ID price point с точно такой ценой. points: [(id, customerPrice)]."""
    want = offers.dec(price)
    for pid, value in points:
        if offers.dec(value) == want:
            return pid
    return None


def point_territory(point):
    """Территория price point: из связи territory, иначе из самого ID (base64 от JSON с ключом t)."""
    terr = ((((point.get("relationships") or {}).get("territory") or {}).get("data")) or {}).get("id")
    if terr:
        return terr
    raw = point.get("id") or ""
    try:
        return json.loads(base64.urlsafe_b64decode(raw + "=" * (-len(raw) % 4))).get("t")
    except (ValueError, AttributeError):
        return None


def points_by_territory(points):
    """{территория: (id, customerPrice)} из ответа equalizations."""
    result = {}
    for p in points:
        terr = point_territory(p)
        if terr:
            result[terr] = (p["id"], (p.get("attributes") or {}).get("customerPrice"))
    return result


def scheduled_prices(prices, included, today):
    """{территория: (startDate, price_point_id, customerPrice)} для цен, которые начнутся позже сегодня."""
    points = {i["id"]: (i.get("attributes") or {}).get("customerPrice")
              for i in included if i["type"] == "subscriptionPricePoints"}
    result = {}
    for p in prices:
        start = (p.get("attributes") or {}).get("startDate")
        if not start or start <= today:
            continue
        rel = p.get("relationships") or {}
        terr = ((rel.get("territory") or {}).get("data") or {}).get("id")
        point = ((rel.get("subscriptionPricePoint") or {}).get("data") or {}).get("id")
        if terr and point:
            result[terr] = (start, point, points.get(point))
    return result


def plan_type(prices):
    """planType для новой цены: UPFRONT, если Apple показывает его у нынешних цен, иначе None
    (поле не передаём). Цены с планом MONTHLY (оплата по месяцам при обязательстве на год) не трогаем."""
    for p in prices:
        if (p.get("attributes") or {}).get("planType") == "UPFRONT":
            return "UPFRONT"
    return None


def is_higher(new_price, old_price):
    new, old = offers.dec(new_price), offers.dec(old_price)
    return new is not None and old is not None and new > old


def plan_subscription(current, scheduled, equalized, sale):
    """Где менять цену подписки. current и equalized: {терр: (point_id, цена)}, scheduled:
    {терр: (дата, point_id, цена)}, sale: территории продажи.
    Возвращает dict: change=[(терр, старая цена, point_id, новая цена)], done=[терр], not_higher=[терр],
    conflict=[терр] (запланирована другая цена), missing=[терр] (нет текущей или пересчитанной цены)."""
    result = {"change": [], "done": [], "not_higher": [], "conflict": [], "missing": []}
    for t in sorted(RAISE & set(sale)):
        cur, new, later = current.get(t), equalized.get(t), scheduled.get(t)
        if not cur or not new:
            result["missing"].append(t)
        elif cur[0] == new[0] or (later and later[1] == new[0]):
            result["done"].append(t)
        elif later:
            result["conflict"].append(t)
        elif not is_higher(new[1], cur[1]):
            result["not_higher"].append(t)
        else:
            result["change"].append((t, cur[1], new[0], new[1]))
    return result


def keep_preservable(changes, preview):
    """Оставляет только территории, где Apple подтвердил рост цены с сохранением для подписчиков.
    preview: {терр: changeType} или None, если предпросмотр не удался (тогда ничего не отсеиваем).
    Возвращает (changes, [(терр, changeType)] отсеянных)."""
    if preview is None:
        return list(changes), []
    kept = [c for c in changes if preview.get(c[0]) == PRESERVABLE]
    dropped = [(c[0], preview.get(c[0]) or "NO_ANSWER") for c in changes if preview.get(c[0]) != PRESERVABLE]
    return kept, dropped


def plan_lifetime(current, equalized, target_point):
    """Новое расписание покупки навсегда. current и equalized: {терр: (point_id, цена)}.
    Возвращает (manual {терр: point_id} для всех территорий с ценой, change [(терр, старая, новая)],
    not_higher [терр])."""
    manual, change, not_higher = {}, [], []
    for t in sorted(set(current) | {BASE}):
        cur = current.get(t)
        new = (target_point, TARGET["lifetime"]) if t == BASE else equalized.get(t)
        if t in RAISE and new and (not cur or cur[0] != new[0]):
            if cur and not is_higher(new[1], cur[1]):
                not_higher.append(t)
                manual[t] = cur[0]
            else:
                manual[t] = new[0]
                change.append((t, cur[1] if cur else None, new[1]))
        elif cur:
            manual[t] = cur[0]
    return manual, change, not_higher


def check_untouched(label, changed):
    """Страховка перед записью: меняем только RAISE и никогда MUST_KEEP."""
    outside = sorted(set(changed) - RAISE)
    if outside or set(changed) & set(MUST_KEEP):
        raise SystemExit(f"::error::{label}: в плане территории вне списка: {', '.join(outside)}")


def price_payload(sub_id, territory, point_id, start, plan=None):
    attrs = {"startDate": start, "preserveCurrentPrice": True}
    if plan:
        attrs["planType"] = plan
    return {"data": {"type": "subscriptionPrices", "attributes": attrs, "relationships": {
        "subscription": {"data": {"type": "subscriptions", "id": sub_id}},
        "territory": {"data": {"type": "territories", "id": territory}},
        "subscriptionPricePoint": {"data": {"type": "subscriptionPricePoints", "id": point_id}}}}}


def preview_payload(sub_id, changes, start):
    return {"data": {"type": "subscriptionPriceChangePreviews", "attributes": {"proposedChanges": [
        {"territoryId": t, "startDate": start, "basePricePointId": point} for t, _old, point, _new in changes]},
        "relationships": {"subscription": {"data": {"type": "subscriptions", "id": sub_id}}}}}


def schedule_payload(iap_id, manual):
    """Расписание цен покупки целиком: по одной ручной цене на территорию, все действуют сразу."""
    refs, included = [], []
    for i, (_terr, point_id) in enumerate(sorted(manual.items())):
        local = f"${{p{i}}}"
        refs.append({"type": "inAppPurchasePrices", "id": local})
        included.append({"type": "inAppPurchasePrices", "id": local, "attributes": {"startDate": None},
                         "relationships": {
                             "inAppPurchaseV2": {"data": {"type": "inAppPurchases", "id": iap_id}},
                             "inAppPurchasePricePoint": {"data": {"type": "inAppPurchasePricePoints",
                                                                  "id": point_id}}}})
    return {"data": {"type": "inAppPurchasePriceSchedules", "relationships": {
        "inAppPurchase": {"data": {"type": "inAppPurchases", "id": iap_id}},
        "baseTerritory": {"data": {"type": "territories", "id": BASE}},
        "manualPrices": {"data": refs}}}, "included": included}


# ---------- чтение App Store Connect ----------

EQUALIZATION_FIELDS = "customerPrice,territory"


def read_subscription(client, label, sub, today):
    sid = sub["id"]
    sale, _ = offers.territories_of(client, f"/subscriptions/{sid}/subscriptionAvailability",
                                    "/subscriptionAvailabilities/{id}/availableTerritories", label)
    data, inc = client.get_all(f"/subscriptions/{sid}/prices", {"include": "subscriptionPricePoint,territory"})
    current = offers.current_prices(data, inc, today)
    target = find_point(offers.price_points(client, sid, BASE), TARGET[label])
    if not target:
        raise SystemExit(f"::error::{label}: в {BASE} нет price point {TARGET[label]}")
    points, _ = client.get_all(f"/subscriptionPricePoints/{target}/equalizations",
                               {"include": "territory", "fields[subscriptionPricePoints]": EQUALIZATION_FIELDS})
    equalized = points_by_territory(points)
    equalized[BASE] = (target, TARGET[label])
    return {"id": sid, "sale": sale if sale is not None else set(current), "current": current,
            "scheduled": scheduled_prices(data, inc, today), "equalized": equalized,
            "plan_type": plan_type(data)}


def read_lifetime(client, iap, today):
    iid = iap["id"]
    current = offers.lifetime_prices(client, iid, today)
    points, _ = client.get_all(f"{offers.API_V2}/inAppPurchases/{iid}/pricePoints",
                               {"filter[territory]": BASE, "fields[inAppPurchasePricePoints]": "customerPrice"})
    target = find_point([(p["id"], (p.get("attributes") or {}).get("customerPrice")) for p in points],
                        TARGET["lifetime"])
    if not target:
        raise SystemExit(f"::error::lifetime: в {BASE} нет price point {TARGET['lifetime']}")
    points, _ = client.get_all(f"/inAppPurchasePricePoints/{target}/equalizations",
                               {"include": "territory", "fields[inAppPurchasePricePoints]": EQUALIZATION_FIELDS})
    return {"id": iid, "current": current, "equalized": points_by_territory(points), "target": target}


def preview(client, sub_id, changes, start):
    """{терр: changeType} от Apple или None, если предпросмотр не ответил."""
    if not changes:
        return {}
    try:
        r = client.call("POST", "/subscriptionPriceChangePreviews", json=preview_payload(sub_id, changes, start))
    except ApiError as e:
        print(f"::warning::предпросмотр Apple не ответил ({e}); сверяю только по ценам")
        return None
    results = ((r.get("data") or {}).get("attributes") or {}).get("changeResults") or []
    return {x.get("territoryId"): x.get("changeType") for x in results}


# ---------- main ----------

def kept_line(current, currency):
    return ", ".join(offers.fmt(t, current[t][1], currency) for t in MUST_KEEP if t in current)


def show_subscription(label, sub, info, todo, dropped, currency):
    when = f"с {START[label]}" if START[label] else "сразу"
    print(f"== {label} {sub['attributes'].get('productId')} ({info['id']}), "
          f"территорий продажи {len(info['sale'])}, planType {info['plan_type']}")
    print(f"  поднять {when} в {len(todo['change'])} территориях:")
    for t, old, _point, new in todo["change"]:
        print(f"    {t}: {old} -> {new} {currency.get(t, '')}")
    if todo["done"]:
        print(f"  новая цена уже стоит или запланирована: {', '.join(todo['done'])}")
    for t, kind in dropped:
        print(f"::warning::{label} {t}: Apple ответил {kind}, территорию не трогаю")
    if todo["not_higher"]:
        print(f"::warning::{label}: пересчитанная цена не выше текущей, не трогаю: {', '.join(todo['not_higher'])}")
    if todo["conflict"]:
        print(f"::warning::{label}: уже запланирована другая цена, не трогаю: {', '.join(todo['conflict'])}")
    if todo["missing"]:
        print(f"::warning::{label}: нет текущей или пересчитанной цены: {', '.join(todo['missing'])}")
    touched = {c[0] for c in todo["change"]} | set(todo["done"])
    print(f"  без изменений: {len(set(info['current']) - touched)} территорий, "
          f"среди них {kept_line(info['current'], currency)}")


def main():
    p = argparse.ArgumentParser()
    mode = p.add_mutually_exclusive_group(required=True)
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--apply", action="store_true")
    args = p.parse_args()

    client = Client()
    today = dt.date.today().isoformat()
    app = find_app(client, os.environ.get("APP_BUNDLE_ID") or DEFAULT_BUNDLE_ID)
    products = dict(zip(("monthly", "yearly", "lifetime"), offers.find_products(client, app["id"])))
    for label, item in products.items():
        if not item:
            raise SystemExit(f"::error::товар .pro.{label} не найден")
    currency = offers.territory_currency(client)

    subs = {}
    for label in ("monthly", "yearly"):
        info = read_subscription(client, label, products[label], today)
        todo = plan_subscription(info["current"], info["scheduled"], info["equalized"], info["sale"])
        todo["change"], dropped = keep_preservable(
            todo["change"], preview(client, info["id"], todo["change"], START[label]))
        check_untouched(label, [c[0] for c in todo["change"]])
        show_subscription(label, products[label], info, todo, dropped, currency)
        subs[label] = (info, todo)

    life = read_lifetime(client, products["lifetime"], today)
    manual, life_change, life_not_higher = plan_lifetime(life["current"], life["equalized"], life["target"])
    check_untouched("lifetime", [c[0] for c in life_change])
    moved = sorted(t for t, v in life["current"].items() if manual.get(t) != v[0] and t not in RAISE)
    if moved:
        raise SystemExit(f"::error::lifetime: план меняет цену вне списка: {', '.join(moved)}")
    print(f"== lifetime {products['lifetime']['attributes'].get('productId')} ({life['id']}), "
          f"территорий с ценой {len(life['current'])}")
    print(f"  поднять сразу в {len(life_change)} территориях:")
    for t, old, new in life_change:
        print(f"    {t}: {old} -> {new} {currency.get(t, '')}")
    if life_not_higher:
        print(f"::warning::lifetime: пересчитанная цена не выше текущей, не трогаю: {', '.join(life_not_higher)}")
    print(f"  без изменений: {len(manual) - len(life_change)} территорий, "
          f"среди них {kept_line(life['current'], currency)}")

    total = sum(len(todo["change"]) for _info, todo in subs.values()) + len(life_change)
    if not total:
        print("ИТОГ: план пустой, новые цены уже стоят")
        return
    if args.dry_run:
        print(f"ИТОГ: пробный прогон, изменений в плане {total}, ничего не записано")
        return

    errors = []
    print("== Меняю")
    for label, (info, todo) in subs.items():
        made = 0
        for t, _old, point, _new in todo["change"]:
            try:
                client.call("POST", "/subscriptionPrices",
                            json=price_payload(info["id"], t, point, START[label], info["plan_type"]))
                made += 1
            except ApiError as e:
                errors.append(f"{label} {t}: {e}")
                print(f"  ✗ {label} {t}: {e}")
        print(f"  {label}: создано {made} из {len(todo['change'])}")
    if life_change:
        try:
            client.call("POST", "/inAppPurchasePriceSchedules", json=schedule_payload(life["id"], manual))
            print(f"  ✓ lifetime: расписание заменено, ручных цен {len(manual)}")
        except ApiError as e:
            errors.append(f"lifetime: {e}")
            print(f"  ✗ lifetime: {e}")

    print("== Проверяю")
    for label, (info, todo) in subs.items():
        data, inc = client.get_all(f"/subscriptions/{info['id']}/prices",
                                   {"include": "subscriptionPricePoint,territory"})
        seen = {}
        for price in data:
            rel = price.get("relationships") or {}
            terr = ((rel.get("territory") or {}).get("data") or {}).get("id")
            seen.setdefault(terr, set()).add(((rel.get("subscriptionPricePoint") or {}).get("data") or {}).get("id"))
        ok = [t for t, _old, point, _new in todo["change"] if point in seen.get(t, ())]
        print(f"  {label}: новая цена видна в {len(ok)} из {len(todo['change'])} территорий")
        if len(ok) != len(todo["change"]):
            errors.append(f"{label}: новая цена видна не везде")
    if life_change:
        now = offers.lifetime_prices(client, life["id"], today)
        ok = [t for t in manual if (now.get(t) or (None,))[0] == manual[t]]
        print(f"  lifetime: цена совпадает с планом в {len(ok)} из {len(manual)} территорий")
        if len(ok) != len(manual):
            wrong = sorted(set(manual) - set(ok))
            errors.append(f"lifetime: цена не совпала в {', '.join(wrong[:20])}")
    if errors:
        for e in errors:
            print(f"::error::{e}")
        sys.exit(1)
    print("ИТОГ: цены изменены и проверены")


if __name__ == "__main__":
    main()
