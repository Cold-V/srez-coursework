"""Два синтетических ответа повторяют разную разметку площадок."""
from datetime import date

PROFILES = {"trudvsem": "Работа России", "jobicy": "Jobicy"}
FIXTURE_DATE = "2026-11-29"
SCENARIOS = {
    "base": "Две страницы",
    "revised": "Обновление заголовка",
    "quality": "Ошибки в данных",
    "timeout": "Сбой второй страницы",
}


def pages(source, scenario):
    if source == "trudvsem":
        first = {
            "id": "LAB-R1", "job-name": "Инженер данных · учебный импорт",
            "company": "Учебная команда Маяк", "city": "Москва", "region": "Москва",
            "skills": ["SQL", "Python"], "money": [120000, 180000, "RUB", "month"],
        }
        second = dict(first, id="LAB-R2", city="Казань", region="Татарстан",
                      **{"job-name": "Аналитик данных · учебный импорт", "money": None})
        title_key, id_key = "job-name", "id"
    else:
        first = {
            "id": "LAB-J1", "jobTitle": "Data Engineer · учебный импорт",
            "companyName": "Training North", "jobGeo": "Berlin", "country": "Germany",
            "tags": ["Python", "PostgreSQL"], "money": [60000, 80000, "EUR", "year"],
        }
        second = dict(first, id="LAB-J2", jobTitle="BI Analyst · учебный импорт",
                      jobGeo="Riga", country="Latvia", money=None)
        title_key, id_key = "jobTitle", "id"
    if scenario == "revised":
        first[title_key] += " v2"
    yield [first]
    if scenario == "timeout":
        raise TimeoutError("Имитация тайм-аута: ответ второй страницы отсутствует")
    if scenario == "quality":
        yield [dict(second, **{id_key: "LAB-BAD", title_key: ""}), first,
               dict(second, money=[100, 50, "RUB", "month"])]
    else:
        yield [second]


def normalize(source, raw):
    ru = source == "trudvsem"
    title = raw["job-name" if ru else "jobTitle"].strip()
    external_id = str(raw["id"]).strip()
    if not external_id or not title:
        raise ValueError("Отсутствует ID или заголовок")
    money = raw["money"] or (None, None, None, None)
    low, high, currency, period = money
    warning = ""
    if ((low is not None and low < 0) or (high is not None and high < 0)
            or (low is not None and high is not None and low > high)):
        low = high = currency = period = None
        warning = "Некорректный диапазон зарплаты. Зарплата сохранена как неизвестная"
    return {
        "external_id": external_id, "title": title,
        "company": raw.get("company" if ru else "companyName"),
        "city": raw.get("city" if ru else "jobGeo"),
        "region": raw.get("region" if ru else "country"),
        "skills": sorted({x.strip().lower() for x in raw["skills" if ru else "tags"] if x.strip()}),
        "work_format": "remote", "salary_min": low, "salary_max": high,
        "salary_currency": currency, "salary_period": period,
        "published_on": date.fromisoformat(FIXTURE_DATE).isoformat(),
        "source_url": None,
    }, warning
