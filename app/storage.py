from contextlib import contextmanager
from itertools import islice

import psycopg
from psycopg import sql
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb

from feeds import normalize, pages


@contextmanager
def db(operator=False):
    role = "srez_operator" if operator else "srez_reader"
    with psycopg.connect(row_factory=dict_row) as conn:
        conn.execute(sql.SQL("SET LOCAL ROLE {}").format(sql.Identifier(role)))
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
        if salary is not None and (
            row["salary_currency"] != "RUB" or row["salary_period"] != "month"
            or all(value is None or value < salary for value in (row["salary_min"], row["salary_max"]))
        ):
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


def execute_run(conn, run):
    run_id = run["id"]
    conn.execute("SELECT srez.demo_transition(%s,'running')", (run_id,))
    source = run["source_code"]
    params = run["parameters"]
    counters = {"new": 0, "updated": 0, "skipped": 0}
    seen = set()
    pages_done = received = errors = 0
    try:
        # islice не запрашивает следующую страницу сверх лимита.
        for batch in islice(pages(source, params["variant"]), params["pages"]):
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
                    add_issue(conn, run_id, "normalize", "error", str(exc), str(raw.get("id", "")))
                    continue
                try:
                    with conn.transaction():
                        result = conn.execute(
                            "SELECT srez.demo_save(%s,%s) AS outcome", (run_id, Jsonb(row))
                        ).fetchone()["outcome"]
                except psycopg.IntegrityError:
                    errors += 1
                    add_issue(conn, run_id, "persist", "error", "Ограничение целостности отклонило запись",
                              external_id)
                    continue
                counters[result] += 1
                if warning:
                    add_issue(conn, run_id, "normalize", "warning", warning, external_id)
    except TimeoutError as exc:
        errors += 1
        add_issue(conn, run_id, "fetch", "error", str(exc))

    status = ("partial" if sum(counters.values()) else "failed") if errors else "success"
    conn.execute(
        "SELECT srez.demo_transition(%s,%s,%s,%s,%s,%s,%s)",
        (run_id, status, pages_done, received, counters["new"], counters["updated"], counters["skipped"]),
    )
    return status
