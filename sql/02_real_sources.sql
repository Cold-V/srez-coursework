-- Initial metadata for an empty database in real mode.
BEGIN;
INSERT INTO srez.source (code, name, base_url, adapter, market_segment)
VALUES ('trudvsem', 'Работа России', 'https://opendata.trudvsem.ru/api/v1/vacancies', 'trudvsem-json', 'ru'),
       ('jobicy', 'Jobicy', 'https://jobicy.com/api/jobs', 'jobicy-json', 'intl');
INSERT INTO srez.user_account (username, admin_enabled) VALUES ('local_operator', true);
COMMIT;
