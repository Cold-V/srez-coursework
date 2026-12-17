from contextlib import contextmanager
from datetime import date, datetime, timezone
import os
from itertools import islice

import psycopg
from psycopg import sql
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb

import exchange
import feeds
import live_feeds

MODE = os.environ.get("SREZ_DATASET_MODE", "demo")


@contextmanager
def db(operator=False):
    role = "srez_operator" if operator else "srez_reader"
    with psycopg.connect(row_factory=dict_row) as conn:
        conn.execute(sql.SQL("SET LOCAL ROLE {}").format(sql.Identifier(role)))
        if conn.execute("SELECT mode FROM srez.dataset").fetchone()["mode"] != MODE:
            raise psycopg.OperationalError("Режим приложения не соответствует изолированной базе")
        yield conn


def catalog_rows(conn):
    return conn.execute(
        "SELECT * FROM srez.catalog_vacancy ORDER BY published_on DESC NULLS LAST, id DESC"
    ).fetchall()


def select_catalog(rows, filters):
    # Все слова поиска и фильтры применяются совместно.
    words = filters.get("q", "").casefold().split()
    matches = []
    for row in rows:
        search = " ".join((row["title"], row["company"] or "", *row["skills"])).casefold()
        if not all(word in search for word in words):
            continue
        if any(filters.get(key) and filters[key] != row[key]
               for key in ("market_segment", "source_code", "city", "region", "experience", "employment", "work_format")):
            continue
        if filters.get("skill") and filters["skill"].lower() not in row["skills"]:
            continue
        salary = filters.get("salary")
        upper = row["salary_max_rub_month"]
        threshold = upper if upper is not None else row["salary_min_rub_month"]
        if salary is not None and (threshold is None or threshold < salary):
            continue
        matches.append(row)
    return matches


def get_run(conn, run_id):
    return conn.execute(
        """SELECT r.*, s.code AS source_code, s.name AS source_name
           FROM srez.import_run r JOIN srez.source s ON s.id = r.source_id WHERE r.id = %s""",
        (run_id,),
    ).fetchone()


def add_issue(conn, run_id, stage, severity, text, external_id=None):
    conn.execute("SELECT srez.demo_issue(%s,%s,%s,%s,%s)", (run_id, stage, severity, text, external_id))


def enrich_salary(conn, row, quotes):
    currency = row["salary_currency"]
    if not currency or currency == "RUB" or all(row[key] is None for key in ("salary_min", "salary_max")):
        return None
    if MODE == "demo":
        quote = conn.execute("SELECT * FROM srez.demo_exchange(%s)", (currency,)).fetchone()
        if quote:
            row.update(fx_value=str(quote["fx_value"]), fx_date=quote["fx_date"].isoformat(), fx_nominal=quote["fx_nominal"])
    else:
        quote = quotes(date.fromisoformat(row["published_on"])).get(currency)
        if quote:
            row.update(quote)
    return None if quote else f"Нет официальной котировки для {currency}"


def reconcile_jobicy(conn, run_id, seen):
    items = conn.execute(
        """SELECT id, external_id FROM srez.jobicy_status_candidates
           WHERE source_status IS DISTINCT FROM 'closed' OR external_id = ANY(%s)
           ORDER BY source_status_checked_at NULLS FIRST, id LIMIT 100""", (list(seen),)
    ).fetchall()
    if not items:
        return
    statuses = live_feeds.confirmed_statuses([item["external_id"] for item in items])
    checked = datetime.now(timezone.utc)
    for item in items:
        conn.execute("CALL srez.apply_confirmed_status(%s,%s,%s,%s)",
                     (run_id, item["id"], statuses[item["external_id"]], checked))


def execute_run(conn, run):
    run_id = run["id"]
    conn.execute("SELECT srez.demo_transition(%s,'running')", (run_id,))
    source = run["source_code"]
    params = run["parameters"]
    if run["parameters"].get("mode") != MODE:
        raise psycopg.errors.ObjectNotInPrerequisiteState("Режим запуска не соответствует базе")
    fetch = live_feeds.pages(source) if MODE == "real" else feeds.pages(source, params["variant"])
    normalize = live_feeds.normalize if MODE == "real" else feeds.normalize
    quotes = {}

    def quotes_for(day):
        if day not in quotes:
            try:
                quotes[day] = exchange.daily_quotes(day)
            except live_feeds.FeedError as exc:
                quotes[day] = exc
        result = quotes[day]
        if isinstance(result, live_feeds.FeedError):
            raise result
        return result

    counters = {"new": 0, "updated": 0, "skipped": 0}
    seen = set()
    pages_done = received = errors = 0
    try:
        # islice не запрашивает следующую страницу сверх лимита.
        for batch in islice(fetch, params["pages"]):
            pages_done += 1
            for raw in batch:
                received += 1
                try:
                    row, warning = normalize(source, raw)
                    external_id = row["external_id"]
                    if external_id in seen:
                        raise ValueError("Повтор внешнего ID внутри запуска")
                    seen.add(external_id)
                except ValueError as exc:
                    errors += 1
                    add_issue(conn, run_id, "normalize", "error", str(exc), str(raw.get("id", "")) if isinstance(raw, dict) else None)
                    continue
                try:
                    quote_warning = enrich_salary(conn, row, quotes_for)
                except live_feeds.FeedError as exc:
                    quote_warning = f"Курс Банка России не получен. {exc}"
                if quote_warning:
                    add_issue(conn, run_id, "normalize", "warning", quote_warning, external_id)
                try:
                    with conn.transaction():
                        result = conn.execute(
                            "SELECT srez.demo_save(%s,%s) AS outcome", (run_id, Jsonb(row))
                        ).fetchone()["outcome"]
                except (psycopg.IntegrityError, psycopg.DataError):
                    errors += 1
                    add_issue(conn, run_id, "persist", "error", "Ограничение целостности отклонило запись",
                              external_id)
                    continue
                counters[result] += 1
                if warning:
                    add_issue(conn, run_id, "normalize", "warning", warning, external_id)
    except (TimeoutError, live_feeds.FeedError) as exc:
        errors += 1
        add_issue(conn, run_id, "fetch", "error", str(exc))
    if MODE == "real" and source == "jobicy" and pages_done:
        try:
            reconcile_jobicy(conn, run_id, seen)
        except live_feeds.FeedError as exc:
            add_issue(conn, run_id, "fetch", "warning", f"Сверка статусов Jobicy отложена. {exc}")

    status = ("partial" if sum(counters.values()) else "failed") if errors else "success"
    conn.execute(
        "SELECT srez.demo_transition(%s,%s,%s,%s,%s,%s,%s)",
        (run_id, status, pages_done, received, counters["new"], counters["updated"], counters["skipped"]),
    )
    return status
