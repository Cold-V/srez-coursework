#!/bin/sh
set -eu
umask 077
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mode=${1:-demo}
case "$mode" in demo|real|test) ;; *) echo 'Использование: sh run-local.sh [demo|real|test]' >&2; exit 2 ;; esac
if command -v brew >/dev/null 2>&1 && ! pg_ctl --version 2>/dev/null | grep -q ' 17\.'; then
    PATH="$(brew --prefix postgresql@17)/bin:$PATH"
    export PATH
fi
if ! pg_ctl --version 2>/dev/null | grep -q ' 17\.'; then
    echo 'Нужен PostgreSQL 17 (в том числе initdb и pg_ctl). На macOS: brew install postgresql@17.' >&2
    exit 1
fi
python=${SREZ_PYTHON:-}
if [ -z "$python" ]; then
    python="$root/.venv/bin/python"
    [ -x "$python" ] || python3 -m venv "$root/.venv"
    "$python" -m pip --disable-pip-version-check install -r "$root/app/requirements.txt"
    if [ "$mode" = test ]; then
        "$python" -m pip --disable-pip-version-check install -r "$root/tests/requirements.txt"
        "$python" -m playwright install chromium
    fi
fi
"$python" -B -c 'import django, psycopg'
port=${SREZ_PORT:-8787}
export SREZ_SECRET_KEY=$("$python" -B -c 'import secrets; print(secrets.token_urlsafe(48))')
SREZ_PASSWORD_WAS_SET=no
if [ -n "${SREZ_DEMO_PASSWORD:-}" ]; then SREZ_PASSWORD_WAS_SET=yes; fi
export SREZ_DEMO_PASSWORD=${SREZ_DEMO_PASSWORD:-$("$python" -B -c 'import secrets; print(secrets.token_urlsafe(24))')}
export DJANGO_SETTINGS_MODULE=settings
SREZ_DATASET_MODE=demo
if [ "$mode" = real ]; then SREZ_DATASET_MODE=real; fi
export SREZ_DATASET_MODE
run=$(mktemp -d /tmp/srez-course-XXXXXX)
if [ "$mode" = real ] && [ -z "${SSL_CERT_FILE:-}" ] && [ "$(uname -s)" = Darwin ] && [ -r /etc/ssl/cert.pem ]; then
    export SSL_CERT_FILE=/etc/ssl/cert.pem
    if command -v brew >/dev/null 2>&1; then
        brew_ca="$(brew --prefix)/etc/ca-certificates/cert.pem"
        if [ -r "$brew_ca" ]; then
            cat /etc/ssl/cert.pem "$brew_ca" >"$run/trusted-ca.pem"
            export SSL_CERT_FILE="$run/trusted-ca.pem"
        fi
    fi
fi
mkdir -m 700 "$run/socket"
export PGHOST="$run/socket" PGPORT=55439 PGUSER=psud_lab PGDATABASE=srez_course
server=''
started=no
cleanup() {
    if [ -n "$server" ]; then kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; fi
    if [ "$started" = yes ]; then pg_ctl -D "$data" -m fast -w stop >/dev/null; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
start_db() {
    pg_ctl -D "$data" -l "$run/postgres.log" -o "-c listen_addresses= -c unix_socket_directories=$PGHOST -p $PGPORT" -w start >/dev/null
    started=yes
}
load() { psql -X -v ON_ERROR_STOP=1 -f "$1"; }
migrate() {
    psql -X -v ON_ERROR_STOP=1 -v dataset_mode="$SREZ_DATASET_MODE" -f "$root/sql/10_live_salary.sql"
}
initialize() {
    initdb -D "$data" -U psud_lab -A trust --encoding=UTF8 --locale=C >"$run/init.log"
    start_db
    createdb
    {
        psql --version
        load "$root/sql/01_create_tables.sql"
        if [ "$mode" = test ]; then load "$root/tests/verify_schema.sql"; fi
        if [ "$mode" = real ]; then
            load "$root/sql/02_real_sources.sql"
        else
            load "$root/sql/02_insert_data.sql"
        fi
        for sql in 04_functions 05_procedures 06_triggers 07_roles 08_demo_gui 09_course; do
            load "$root/sql/$sql.sql" || exit 1
        done
        if [ "$mode" = test ]; then
            for sql in verify_logic verify_access verify_course; do load "$root/tests/$sql.sql" || exit 1; done
        fi
        migrate
        if [ "$mode" = test ]; then
            load "$root/sql/03_queries.sql"
            load "$root/tests/verify_salary.sql"
        fi
    } >"$run/sql.log" 2>&1
}
printf 'Журналы запуска: %s\n' "$run"
if [ "$mode" = test ]; then
    data="$run/data"
    initialize
else
    default_state="$root/.local"
    if [ "$mode" = real ]; then default_state="$root/.local/real"; fi
    state=${SREZ_STATE_DIR:-"$default_state"}
    mkdir -p "$state"
    if [ ! -d "$state/data" ]; then
        # Не публикуем частично заполненный кластер. os.rename откажет при конкурентном запуске.
        data=$(mktemp -d "$state/.initial-XXXXXX")
        initialize
        pg_ctl -D "$data" -m fast -w stop >/dev/null
        started=no
        "$python" -B -c 'import os,sys; os.rename(sys.argv[1], sys.argv[2])' "$data" "$state/data"
    fi
    data="$state/data"
    start_db
    if [ "$(psql -XAt -c "SELECT to_regclass('srez.dataset') IS NULL")" = t ]; then
        if [ "$mode" = real ]; then
            echo "Реальный режим требует новый SREZ_STATE_DIR без демонстрационной базы." >&2
            exit 1
        fi
        migrate >>"$run/sql.log" 2>&1
    fi
    if [ "$(psql -XAt -c 'SELECT mode FROM srez.dataset')" != "$SREZ_DATASET_MODE" ]; then
        echo "Режим базы не соответствует запуску. Укажи отдельный SREZ_STATE_DIR." >&2
        exit 1
    fi
fi
export PGUSER=srez_web
cd "$root/app"
if [ "$mode" != test ]; then
    if [ "${SREZ_PASSWORD_WAS_SET:-no}" = no ]; then
        printf 'Пароль оператора на текущий запуск: %s\n' "$SREZ_DEMO_PASSWORD"
    fi
    printf 'Интерфейс: http://127.0.0.1:%s/\n' "$port"
    "$python" -B -m django runserver "127.0.0.1:$port" --insecure --noreload &
    server=$!
    wait "$server"
else
    "$python" -B -m django runserver "127.0.0.1:$port" --insecure --noreload >"$run/web.log" 2>&1 &
    server=$!
    export SREZ_TEST_URL="http://127.0.0.1:$port/" SREZ_SQL_LOG="$run/sql.log"
    "$python" -B "$root/tests/test_live_unit.py"
    "$python" -B "$root/tests/test_system.py"
fi
