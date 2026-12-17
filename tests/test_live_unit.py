from datetime import date
from decimal import Decimal
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app"))
import exchange
import live_feeds


class LiveFeedsTest(unittest.TestCase):
    @patch("live_feeds.sleep")
    @patch("live_feeds.get_json")
    def test_jobicy_cursor(self, get, pause):
        get.side_effect = [
            {"success": True, "jobs": [{"id": 1}], "nextCursor": "a+b", "hasMore": True},
            {"success": True, "jobs": [{"id": 2}], "nextCursor": None, "hasMore": False},
        ]
        iterator = live_feeds.pages("jobicy")
        self.assertEqual(next(iterator), [{"id": 1}])
        self.assertEqual(next(iterator), [{"id": 2}])
        self.assertEqual(list(iterator), [])
        self.assertEqual(get.call_args.args[1]["cursor"], "a+b")
        pause.assert_called_once_with(1)

    @patch("live_feeds.PAGE_SIZE", 1)
    @patch("live_feeds.sleep")
    @patch("live_feeds.get_json")
    def test_trud_zero_based_pages(self, get, pause):
        offsets = []

        def response(_, params):
            offsets.append(params["offset"])
            return {"status": "200", "meta": {"total": 2}, "results": {
                "vacancies": [{"vacancy": {"id": params["offset"]}}]}}

        get.side_effect = response
        self.assertEqual(list(live_feeds.pages("trudvsem")), [[{"id": 0}], [{"id": 1}]])
        self.assertEqual(offsets, [0, 1])

    @patch("live_feeds.sleep")
    @patch("live_feeds.urlopen")
    def test_429_wait_and_timeout(self, request, pause):
        request.side_effect = [
            HTTPError("https://example.test", 429, "", {"Retry-After": "9"}, None),
            TimeoutError(), TimeoutError(),
        ]
        with self.assertRaisesRegex(live_feeds.FeedError, "Тайм-аут"):
            live_feeds.download(live_feeds.JOBICY_API, {}, "application/json")
        self.assertEqual([call.args[0] for call in pause.call_args_list], [9, 2])

    @patch("live_feeds.sleep")
    @patch("live_feeds.urlopen")
    def test_long_retry_after_does_not_send_another_request(self, request, pause):
        request.side_effect = HTTPError("https://example.test", 429, "", {"Retry-After": "30"}, None)
        with self.assertRaisesRegex(live_feeds.FeedError, "429"):
            live_feeds.download(live_feeds.JOBICY_API, {}, "application/json")
        request.assert_called_once()
        pause.assert_not_called()

    @patch("exchange.download")
    def test_rate_nominal_and_effective_date(self, download):
        download.return_value = b"""<ValCurs Date="28.11.2026"><Valute>
          <CharCode>JPY</CharCode><Nominal>100</Nominal><Value>45,5167</Value>
          </Valute></ValCurs>"""
        self.assertEqual(exchange.daily_quotes(date(2026, 11, 29)),
            {"JPY": {"fx_value": "45.5167", "fx_nominal": 100, "fx_date": "2026-11-28"}})
        with self.assertRaises(live_feeds.FeedError):
            exchange.daily_quotes(date(2026, 11, 27))

    def test_original_salary_and_absent_period(self):
        row, warning = live_feeds.normalize("trudvsem", {"id": "test", "job-name": "Инженер",
            "creation-date": "2026-12-01", "vac_url": "https://trudvsem.ru/vacancy/test",
            "salary_min": Decimal("12.34"), "currency": "«руб.»"})
        self.assertFalse(warning)
        self.assertEqual(row["salary_min"], "12.34")
        self.assertEqual(row["salary_currency"], "RUB")
        self.assertEqual(row["salary_source"]["currency"], "«руб.»")
        self.assertIsNone(row["salary_period"])
        self.assertIsNone(row["salary_max"])

    @patch("live_feeds.get_json", return_value={"success": True, "jobs": [{"id": 1, "status": "closed"}]})
    def test_missing_status_is_not_closed(self, get):
        self.assertEqual(live_feeds.confirmed_statuses(["1"]), {"1": "closed"})
        with self.assertRaisesRegex(live_feeds.FeedError, "неполный"):
            live_feeds.confirmed_statuses(["1", "2"])


if __name__ == "__main__":
    unittest.main()
