"""Сквозные проверки «Среза». Запуск из каталога проекта: sh run-local.sh test."""
import json
import os
from pathlib import Path
import re
import sys
import time
from urllib.request import urlopen
from urllib.error import URLError

from playwright.sync_api import expect, sync_playwright


BASE = os.environ["SREZ_TEST_URL"]
SQL_LOG = Path(os.environ["SREZ_SQL_LOG"]).read_text()
OUTPUT = Path(os.environ.get("SREZ_TEST_OUTPUT", Path(os.environ["SREZ_SQL_LOG"]).parent))
OUTPUT.mkdir(parents=True, exist_ok=True)
RESULTS = []


def case(id_, req, layer, title, pre, values, steps, expected, kind, check):
    try:
        actual = check()
        status = "Пройден"
    except AssertionError as exc:
        actual = str(exc).strip()[:300] or "Результат не совпал с ожидаемым"
        status = "Не пройден"
    RESULTS.append(dict(id=id_, req=req, layer=layer, title=title, pre=pre, data=values,
                        steps=steps, expected=expected, actual=actual, status=status, kind=kind))
    print(f"{id_}  {status:>10}  {actual}", flush=True)


def log_contains(pattern, actual):
    assert re.search(pattern, SQL_LOG, re.M), f"В журнале psql отсутствует: {pattern}"
    return actual


def sql_checks():
    checks = [
        ("NFR-02", "БД", "Повтор ID", "Вакансии одного источника", "00042", "Обновить внешний ID до значения другой строки",
         "Отказ 23505", "Отрицательный", r"Дубль внешнего ID внутри источника\s+\| OK / 23505", "Получен 23505"),
        ("NFR-02", "БД", "Границы зарплаты", "Вакансия существует", "min = 190000, больше max", "Попытаться сменить нижнюю границу",
         "Отказ 23514", "Отрицательный", r"Нижняя зарплата превышает верхнюю\s+\| OK / 23514", "Получен 23514"),
        ("NFR-02", "БД", "Ссылка на навык", "Вакансия существует", "skill_id = 999", "Вставить ссылку на отсутствующий навык",
         "Отказ 23503", "Отрицательный", r"Отсутствует навык для связи\s+\| OK / 23503", "Получен 23503"),
        ("FR-10", "Функция", "Сегмент и пустое значение", "Загружен набор ПР7", "ru, absent, NULL", "Вызвать market_summary для каждого аргумента",
         "По ru 10 / 7, прочие пусты", "Граничный", r"S01 OK: функция ru = 10 / 7", "10 сохранённых и 7 активных; пустые выборки подтверждены"),
        ("FR-07", "Триггер", "Недопустимый переход", "Запуск queued", "success", "Напрямую поменять status до running",
         "Отказ 23514", "Отрицательный", r"S06 OK: переход queued → success запрещён \(23514\)", "Триггер вернул 23514"),
        ("FR-05 / FR-06", "Триггер", "Аудит и откат", "Jobicy 00054 активна", "closed", "Выполнить CALL, сверить историю, откатить транзакцию",
         "Есть строка истории, откат восстановил значения", "Сквозной", r"S11 OK: active → closed[\s\S]*S13 OK: ROLLBACK", "История создана; ROLLBACK восстановил карточку и журнал"),
        ("NFR-01", "Роли", "Вызов процедуры читателем", "SET LOCAL ROLE srez_reader", "reserve_import", "Вызвать CALL и сверить ACL",
         "Отказ 42501", "Различие ролей, отрицательный", r"A03 OK: EXECUTE процедуры резервирования запрещён \(42501\)", "Вызов читателем отклонён с 42501"),
        ("NFR-01", "Роли", "Оператор без прямой записи", "SET LOCAL ROLE srez_operator", "vacancy", "Попытаться выполнить UPDATE в обход сервера",
         "Отказ 42501", "Различие ролей, отрицательный", r"A10 OK: оператор не может обойти процедуру прямым UPDATE \(42501\)", "Прямой UPDATE отклонён с 42501"),
    ]
    for n, data in enumerate(checks, 1):
        *info, pattern, actual = data
        case(f"TC-{n:03}", *info, lambda: log_contains(pattern, actual))


def ready():
    for _ in range(40):
        try:
            with urlopen(BASE, timeout=1) as response:
                if response.status == 200:
                    return
        except URLError:
            time.sleep(.2)
    raise RuntimeError(f"Веб-приложение не запустилось. Журнал: {Path(os.environ['SREZ_SQL_LOG']).parent / 'web.log'}")


def ui_checks(page):
    def screenshot(name):
        page.screenshot(path=OUTPUT / f"{name}.png", animations="disabled")

    def navigate(relative=""):
        path = "vacancies/" + relative if not relative or relative.startswith("?") else relative
        return page.goto(BASE + path)

    def verify_text(selector, text):
        expect(page.locator(selector)).to_have_text(str(text))

    def submit_feed(source="trudvsem", variant="base", count=2):
        navigate("imports/")
        page.locator("#id_source").select_option(source)
        page.locator("#id_variant").select_option(variant)
        page.locator("#id_pages").fill(str(count))
        page.get_by_role("button", name="Создать запуск").click()

    def run_feed(source="trudvsem", variant="base", count=2):
        submit_feed(source, variant, count)
        page.get_by_role("button", name="Выполнить импорт").click()

    def catalog():
        navigate()
        verify_text(".results-count strong", 12)
        page.get_by_role("combobox", name="Город").fill("Москва")
        page.locator("#id_city-options").get_by_role("option", name="Москва", exact=True).click()
        page.get_by_role("combobox", name="Навык").fill("python")
        page.locator("#id_skill-options").get_by_role("option", name="python", exact=True).click()
        verify_text(".results-count strong", 2)
        assert page.locator(".job-card h3").all_text_contents() == [
            "Backend-разработчик Django", "Инженер данных"]
        page.set_viewport_size({"width": 1120, "height": 865})
        page.reload()
        verify_text(".results-count strong", 2)
        expect(page.locator("#id_city-search")).to_have_value("Москва")
        expect(page.locator("#id_skill-search")).to_have_value("python")
        page.locator(".filters-panel").evaluate("panel => panel.scrollTop = 0")
        page.evaluate("window.scrollTo({top: 0, behavior: 'instant'})")
        assert page.evaluate("window.scrollY") == 0
        screenshot("10_01_catalog")
        page.set_viewport_size({"width": 1120, "height": 760})
        return "Из 12 карточек осталось 2: Backend-разработчик Django и Инженер данных"

    def salary():
        navigate("?salary=240000")
        verify_text(".results-count strong", 4)
        expect(page.get_by_role("link", name="Backend-разработчик Django", exact=True)).to_be_visible()
        navigate("?salary=240000.01")
        verify_text(".results-count strong", 3)
        expect(page.get_by_role("link", name="Backend-разработчик Django", exact=True)).to_have_count(0)
        expect(page.get_by_role("link", name="Data Platform Engineer", exact=True)).to_be_visible()
        assert "EUR" not in page.locator(".results-list").inner_text()
        return "При 240 000 ₽/мес. 4 карточки, при 240 000,01 ₽/мес. 3; годовая EUR приведена к рублям"

    def zero():
        navigate("?salary=0")
        verify_text(".results-count strong", 10)
        expect(page.get_by_role("link", name="Data Quality Engineer", exact=True)).to_have_count(0)
        navigate("?salary=10000001")
        expect(page.get_by_role("alert")).to_contain_text("Проверьте значения фильтров")
        expect(page.locator(".form-field .errorlist")).to_contain_text("10000000")
        return "Ноль принят (10 карточек), почасовая ставка исключена; 10 000 001 отклонено"

    def detail():
        navigate("?q=Django+Developer&source_code=jobicy")
        link = page.get_by_role("link", name="Django Developer", exact=True)
        detail.path = link.get_attribute("href")
        link.click()
        expect(page.get_by_role("heading", level=1)).to_have_text("Django Developer")
        expect(page.locator(".detail-salary")).to_have_text("Не указана")
        assert page.locator("a[href*='example.invalid']").count() == 0
        screenshot("course_detail")
        return "Карточка Jobicy открылась, зарплата неизвестна, ссылка на площадку отсутствует"

    def guest():
        navigate("login/")
        token = page.locator("#content [name=csrfmiddlewaretoken]").get_attribute("value")
        assert page.request.get(BASE + "imports/").status == 403
        assert page.request.post(BASE + "imports/reserve/", form={
            "csrfmiddlewaretoken": token, "source": "trudvsem", "pages": "2", "variant": "base"
        }).status == 403
        navigate()
        assert page.get_by_role("link", name="Управление данными").count() == 0
        return "Читателю отклонены GET журнала и POST запуска (403), пункт меню скрыт"

    def login():
        navigate()
        page.get_by_role("link", name="Вход администратора").click()
        screenshot("course_login")
        page.get_by_label("Имя пользователя").fill("demo_ru_admin")
        page.get_by_label("Пароль").fill("invalid-demo-password")
        page.get_by_role("button", name="Войти").click()
        expect(page.get_by_role("alert")).to_contain_text("не подошли")
        page.get_by_label("Пароль").fill(os.environ["SREZ_DEMO_PASSWORD"])
        page.get_by_role("button", name="Войти").click()
        expect(page.get_by_role("heading", level=1)).to_have_text("Импорт вакансий")
        return "Неверный пароль отклонён; после верного доступен журнал"

    def reserve():
        submit_feed(count=1)
        verify_text("#run-state", "В очереди")
        screenshot("course_queue")
        reserve.original = page.url
        submit_feed(count=1)
        expect(page.get_by_role("alert")).to_contain_text("незавершённый импорт")
        expect(page.get_by_role("heading", level=1)).to_have_text("Импорт вакансий")
        assert page.get_by_text("В очереди", exact=True).count() == 1
        screenshot("10_02_conflict")
        return "Создан один queued; повторный запрос получил понятное сообщение БД"

    def invalid_limit():
        navigate("imports/")
        token = page.locator("#content [name=csrfmiddlewaretoken]").get_attribute("value")
        response = page.request.post(BASE + "imports/reserve/", form={
            "csrfmiddlewaretoken": token, "source": "trudvsem", "pages": "3", "variant": "base"
        })
        assert response.status == 400
        assert "errorlist" in response.text()
        return "POST с лимитом 3 вернул 400 и ошибку поля"

    def limit_one():
        page.goto(reserve.original)
        page.get_by_role("button", name="Выполнить импорт").click()
        verify_text("#page-count", 1)
        verify_text("#new-count", 1)
        verify_text("#run-state", "Завершён")
        navigate("?q=учебный+импорт")
        verify_text(".results-count strong", 1)
        return "1 страница, 1 новая карточка в каталоге, запуск завершён"

    def revise():
        run_feed(variant="revised")
        verify_text("#page-count", 2)
        verify_text("#new-count", 1)
        verify_text("#updated-count", 1)
        expect(page.get_by_text("title", exact=True)).to_be_visible()
        expect(page.get_by_text("Инженер данных · учебный импорт v2", exact=True)).to_be_visible()
        screenshot("10_03_update")
        return "2 страницы, 1 вставка, 1 обновление. История содержит прежний и новый заголовки"

    def idempotent():
        run_feed(variant="revised")
        verify_text("#new-count", 0)
        verify_text("#updated-count", 0)
        verify_text("#skipped-count", 2)
        expect(page.get_by_text("История пуста.")).to_be_visible()
        return "0 вставок, 0 обновлений, 2 пропуска; история пуста"

    def quality():
        run_feed(variant="quality")
        verify_text("#run-state", "Частично")
        expect(page.get_by_text("Отсутствует ID или заголовок")).to_be_visible()
        expect(page.get_by_text("Повтор внешнего ID внутри запуска")).to_be_visible()
        expect(page.get_by_text("Некорректный диапазон зарплаты", exact=False)).to_be_visible()
        screenshot("11_01_quality")
        navigate("?q=Аналитик+данных+учебный")
        expect(page.locator(".job-salary")).to_have_text("Не указана")
        return "Пустой заголовок и дубль отклонены; неверная зарплата очищена, карточка сохранена"

    def close_card():
        navigate("imports/")
        page.get_by_role("row").filter(has_text="Выполняется").get_by_role("link").click()
        close_card.path = page.url
        token = page.locator('form[action$="/close/"] [name=csrfmiddlewaretoken]').get_attribute("value")
        assert page.request.post(page.url + "close/", form={"csrfmiddlewaretoken": token}).status == 400
        page.get_by_text("Снять карточку с выдачи").click()
        page.get_by_role("button", name="Подтвердить закрытие").click()
        expect(page.get_by_role("status")).to_contain_text("снята с выдачи")
        expect(page.get_by_text("source_status", exact=True)).to_be_visible()
        expect(page.get_by_text("closed", exact=True)).to_be_visible()
        screenshot("10_04_close")
        assert page.request.get(BASE.rstrip("/") + detail.path).status == 404
        navigate("analytics/?segment=intl")
        verify_text('[data-field="stored"]', 8)
        verify_text('[data-field="active"]', 4)
        screenshot("12_01_summary")
        return "Без подтверждения 400. После сверки 404 для старой карточки, история active → closed, сводка 8 / 4"

    def timeout():
        run_feed(source="jobicy", variant="timeout")
        verify_text("#page-count", 1)
        verify_text("#new-count", 1)
        verify_text("#run-state", "Частично")
        expect(page.get_by_text("Имитация тайм-аута", exact=False)).to_be_visible()
        screenshot("11_02_timeout")
        navigate("?q=учебный+импорт&source_code=jobicy")
        verify_text(".results-count strong", 1)
        return "Вторая страница дала тайм-аут. Первая карточка сохранена, статус partial"

    def retry():
        run_feed(source="jobicy")
        verify_text("#new-count", 1)
        verify_text("#skipped-count", 1)
        verify_text("#run-state", "Завершён")
        navigate("?q=учебный+импорт&source_code=jobicy")
        verify_text(".results-count strong", 2)
        return "Повтор импортировал вторую карточку, первую пропустил без дубля"

    def cancel():
        submit_feed()
        page.get_by_text("Отменить запуск", exact=True).click()
        page.get_by_role("button", name="Подтвердить отмену").click()
        expect(page.get_by_role("status")).to_contain_text("Запуск отменён")
        expect(page.get_by_text("Учебный запуск отменён оператором")).to_be_visible()
        cancel.badge = page.locator("#run-state").inner_text().strip()
        cancel.url = page.url
        screenshot("12_02_cancel")
        return f"Очередь освобождена, причина сохранена, подпись состояния «{cancel.badge}»"

    def note_access():
        # После выхода в TC-026 текущий контекст уже представляет читателя.
        navigate("login/")
        token = page.locator("#content [name=csrfmiddlewaretoken]").get_attribute("value")
        response = page.request.post(cancel.url + "save-note/", form={
            "csrfmiddlewaretoken": token, "previous": "", "note": "Пример"})
        assert response.status == 403
        return "Читателю отклонена запись примечания, HTTP 403"

    def note_cycle():
        # Новый вход нужен после TC-026.
        navigate("login/")
        page.get_by_label("Имя пользователя").fill("demo_ru_admin")
        page.get_by_label("Пароль").fill(os.environ["SREZ_DEMO_PASSWORD"])
        page.get_by_role("button", name="Войти").click()
        page.goto(cancel.url)
        note = page.get_by_label("Текст примечания")
        expect(note).to_have_value("")
        initial = "Проверен журнал отмены"
        changed = "Повторную загрузку согласовать с оператором"
        note.fill(initial)
        page.get_by_role("button", name="Сохранить примечание").click()
        page.reload()
        expect(note).to_have_value(initial)
        note.fill(changed)
        page.get_by_role("button", name="Сохранить примечание").click()
        expect(note).to_have_value(changed)
        note.scroll_into_view_if_needed()
        screenshot("course_note")
        token = page.locator('form[action$="/save-note/"] [name=csrfmiddlewaretoken]').get_attribute("value")
        stale = page.request.post(cancel.url + "save-note/", form={
            "csrfmiddlewaretoken": token, "previous": initial, "note": "Устаревшая правка"})
        assert stale.status == 409
        invalid = page.request.post(cancel.url + "save-note/", form={
            "csrfmiddlewaretoken": token, "previous": changed, "note": "а" * 401})
        assert invalid.status == 400
        page.get_by_text("Удалить примечание", exact=True).click()
        page.get_by_role("button", name="Подтвердить удаление примечания").click()
        page.reload()
        expect(note).to_have_value("")
        expect(page.get_by_text("Учебный запуск отменён оператором")).to_be_visible()
        return "Создание, чтение после перезагрузки, правка и удаление прошли; устаревшая правка 409, превышение длины 400, событие отмены сохранено"

    def release_badge():
        assert cancel.badge == "Отменён", f"После отмены журнал показывает «{cancel.badge}»"
        navigate("imports/")
        row = page.get_by_role("row").filter(has=page.locator('a[href="' + cancel.url.removeprefix(BASE.rstrip("/")) + '"]'))
        expect(row.get_by_text("Отменён", exact=True)).to_be_visible()
        return "В карточке и журнале подпись «Отменён»"

    def exit_context():
        page.get_by_role("button", name="Выйти").click()
        assert page.request.get(BASE + "imports/").status == 403
        expect(page.get_by_role("link", name="Вход администратора")).to_be_visible()
        screenshot("13_03_reader")
        return "После выхода каталог доступен, журнал вернул 403"

    def mobile():
        page.set_viewport_size({"width": 390, "height": 844})
        navigate("?source_code=jobicy")
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        expect(page.get_by_role("heading", level=1)).to_have_text("Вакансии")
        page.set_viewport_size({"width": 1120, "height": 760})
        return "На 390 пикселях каталог и фильтры без горизонтальной прокрутки страницы"

    scenarios = [
        ("FR-08", "GUI", "Составной фильтр", "Исходный каталог", "Москва, Python", "Выбрать город и навык", "2 из 12 карточек", "Положительный", catalog),
        ("FR-08", "GUI", "Граница зарплаты", "Есть месячные и годовые диапазоны", "240000 и 240000.01", "Сравнить выдачу на верхней границе и выше", "4 карточки, затем 3", "Граничный", salary),
        ("FR-08 / NFR-05", "GUI", "Границы входного фильтра", "Исходный каталог", "0 и 10000001", "Открыть обе выдачи", "Ноль принят, превышение отклонено", "Граничный, отрицательный", zero),
        ("FR-09", "GUI", "Детальная карточка", "Jobicy 00054 активна", "Django Developer", "Открыть карточку без зарплаты", "Есть заголовок и пометка неизвестной зарплаты", "Положительный", detail),
        ("NFR-01", "HTTP / роли", "Доступ гостя", "Читатель без входа", "GET /imports/, POST reserve", "Проверить меню и прямые запросы", "Два отказа 403", "Различие ролей, отрицательный", guest),
        ("NFR-01", "GUI", "Вход оператора", "Страница входа", "Ошибочный и учебный пароль", "Отправить неверный пароль, затем войти", "Сообщение, затем журнал", "Различие ролей, отрицательный", login),
        ("FR-01 / NFR-02", "GUI / БД", "Дублирование запуска", "Вход оператора", "Работа России, лимит 1", "Создать запуск и повторить до выполнения", "Один queued, ошибка уникальности в GUI", "Сквозной, отрицательный", reserve),
        ("FR-01 / NFR-05", "Форма", "Недопустимый лимит", "Вход оператора и CSRF", "3 страницы", "Отправить значение напрямую", "400 с ошибкой поля", "Граничный, отрицательный", invalid_limit),
        ("FR-02 / FR-04", "GUI / БД", "Импорт с лимитом 1", "Есть queued", "Первая страница «Работы России»", "Запустить импорт и открыть каталог", "1 страница, 1 вставка, видимая карточка", "Сквозной", limit_one),
        ("FR-02 / FR-04 / FR-05", "GUI / БД", "Обновление и история", "LAB-R1 уже существует", "Уточнённая версия, 2 страницы", "Запустить, открыть историю", "1 новая, 1 обновлена, история title", "Сквозной", revise),
        ("FR-04 / FR-05", "Сервер", "Идемпотентный повтор", "В базе обе записи", "Тот же ответ", "Повторить обновлённый импорт", "2 пропуска, нет новых событий", "Сквозной", idempotent),
        ("FR-03 / FR-07", "GUI / БД", "Ошибки нормализации", "Свободный профиль «Работа России»", "Пустой заголовок, дубль, обращённая зарплата", "Импортировать, проверить события и карточку", "2 ошибки, 1 предупреждение, частичный запуск", "Сквозной, отрицательный", quality),
        ("FR-05 / FR-06 / FR-10", "GUI / БД", "Подтверждённое закрытие", "Импорт сверки Jobicy, карточка активна", "Карточка 00054", "Сверить отказ без подтверждения, подтвердить, открыть историю и сводку", "Запись истории, карточка скрыта, сводка 8 / 4", "Сквозной, отрицательный", close_card),
        ("FR-02 / NFR-03", "GUI / БД", "Обрыв второй страницы", "Профиль Jobicy свободен", "Сценарий тайм-аута", "Выполнить импорт и проверить журнал и выдачу", "Порция 1 сохранена, состояние partial", "Сквозной, отрицательный", timeout),
        ("FR-04 / FR-07 / NFR-03", "GUI / БД", "Повтор после сбоя", "Первая страница уже сохранена", "Две страницы Jobicy", "Повторить штатный импорт", "1 новая, 1 пропущена, состояние success", "Сквозной", retry),
        ("FR-01 / FR-07", "GUI / БД", "Отмена ожидающего импорта", "Новый учебный запуск", "Подтверждение отмены", "Отменить, проверить сообщение и событие", "Запуск сохранён в журнале с причиной отмены", "Сквозной", cancel),
        ("NFR-05", "GUI", "Подпись отмены", "Отменённый запуск", "Сохранённая причина отмены", "Сверить текст состояния в карточке", "Метка «Отменён»", "Регрессия R-01", release_badge),
        ("NFR-01", "HTTP / роли", "Выход оператора", "Ранее открыт журнал", "Кнопка «Выйти»", "Выйти и повторить прямой GET журнала", "Каталог доступен, журнал 403", "Различие ролей", exit_context),
        ("NFR-05", "GUI", "Узкий экран", "Окно Chromium", "390 × 844", "Открыть каталог и сравнить ширину документа", "Страница без горизонтальной прокрутки", "Граничный", mobile),
    ]
    scenarios.extend([
        ("NFR-01", "Роли / HTTP", "Доступ к примечанию", "Анонимный читатель", "Примечание",
         "Попытаться записать текст через форму", "HTTP 403", "Различие ролей", note_access),
        ("КР / CRUD", "GUI / процедура", "Жизненный цикл примечания", "Оператор, существующий запуск",
         "Два текста и 401 символ", "Создать, перечитать, изменить и удалить примечание",
         "Текст изменяется, ошибки 409/400 обработаны, журнал сохранён", "Сквозной", note_cycle),
    ])
    for n, spec in enumerate(scenarios, 9):
        case(f"TC-{n:03}", *spec)


def main():
    sql_checks()
    ready()
    with sync_playwright() as pw:
        browser = pw.chromium.launch(headless=True, args=["--single-process", "--no-zygote", "--disable-gpu"])
        page = browser.new_page(viewport={"width": 1120, "height": 760}, device_scale_factor=1.5)
        page.set_default_timeout(4500)
        ui_checks(page)
        page.goto(BASE)
        expect(page.get_by_role("heading", level=1)).to_contain_text("на рынок шире")
        page.screenshot(path=OUTPUT / "course_home.png", animations="disabled")
        page.get_by_role("navigation", name="Основная навигация").get_by_role("link", name="Вакансии").click()
        page.get_by_role("button", name="Список").click()
        expect(page.locator("#vacancy-results")).to_have_attribute("data-view", "list")
        page.get_by_role("button", name="Карточки").click()
        expect(page.locator("#vacancy-results")).to_have_attribute("data-view", "cards")
        page.get_by_role("navigation", name="Основная навигация").get_by_role("link", name="Аналитика").click()
        expect(page.get_by_role("heading", name="Срез рынка")).to_be_visible()
        expect(page.locator("[data-field=stored]")).to_have_count(2)
        page.get_by_role("button", name="Тема оформления").click()
        page.get_by_role("menuitemradio", name="Тёмная").click()
        expect(page.locator("html")).to_have_attribute("data-theme", "dark")
        page.get_by_role("button", name="Тема оформления").click()
        page.get_by_role("menuitemradio", name="Светлая").click()
        expect(page.locator("html")).to_have_attribute("data-theme", "light")
        print("Проверены главная, навигация, переключатели вида и темы, аналитика.", flush=True)
        browser.close()
    with (OUTPUT / "results.json").open("w") as stream:
        json.dump(RESULTS, stream, ensure_ascii=False, indent=2)
    failed = sum(row["status"] != "Пройден" for row in RESULTS)
    print(f"Всего: {len(RESULTS)}. Пройдено: {len(RESULTS)-failed}. Не пройдено: {failed}.")
    sys.exit(bool(failed))


if __name__ == "__main__":
    main()
