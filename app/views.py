from collections import Counter
from functools import wraps
import hmac
import os

from django import forms
from django.http import Http404, HttpResponseForbidden, HttpResponse, JsonResponse
from django.shortcuts import redirect, render
from django.urls import path, reverse
from django.views.decorators.http import require_http_methods, require_POST
from psycopg import errors, OperationalError, DataError
from psycopg.types.json import Jsonb

from feeds import PROFILES, SCENARIOS
from live_feeds import MAX_PAGES, PAGE_SIZE
from storage import MODE, add_issue, catalog_rows, db, execute_run, get_run, select_catalog
from presentation.analytics import chart_data, summary as catalog_summary
from presentation.catalog import Filters, vacancy_card
from presentation.timeline import PERIODS, timeline_data

DATABASE_ERRORS = {
    "23505": "У источника уже есть незавершённый импорт.",
    "23514": "Операция нарушает правила целостности.",
    "22023": "Параметры операции не приняты. Проверьте карточку, источник и время.",
    "55000": "Действие недоступно для текущего состояния запуска.",
    "42501": "База данных отклонила операцию по правам доступа.",
}
STATUSES = {
    "queued": "В очереди", "running": "Выполняется", "success": "Завершён",
    "partial": "Частично", "failed": "С ошибкой",
}


def status_label(run):
    if run["status"] == "failed" and run["parameters"].get("cancelled") is True:
        return "Отменён"
    return STATUSES[run["status"]]


def role(request):
    return bool(request.session.get("operator"))


def screen(request, template, **context):
    return render(request, template, {
        "operator": role(request), "notice": request.session.pop("notice", None),
        "demo_mode": MODE == "demo", "site_header": "Срез · управление данными",
        **context,
    })


def notify(request, message, *, error=False):
    request.session["notice"] = {"text": message, "error": error}


def operator_only(view):
    @wraps(view)
    def protected(request, *args, **kwargs):
        if not role(request):
            return HttpResponseForbidden("Операция доступна только оператору импорта.")
        return view(request, *args, **kwargs)
    return protected


def db_errors(view):
    @wraps(view)
    def handled(request, *args, **kwargs):
        try:
            return view(request, *args, **kwargs)
        except (errors.UniqueViolation, errors.CheckViolation, errors.InvalidParameterValue,
                errors.ObjectNotInPrerequisiteState, errors.InsufficientPrivilege, DataError) as exc:
            notify(request, DATABASE_ERRORS.get(exc.sqlstate, "База данных отклонила параметры."), error=True)
            return redirect("runs")
        except OperationalError:
            return HttpResponse("База вакансий временно недоступна. Повторите попытку.", status=503)
    return handled


class ImportForm(forms.Form):
    source = forms.ChoiceField(label="Источник", choices=PROFILES.items())
    pages = forms.IntegerField(label="Лимит страниц", min_value=1,
                               max_value=2 if MODE == "demo" else MAX_PAGES, initial=2)
    if MODE == "demo":
        variant = forms.ChoiceField(label="Ответ источника", choices=SCENARIOS.items())
        field_order = ("source", "variant", "pages")
    else:
        pages.help_text = f"До {PAGE_SIZE} публикаций на странице."


@db_errors
def home(request):
    if request.GET:
        # Сохранённые ссылки на фильтры предыдущей версии продолжают работать.
        return redirect(f"{reverse('vacancies')}?{request.GET.urlencode()}")
    with db(role(request)) as conn:
        jobs = [vacancy_card(row) for row in catalog_rows(conn)]
    return screen(request, "jobs/home.html", active="home", stats=catalog_summary(jobs), jobs=jobs[:4])


@db_errors
def catalog(request):
    with db(role(request)) as conn:
        jobs = [vacancy_card(row) for row in catalog_rows(conn)]
    form = Filters(request.GET, jobs)
    results = select_catalog(jobs, form.cleaned_data) if form.is_valid() else []
    return screen(request, "jobs/vacancies.html", jobs=results, form=form, active="vacancies")


@db_errors
def detail(request, item_id):
    with db(role(request)) as conn:
        row = conn.execute(
            "SELECT * FROM srez.catalog_vacancy WHERE id = %s", (item_id,)
        ).fetchone()
    if not row:
        raise Http404("Вакансия не входит в активный каталог.")
    return screen(request, "jobs/detail.html", job=vacancy_card(row), active="vacancies")


@db_errors
def summary(request):
    segment = request.GET.get("segment", "")
    if segment not in {"", "ru", "intl"}:
        raise Http404()
    with db(role(request)) as conn:
        jobs = [vacancy_card(row) for row in catalog_rows(conn)
                if not segment or row["market_segment"] == segment]
        counts = conn.execute(
            "SELECT report.* FROM unnest(%s::text[]) AS segment "
            "CROSS JOIN LATERAL srez.market_summary(segment) AS report ORDER BY source_code",
            ([segment] if segment else ["ru", "intl"],),
        ).fetchall()

    stats = catalog_summary(jobs)
    charts = chart_data(jobs)
    period = request.GET.get("period", "week")
    full = request.GET.get("timeline_range") == "full"
    period = "month" if full else period if period in PERIODS else "week"
    try:
        page = max(0, int(request.GET.get("timeline_page", 0)))
    except ValueError:
        page = 0
    publications = [(job["source_code"], job["published"], None) for job in jobs]
    timeline = timeline_data(publications, (), (), set(), period, page, "published", full)
    for row in timeline["rows"]:
        row["cells"] = row["cells"][:1]
    timeline.update(metric="published", full=full, series=timeline["series"][:1])

    return screen(request, "jobs/analytics.html", active="analytics", segment=segment,
        market_counts=counts, stats=stats, timeline=timeline,
        coverage=[("Указана зарплата", stats["salary_present_count"]),
                  ("Есть дата публикации", sum(bool(job["published"]) for job in jobs))],
        source_rows=[{"label": PROFILES[code], "source": code, "count": count}
                     for code, count in Counter(job["source_code"] for job in jobs).items()],
        **charts)


@require_http_methods(["GET", "POST"])
def login(request):
    error = ""
    if request.method == "POST":
        username = request.POST.get("username", "")
        password = request.POST.get("password", "")
        valid = hmac.compare_digest(password.encode(), os.environ["SREZ_DEMO_PASSWORD"].encode())
        wants_json = request.headers.get("Accept") == "application/json"
        if username == ("demo_ru_admin" if MODE == "demo" else "local_operator") and valid:
            request.session.cycle_key()
            request.session["operator"] = True
            return JsonResponse({"redirect": reverse("runs")}) if wants_json else redirect("runs")
        error = "Имя пользователя или пароль не подошли."
        if wants_json:
            return JsonResponse({"error": error}, status=400)
    return screen(request, "login.html", error=error, title="Вход администратора")


@require_POST
def logout(request):
    request.session.flush()
    return redirect("vacancies")


def journal(request, form=None, status=200):
    with db(True) as conn:
        items = conn.execute(
            """SELECT r.*, s.name AS source_name FROM srez.import_run r
               JOIN srez.source s ON s.id = r.source_id ORDER BY r.started_at DESC, r.id DESC"""
        ).fetchall()
    for item in items:
        item["status_name"] = status_label(item)
    response = screen(request, "runs.html", items=items, form=form if form is not None else ImportForm(), title="Импорт вакансий")
    response.status_code = status
    return response


@operator_only
@db_errors
def runs(request):
    return journal(request)


@require_POST
@operator_only
@db_errors
def reserve(request):
    form = ImportForm(request.POST)
    if not form.is_valid():
        return journal(request, form, 400)
    values = form.cleaned_data
    params = {"mode": MODE, "pages": values["pages"]}
    if MODE == "demo":
        params["variant"] = values["variant"]
    actor = int(os.environ.get("SREZ_ACTOR_ID", "1"))
    with db(True) as conn:
        source_id = conn.execute("SELECT id FROM srez.source WHERE code = %s", (values["source"],)).fetchone()["id"]
        run_id = conn.execute(
            "CALL srez.reserve_import(%s,%s,%s)",
            (source_id, actor, Jsonb(params)),
        ).fetchone()["p_run_id"]
    notify(request, f"Запуск № {run_id} добавлен в очередь.")
    return redirect("run", run_id=run_id)


@operator_only
@db_errors
def run_detail(request, run_id):
    with db(True) as conn:
        run = get_run(conn, run_id)
        if not run:
            raise Http404()
        issues = conn.execute(
            "SELECT * FROM srez.import_issue WHERE run_id = %s ORDER BY id", (run_id,)
        ).fetchall()
        changes = conn.execute(
            "SELECT * FROM srez.vacancy_change WHERE run_id = %s ORDER BY id", (run_id,)
        ).fetchall()
    for change in changes:
        field = change["field_name"]
        if field in {"salary_min", "salary_max", "salary_currency", "salary_period", "salary_source",
                     "fx_value", "fx_nominal", "fx_date"}:
            change.update(old_value="—", new_value="Исходные реквизиты сохранены в БД")
        elif field in {"salary_min_rub_month", "salary_max_rub_month"}:
            for column in ("old_value", "new_value"):
                amount = change[column]
                if amount is not None:
                    change[column] = f"{amount} ₽/мес."
    return screen(request, "run.html", run=run, status_name=status_label(run),
                  issues=issues, changes=changes, title=f"Запуск № {run_id}")


@require_POST
@operator_only
@db_errors
def run_action(request, run_id, action):
    with db(True) as conn:
        run = get_run(conn, run_id)
        if run is None:
            raise Http404()
        if action in {"save-note", "delete-note"}:
            previous = request.POST.get("previous", "") or None
            note = request.POST.get("note", "").strip()
            if action == "delete-note":
                if request.POST.get("confirm") != "yes" or previous is None:
                    return HttpResponse("Подтвердите удаление примечания.", status=400)
                note = None
            elif not 1 <= len(note) <= 400:
                return HttpResponse("Введите от 1 до 400 символов.", status=400)
            try:
                conn.execute("CALL srez.set_run_note(%s,%s,%s)", (run_id, previous, note))
            except errors.ObjectNotInPrerequisiteState:
                return HttpResponse("Примечание уже изменено. Откройте карточку заново.", status=409)
            message = "Примечание удалено." if note is None else "Примечание сохранено."
        elif action == "execute" and run["status"] == "queued" and run["parameters"].get("mode") == MODE:
            status = execute_run(conn, run)
            message = f"Итог запуска: {STATUSES[status].lower()}."
        elif action == "cancel" and request.POST.get("confirm") == "yes" and run["status"] == "queued":
            add_issue(conn, run_id, "fetch", "warning",
                      "Учебный запуск отменён оператором" if MODE == "demo" else "Запуск отменён оператором")
            conn.execute("SELECT srez.demo_transition(%s,'failed')", (run_id,))
            message = "Запуск отменён. Запись сохранена в журнале."
        elif (MODE == "demo" and action == "close" and request.POST.get("confirm") == "yes"
              and run["status"] == "running" and run["parameters"].get("fixture") == "intl-status"):
            card = conn.execute(
                "SELECT id FROM srez.catalog_vacancy WHERE source_code = 'jobicy' AND title = %s",
                ("Django Developer",),
            ).fetchone()
            if card is None:
                raise Http404("Карточка уже вне каталога.")
            conn.execute("CALL srez.apply_confirmed_status(%s,%s,'closed',CURRENT_TIMESTAMP)",
                         (run_id, card["id"]))
            conn.execute("SELECT srez.demo_transition(%s,'success',1,1,0,1,0)", (run_id,))
            message = "Публикация снята с выдачи. История сохранена."
        else:
            return HttpResponse("Действие требует подтверждения или недоступно для этого запуска.", status=400)
    notify(request, message)
    return redirect("run", run_id=run_id)


urlpatterns = [
    path("", home, name="home"),
    path("vacancies/", catalog, name="vacancies"),
    path("vacancy/<int:item_id>/", detail, name="detail"),
    path("analytics/", summary, name="analytics"),
    path("summary/", summary, name="summary"),
    path("login/", login, name="login"),
    path("admin/login/", login, name="admin_modal_login"),
    path("logout/", logout, name="logout"),
    path("imports/", runs, name="runs"),
    path("imports/reserve/", reserve, name="reserve"),
    path("imports/<int:run_id>/", run_detail, name="run"),
    path("imports/<int:run_id>/<str:action>/", run_action, name="run_action"),
]
