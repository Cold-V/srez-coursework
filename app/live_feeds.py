"""Public vacancy feeds. Raw responses are handled in memory only."""
import json
import re
import ssl
from datetime import datetime, timezone
from decimal import Decimal
from email.utils import parsedate_to_datetime
from http.client import HTTPException
from time import sleep
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen

TRUD_API = "https://opendata.trudvsem.ru/api/v1/vacancies"
JOBICY_API = "https://jobicy.com/api/jobs"
PAGE_SIZE = 20
MAX_PAGES = 3
MAX_BYTES = 8_000_000


class FeedError(Exception):
    """A public source failed or returned an incompatible envelope."""


def retry_delay(value):
    if not value:
        return None
    try:
        if value.isascii() and value.isdigit():
            return int(value)
        return max(0, (parsedate_to_datetime(value) - datetime.now(timezone.utc)).total_seconds())
    except (ValueError, TypeError, OverflowError):
        return None


def download(url, params, accept):
    request = Request(f"{url}?{urlencode(params)}", headers={
        "Accept": accept, "User-Agent": "SrezCoursework/1.1",
    })
    context = ssl.create_default_context()
    for attempt in range(3):
        wait = 2 ** attempt
        try:
            with urlopen(request, timeout=16, context=context) as response:
                body = response.read(MAX_BYTES + 1)
            if len(body) > MAX_BYTES:
                raise FeedError("Размер ответа превысил допустимый предел")
            return body
        except HTTPError as exc:
            with exc:
                code = exc.code
                delay = retry_delay(exc.headers.get("Retry-After"))
            reason = f"HTTP {code}"
            if code not in (408, 429, 500, 502, 503, 504):
                raise FeedError(reason) from None
            if delay is not None:
                if delay > 12:
                    raise FeedError(f"{reason}. Повторите вручную после указанной источником паузы") from None
                wait = max(wait, delay)
        except (URLError, OSError, HTTPException) as exc:
            reason = "Тайм-аут сети" if isinstance(getattr(exc, "reason", exc), TimeoutError) else "Сбой сетевого соединения"
        if attempt < 2:
            sleep(wait)
    raise FeedError(reason)


def get_json(url, params):
    try:
        data = json.loads(download(url, params, "application/json"), parse_float=Decimal)
    except (ValueError, UnicodeError) as exc:
        raise FeedError("Ответ не является корректным JSON") from exc
    if not isinstance(data, dict):
        raise FeedError("В ответе API отсутствует объект")
    return data


def jobicy_response(url, params):
    data = get_json(url, params)
    if data.get("success") is not True or not isinstance(data.get("jobs"), list):
        raise FeedError("Jobicy вернул ошибку или не передал массив jobs")
    return data


def pages(source):
    if source == "trudvsem":
        for offset in range(MAX_PAGES):
            if offset:
                sleep(1)
            data = get_json(TRUD_API, {"offset": offset, "limit": PAGE_SIZE, "text": "программист"})
            results = data.get("results")
            if str(data.get("status")) != "200" or not isinstance(results, dict):
                raise FeedError("«Работа России» вернула ошибку или не передала results")
            items = results.get("vacancies")
            if not isinstance(items, list):
                raise FeedError("В ответе «Работы России» отсутствует массив vacancies")
            yield [item.get("vacancy") if isinstance(item, dict) else None for item in items]
            meta = data.get("meta")
            total = meta.get("total") if isinstance(meta, dict) else None
            if len(items) < PAGE_SIZE or isinstance(total, int) and (offset + 1) * PAGE_SIZE >= total:
                return
    else:
        params = {"count": PAGE_SIZE, "industry": "engineering,data-science,cybersecurity"}
        seen_cursors = set()
        for page in range(MAX_PAGES):
            if page:
                sleep(1)
            data = jobicy_response(JOBICY_API, params)
            yield data["jobs"]
            cursor = data.get("nextCursor")
            if cursor is None and data.get("hasMore") is False:
                return
            if not isinstance(cursor, str) or not cursor or cursor in seen_cursors:
                raise FeedError("Jobicy не передал новый курсор следующей страницы")
            seen_cursors.add(cursor)
            params["cursor"] = cursor


def confirmed_statuses(ids):
    data = jobicy_response(f"{JOBICY_API}/status", {"ids": ",".join(ids)})
    result = {}
    for item in data["jobs"]:
        if not isinstance(item, dict):
            raise FeedError("Jobicy вернул некорректный результат сверки")
        key = str(item.get("id"))
        status = item.get("status")
        if key in result or key not in ids or status not in ("active", "closed", "unknown"):
            raise FeedError("Jobicy вернул некорректный результат сверки")
        result[key] = status
    if result.keys() != set(ids):
        raise FeedError("Jobicy вернул неполный результат сверки")
    return result


def plain(value):
    return value.strip() if isinstance(value, str) and value.strip() else None


def checked_url(value, domain):
    if value:
        try:
            parsed = urlsplit(value)
            if (parsed.scheme in ("https", "http") and parsed.hostname in (domain, f"www.{domain}")
                    and parsed.username is None and parsed.password is None):
                return value
        except ValueError:
            pass
    raise ValueError("Отсутствует допустимая ссылка на публикацию")


def normalize(source, raw):
    from feeds import normalize_salary

    if not isinstance(raw, dict):
        raise ValueError("Некорректная запись источника")
    ru = source == "trudvsem"
    title = plain(raw.get("job-name" if ru else "jobTitle"))
    key = raw.get("id")
    if not title or not isinstance(key, (int, str)) or isinstance(key, bool) or not str(key).strip():
        raise ValueError("Отсутствует ID или заголовок")
    if not ru and not re.fullmatch(r"[1-9][0-9]*", str(key)):
        raise ValueError("Некорректный ID Jobicy")
    published = plain(raw.get("creation-date" if ru else "pubDate"))
    try:
        observed_date = datetime.fromisoformat(published).date().isoformat()
    except (TypeError, ValueError):
        raise ValueError("Отсутствует корректная дата публикации") from None

    if ru:
        employer = raw.get("company")
        region = raw.get("region")
        category = raw.get("category")
        company = plain(employer.get("name")) if isinstance(employer, dict) else None
        # Названия ИП могут содержать ФИО. Достаточно указать тип работодателя.
        if company and re.match(r"(?i)^(?:ИП\b|индивидуальн\w*\s+предпринимател\w*)", company):
            company = "Индивидуальный предприниматель"
        location = plain(region.get("name")) if isinstance(region, dict) else None
        direction = plain(category.get("specialisation")) if isinstance(category, dict) else None
        skills = raw.get("skills")
        employment = plain(raw.get("employment"))
        work_format = "remote" if "дистанцион" in (employment or "").lower() else None
        money = (raw.get("salary_min"), raw.get("salary_max"), raw.get("currency"),
                 raw.get("salary_period"))
        link = checked_url(plain(raw.get("vac_url")), "trudvsem.ru")
    else:
        company = plain(raw.get("companyName"))
        location = plain(raw.get("jobGeo"))
        categories = raw.get("jobIndustry")
        direction = ", ".join(filter(None, map(plain, categories))) if isinstance(categories, list) else None
        skills = []
        job_types = raw.get("jobTypeSlugs")
        employment = plain(job_types[0]) if isinstance(job_types, list) and len(job_types) == 1 else None
        employment = employment.replace("-", "_") if employment else None
        work_format = "remote"
        money = tuple(raw.get(field) for field in ("salaryMin", "salaryMax", "salaryCurrency", "salaryPeriod"))
        link = checked_url(plain(raw.get("url")), "jobicy.com")

    salary, warning = normalize_salary(money)
    return {
        "external_id": str(key).strip(), "title": title, "company": company,
        "region": location, "city": None, "work_format": work_format,
        "direction": direction or None, "employment": employment,
        "skills": sorted({value.lower() for skill in skills if (value := plain(skill))})
        if isinstance(skills, list) else [],
        "published_on": observed_date, "source_url": link, **salary,
    }, warning
