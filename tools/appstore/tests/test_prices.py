"""Тесты asc_prices: где меняем цену, где не трогаем, и тела запросов."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import asc_prices as prices  # noqa: E402

TODAY = "2026-12-31"


def sub_price(terr, point, start=None, plan=None):
    return {"id": f"{terr}-{point}", "attributes": {"startDate": start, "planType": plan}, "relationships": {
        "territory": {"data": {"id": terr}}, "subscriptionPricePoint": {"data": {"id": point}}}}


def point(pid, value):
    return {"type": "subscriptionPricePoints", "id": pid, "attributes": {"customerPrice": value}}


class Lists(unittest.TestCase):
    def test_named_countries_are_never_raised(self):
        for t in prices.MUST_KEEP + ("RUS", "BLR", "UKR", "UZB"):
            self.assertNotIn(t, prices.RAISE)

    def test_base_and_paying_countries_are_raised(self):
        for t in ("USA", "JPN", "DEU", "POL", "GBR"):
            self.assertIn(t, prices.RAISE)

    def test_codes_are_three_letters_without_duplicates(self):
        self.assertTrue(all(len(t) == 3 and t.isupper() for t in prices.RAISE))
        self.assertEqual(len(prices.RAISE), 48)


class Points(unittest.TestCase):
    def test_find_point_matches_exact_price(self):
        pts = [("a", "2.49"), ("b", "2.99"), ("c", "29.99")]
        self.assertEqual(prices.find_point(pts, "2.99"), "b")
        self.assertEqual(prices.find_point(pts, "2.990"), "b")
        self.assertIsNone(prices.find_point(pts, "3.99"))

    def test_territory_from_relationship_or_id(self):
        rel = {"id": "x", "relationships": {"territory": {"data": {"id": "JPN"}}}}
        self.assertEqual(prices.point_territory(rel), "JPN")
        # ID из примера Apple: base64 от {"s":"6447497832","t":"CAN","p":"10142"}
        self.assertEqual(prices.point_territory({"id": "eyJzIjoiNjQ0NzQ5NzgzMiIsInQiOiJDQU4iLCJwIjoiMTAxNDIifQ"}), "CAN")
        self.assertIsNone(prices.point_territory({"id": "not-base64-json"}))

    def test_points_by_territory(self):
        data = [{"id": "p1", "attributes": {"customerPrice": "500"},
                 "relationships": {"territory": {"data": {"id": "JPN"}}}}]
        self.assertEqual(prices.points_by_territory(data), {"JPN": ("p1", "500")})

    def test_scheduled_prices_are_only_future_ones(self):
        data = [sub_price("USA", "old"), sub_price("USA", "new", "2027-01-12"), sub_price("DEU", "past", "2026-11-01")]
        inc = [point("old", "12.99"), point("new", "24.99"), point("past", "12.99")]
        self.assertEqual(prices.scheduled_prices(data, inc, TODAY), {"USA": ("2027-01-12", "new", "24.99")})

    def test_plan_type(self):
        self.assertIsNone(prices.plan_type([sub_price("USA", "a")]))
        self.assertEqual(prices.plan_type([sub_price("USA", "a", plan="UPFRONT")]), "UPFRONT")
        self.assertIsNone(prices.plan_type([sub_price("USA", "a", plan="MONTHLY")]))


class Subscription(unittest.TestCase):
    current = {"USA": ("u1", "1.99"), "DEU": ("d1", "1.99"), "JPN": ("j1", "300"), "TUR": ("t1", "99.99"),
               "KAZ": ("k1", "990"), "POL": ("p1", "9.99"), "CHE": ("c3", "3.00")}
    equalized = {"USA": ("u2", "2.99"), "DEU": ("d2", "2.99"), "JPN": ("j2", "500"), "TUR": ("t2", "149.99"),
                 "KAZ": ("k2", "1490"), "POL": ("p2", "14.99"), "CHE": ("c2", "3.00")}

    def test_raises_only_listed_territories(self):
        todo = prices.plan_subscription(self.current, {}, self.equalized, set(self.current))
        self.assertEqual([c[0] for c in todo["change"]], ["DEU", "JPN", "POL", "USA"])
        self.assertEqual(todo["change"][0], ("DEU", "1.99", "d2", "2.99"))
        self.assertEqual(todo["not_higher"], ["CHE"])

    def test_skips_done_scheduled_and_conflicts(self):
        current = dict(self.current, USA=("u2", "2.99"))
        scheduled = {"DEU": ("2027-01-12", "d2", "2.99"), "JPN": ("2027-02-01", "j9", "400")}
        todo = prices.plan_subscription(current, scheduled, self.equalized, set(current))
        self.assertEqual(todo["done"], ["DEU", "USA"])
        self.assertEqual(todo["conflict"], ["JPN"])
        self.assertEqual([c[0] for c in todo["change"]], ["POL"])

    def test_skips_territories_not_on_sale_or_without_price(self):
        todo = prices.plan_subscription(self.current, {}, self.equalized, {"USA", "FRA"})
        self.assertEqual([c[0] for c in todo["change"]], ["USA"])
        self.assertEqual(todo["missing"], ["FRA"])

    def test_preview_drops_what_apple_does_not_call_an_increase(self):
        changes = [("DEU", "1.99", "d2", "2.99"), ("JPN", "300", "j2", "500"), ("USA", "1.99", "u2", "2.99")]
        kept, dropped = prices.keep_preservable(changes, {"DEU": "INCREASE_PRESERVABLE", "JPN": "NO_CHANGE"})
        self.assertEqual([c[0] for c in kept], ["DEU"])
        self.assertEqual(dropped, [("JPN", "NO_CHANGE"), ("USA", "NO_ANSWER")])
        self.assertEqual(prices.keep_preservable(changes, None), (changes, []))

    def test_guard_refuses_territories_outside_the_list(self):
        prices.check_untouched("monthly", ["USA", "DEU"])
        with self.assertRaises(SystemExit):
            prices.check_untouched("monthly", ["USA", "TUR"])

    def test_price_payload_preserves_current_subscribers(self):
        body = prices.price_payload("S1", "DEU", "d2", "2027-01-12", "UPFRONT")["data"]
        self.assertEqual(body["attributes"], {"startDate": "2027-01-12", "preserveCurrentPrice": True,
                                              "planType": "UPFRONT"})
        self.assertEqual(body["relationships"]["territory"]["data"]["id"], "DEU")
        self.assertEqual(body["relationships"]["subscriptionPricePoint"]["data"]["id"], "d2")
        now = prices.price_payload("S1", "DEU", "d2", None)["data"]["attributes"]
        self.assertEqual(now, {"startDate": None, "preserveCurrentPrice": True})

    def test_preview_payload(self):
        body = prices.preview_payload("S1", [("DEU", "1.99", "d2", "2.99")], None)["data"]
        self.assertEqual(body["attributes"]["proposedChanges"],
                         [{"territoryId": "DEU", "startDate": None, "basePricePointId": "d2"}])
        self.assertEqual(body["relationships"]["subscription"]["data"]["id"], "S1")


class Lifetime(unittest.TestCase):
    current = {"USA": ("u1", "24.99"), "DEU": ("d1", "24.99"), "TUR": ("t1", "899.99"), "IND": ("i1", "2499"),
               "NOR": ("n9", "999")}
    equalized = {"DEU": ("d2", "49.99"), "TUR": ("t2", "1799.99"), "IND": ("i2", "4999"), "NOR": ("n2", "599")}

    def test_new_price_only_in_listed_territories(self):
        manual, change, not_higher = prices.plan_lifetime(self.current, self.equalized, "u2")
        self.assertEqual(manual, {"USA": "u2", "DEU": "d2", "TUR": "t1", "IND": "i1", "NOR": "n9"})
        self.assertEqual(change, [("DEU", "24.99", "49.99"), ("USA", "24.99", "49.99")])
        self.assertEqual(not_higher, ["NOR"])

    def test_second_run_changes_nothing(self):
        current = dict(self.current, USA=("u2", "49.99"), DEU=("d2", "49.99"))
        manual, change, _ = prices.plan_lifetime(current, self.equalized, "u2")
        self.assertEqual(change, [])
        self.assertEqual(manual, {t: v[0] for t, v in current.items()})

    def test_schedule_payload_lists_every_territory_once(self):
        body = prices.schedule_payload("I1", {"USA": "u2", "TUR": "t1"})
        rel = body["data"]["relationships"]
        self.assertEqual(rel["baseTerritory"]["data"]["id"], "USA")
        self.assertEqual(rel["inAppPurchase"]["data"], {"type": "inAppPurchases", "id": "I1"})
        self.assertEqual([r["id"] for r in rel["manualPrices"]["data"]], [i["id"] for i in body["included"]])
        self.assertEqual(sorted(i["relationships"]["inAppPurchasePricePoint"]["data"]["id"]
                                for i in body["included"]), ["t1", "u2"])
        self.assertTrue(all(i["attributes"] == {"startDate": None} for i in body["included"]))


if __name__ == "__main__":
    unittest.main()
