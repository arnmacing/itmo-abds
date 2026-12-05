# ЭнергоСбыт

[![labs](https://github.com/arnmacing/itmo-abds/actions/workflows/energosbyt.lab.yml/badge.svg)](https://github.com/arnmacing/itmo-abds/actions/workflows/energosbyt.lab.yml)

Backend-сервис лабораторной ЖКХ-компании для практики по курсу «Архитектура систем обработки больших данных».
Лабораторная работа №1: SCD в ClickHouse. Лабораторная работа №2: кластер ClickHouse, Kafka и мониторинг. Требования к репозиторию и процессу сдачи - в [CONTRIBUTING.md](CONTRIBUTING.md).

## Запуск

Нужны Docker и Python 3.11+.

| Команда | Что делает |
| --- | --- |
| `make run` | Поднимает кластер ClickHouse, Kafka, мониторинг и приложение через `docker compose` |
| `make schema` | Создаёт локальные и Distributed-таблицы на кластере |
| `make kafka-schema` | Создаёт топики, Kafka-таблицы и материализованные представления на первых репликах шардов |
| `make setup` | `schema`, `kafka-schema`, `gen` и `load` подряд. Требует `make run` |
| `make gen` | Генерирует датасеты в `data/` |
| `make load` | Загружает CSV из `data/` в ClickHouse |
| `make streamer-start` | Запускает продюсер показаний и платежей в фоне |
| `make streamer-stop` | Останавливает продюсер |
| `make teardown` | Удаляет таблицы, пути `/clickhouse/tables` и очередь DDL в Keeper, топики и консьюмер-группы |
| `make stop` | Останавливает контейнеры |
| `make clean` | То же, что `stop`, плюс удаление docker-томов. Папка `volume/` с данными ClickHouse остаётся, её можно удалить вручную |

Порядок:

```bash
make run
make setup
curl http://localhost:8000/ping
make streamer-start
make streamer-stop
make teardown
make stop
```

`make setup` занимает около 10 секунд.

`make teardown` сначала удаляет таблицы, потом чистит Keeper: `/clickhouse/tables` и задачи в `/clickhouse/task_queue/ddl`. Сам узел очереди остаётся, иначе нумерация задач начнётся заново и узлы, помнящие старые номера, пропустят новые `ON CLUSTER` запросы. `make teardown` дольше, около минуты: консьюмер-группу можно удалить только когда в ней нет участников, а брокер отпускает участника удалённой Kafka-таблицы по session timeout.

## Конфигурация

Все параметры берутся из `.env.local`.

| Переменная | Значение | Описание |
| --- | --- | --- |
| `APP_PORT` | `8000` | Порт HTTP-сервиса |
| `CLICKHOUSE_HOST` | `localhost` | Адрес ClickHouse с хоста. Контейнер приложения ходит в `energosbyt_ch1`, это задано в `docker-compose.yml` |
| `CLICKHOUSE_PORT` | `9000` | Нативный протокол |
| `CLICKHOUSE_HTTP_PORT` | `8123` | HTTP-интерфейс, его используют загрузчик и приложение |
| `CLICKHOUSE_USER` | `default` | Пользователь |
| `CLICKHOUSE_PASSWORD` | пусто | Автогрейдер ходит в реплики через `remote()` пользователем `default` без пароля. Чтобы образ не закрыл ему доступ по сети, задан `CLICKHOUSE_SKIP_USER_SETUP=1` |
| `CLICKHOUSE_DATABASE` | `energosbyt` | База данных, создаётся образом при первом старте |
| `KAFKA_HOST` | `localhost` | Адрес Kafka с хоста. Внутри docker-сети брокер доступен как `energosbyt_kafka:9092` |
| `KAFKA_PORT` | `9092` | Порт Kafka с хоста |
| `KAFKA_UI_PORT` | `8080` | Kafka UI |
| `PROMETHEUS_PORT` | `9090` | Prometheus |
| `GRAFANA_HOST` | `localhost` | Адрес Grafana |
| `GRAFANA_PORT` | `3000` | Порт Grafana |
| `GRAFANA_USER` | `admin` | Пользователь Grafana |
| `GRAFANA_PASSWORD` | `admin` | Пароль Grafana |

Данные всех сервисов хранятся в `volume/`, датасеты в `data/`. Обе папки в `.gitignore`.

## Кластер

Кластер `energosbyt`: 3 шарда по 2 реплики, `internal_replication = true`. Шард N это узлы `energosbyt_ch(2N-1)` и `energosbyt_ch(2N)`.

| Файл | Что задаёт |
| --- | --- |
| `config/clickhouse/remote-servers.xml` | Топология кластера и подключение к трём узлам Keeper |
| `config/clickhouse/macros.xml` | Макросы `{shard}` и `{replica}`, значения приходят из переменных `SHARD` и `REPLICA` в `docker-compose.yml` |
| `config/clickhouse/prometheus.xml` | Экспортер метрик на порту 9363 |
| `config/clickhouse/listen.xml` | Слушать все интерфейсы, чтобы узлы видели друг друга |
| `config/keeper/keeper_config.xml` | Кворум Keeper из трёх узлов, `server_id` берётся из `KEEPER_ID`, метрики на порту 9363 |
| `config/prometheus.yml` | Сбор метрик с узлов ClickHouse, Keeper и Kafka exporter |
| `config/grafana/` | Источники данных и дашборд Grafana |

Проверка топологии:

```bash
docker exec energosbyt_ch1 clickhouse-client -q "SELECT shard_num, replica_num, host_name FROM system.clusters WHERE cluster = 'energosbyt'"
```

## API

Сервис на FastAPI, код в `app/` разбит по слоям: клиент ClickHouse, модели, репозиторий, сервисы и роуты. После `make run` доступна документация Swagger: http://localhost:8000/docs.
Схема OpenAPI сохранена в [`api/openapi.json`](api/openapi.json).

| Метод | Путь | Описание |
| --- | --- | --- |
| `GET` | `/ping` | Проверка доступности |
| `GET` | `/users/{id}` | Собственник |
| `PATCH` | `/users/{id}` | Изменение ФИО (SCD 1) и телефона (SCD 3) |
| `GET` | `/realty/{id}` | Объект недвижимости |
| `POST` | `/realty/{id}/readings` | Передача показания, повтор за дату создаёт корректировку |
| `GET` | `/realty/{id}/readings?date_from=&date_to=` | Актуальные показания за период |
| `GET` | `/realty/{id}/invoices?limit=&offset=` | Счета объекта, новые сверху |
| `GET` | `/realty/{id}/payments?limit=&offset=` | Платежи объекта, новые сверху |
| `GET` | `/tariffs?date=` | Версия тарифа на дату |
| `POST` | `/realty/{id}/gauges` | Установка счётчика, старая установка аннулируется |

В ЛР2 показания и платежи приходят только из Kafka. Эндпоинты записи из ЛР1 оставлены, чтобы не ломать её контракт, и тоже пишут через `_dist`.

Ошибки возвращаются как `{"message": "..."}`: `400` для невалидных полей и параметров, `404` если объект не найден.

## Схема данных

Схема создаётся скриптом `sql/schema.sql`, удаляется `sql/teardown.sql`. Все таблицы создаются через `ON CLUSTER energosbyt`.
Локальные таблицы реплицируемые, путь в Keeper `/clickhouse/tables/{shard}/<имя_таблицы>`, имя реплики `{replica}`.
Поверх каждой локальной таблицы есть Distributed-обёртка `<имя_таблицы>_dist`, через неё приложение и загрузчик читают и пишут.

| Таблица | Движок | ORDER BY | PARTITION BY | Почему |
| --- | --- | --- | --- | --- |
| `dim_realty` | `ReplicatedMergeTree` | `id` | - | Точечный поиск по идентификатору, 1 000 строк |
| `dim_gauges` | `ReplicatedMergeTree` | `id` | - | То же |
| `dim_users` | `ReplicatedReplacingMergeTree(updated_at)` | `id` | - | Одна актуальная строка на собственника, побеждает последняя по `updated_at` |
| `dim_tariffs` | `ReplicatedReplacingMergeTree(updated_at)` | `(id, valid_from)` | - | Пара однозначно задаёт версию SCD 2. Закрыть открытую версию можно вставкой строки с тем же ключом и новым `valid_to` |
| `fact_gauge_bindings` | `ReplicatedVersionedCollapsingMergeTree(sign, version)` | `(realty_id, gauge_id, version)` | - | В ключе только поля, по которым схлопываются пары установка/аннулирование. `created_at` в ключ не входит, иначе аннулирующая строка не совпадёт с аннулируемой |
| `fact_meter_readings` | `ReplicatedReplacingMergeTree(created_at)` | `(realty_id, reading_date)` | `toYYYYMM(reading_date)` | Корректировка за дату заменяет старую строку независимо от счётчика. Запросы идут по объекту за диапазон дат, партиции по месяцам отсекают лишние куски |
| `fact_invoice` | `ReplicatedMergeTree` | `(realty_id, created_at)` | `toYear(created_at)` | Выборка счетов объекта с сортировкой по дате и пагинацией |
| `fact_payments` | `ReplicatedMergeTree` | `(realty_id, invoice_deadline, created_at)` | `toYear(invoice_deadline)` | Платёж привязан к счёту парой `(realty_id, invoice_deadline)`, по ней ищутся платежи объекта и считается собираемость. Партиции по году срока оплаты, как у счетов |

### Шардирование

| Таблицы | Ключ шардирования | Почему |
| --- | --- | --- |
| `fact_*` | `(realty_id - 1) % 3` | Задан заданием. Все строки объекта лежат на одном шарде, поэтому корректировки показаний и аннулирования привязок схлопываются, а `FINAL` через `_dist` даёт верный результат |
| `dim_*` | `(id - 1) % 3` | То же правило, что у фактов: объект лежит на одном шарде со своими показаниями и счетами. Все версии одной записи попадают на один шард, иначе `ReplacingMergeTree` не схлопнет изменения собственника и тарифа |

Приложение пишет с настройками `distributed_foreground_insert = 1` и `insert_quorum = 2`.
Первая делает вставку в `_dist` синхронной, вторая ждёт запись на обе реплики шарда.
Без неё чтение сразу после вставки может попасть на реплику, куда строка ещё не доехала.

## Kafka

Показания и платежи приходят потоком. Топик выбирается по правилу `(realty_id - 1) % 3 + 1`, то же правило, что у ключа шардирования fact-таблиц.

| Поток | Топики | Консьюмер-группы |
| --- | --- | --- |
| Показания | `gauges_shard1..3` | `clickhouse_gauges_shard1..3` |
| Платежи | `payments_shard1..3` | `clickhouse_payments_shard1..3` |

Брокер работает в режиме KRaft, автосоздание топиков включено, у новых топиков одна партиция. `make kafka-schema` всё равно создаёт топики явно, чтобы они были сразу после `make setup`.

Приём описан в `sql/kafka.sql`, где `{n}` это номер шарда. `make kafka-schema` подставляет номер и выполняет файл на первой реплике шарда: `energosbyt_ch1`, `energosbyt_ch3`, `energosbyt_ch5`.
На каждом из этих узлов две Kafka-таблицы, `kafka_gauge_readings_shardN` и `kafka_payments_shardN`, и два материализованных представления, которые пишут в локальные `fact_meter_readings` и `fact_payments`.
Вторая реплика Kafka не читает, строки приходят к ней репликацией. Если бы читали обе реплики, строки задвоились бы.

Проверить консьюмеры без чтения из Kafka-таблиц:

```bash
docker exec energosbyt_ch1 clickhouse-client -q "SELECT hostName(), table, is_currently_used FROM clusterAllReplicas(energosbyt, system.kafka_consumers)"
docker exec energosbyt_kafka kafka-consumer-groups --bootstrap-server energosbyt_kafka:9092 --describe --all-groups
```

### Продюсер

Код в `app/streamer.py`, запускается сервисом `energosbyt_streamer` из того же образа, что и приложение. Сервис в профиле `manual`, поэтому `make run` его не поднимает, а `make streamer-start` запускает в фоне и сразу возвращает управление.

Продюсер берёт счета из `fact_invoice_dist` и идёт по дням с 2023-11-01 по 2026-10-31, на день уходит 0,25 с, весь период около 5 минут.
За каждый день он отправляет показания всех объектов и платежи, пришедшиеся на этот день, так что потоки перемежаются.
Сообщения одного дня копятся в буфере и уходят пачками, `linger.ms = 50`, в конце дня `flush`.

- Показания: накопительные счётчики дневного и ночного тарифа. Месячное потребление из счёта делится по дням, поэтому сумма за месяц совпадает со счётом. При замене счётчика показания начинаются с нуля.
- Платежи: 80% счетов оплачиваются одним платежом, 10% двумя частями, 10% остаются без оплаты. Платёж приходит в течение 20 дней после выставления счёта, часть после срока 10-го числа. Последние платежи приходят уже после 31 октября 2026, за счета октября.

Случайность с фиксированным seed, повторный запуск отправляет те же сообщения.
Показания при этом схлопнутся по ключу `(realty_id, reading_date)`, а платежи задвоятся, поэтому перед повторным полным прогоном нужны `make teardown` и `make setup`.

## Дашборд

Grafana поднимается с источниками данных и дашбордом «ЭнергоСбыт» из `config/grafana/`: http://localhost:3000, вход из `GRAFANA_USER` и `GRAFANA_PASSWORD`.
Плагин `grafana-clickhouse-datasource` ставится через `GF_PLUGINS_PREINSTALL` при первом старте, это занимает около минуты.

| Панель | Источник | Что показывает |
| --- | --- | --- |
| Состояние кластера | Prometheus | `up` шести узлов ClickHouse и трёх Keeper |
| Consumer lag | Prometheus | `kafka_consumergroup_lag` шести консьюмер-групп |
| Распределение показаний по шардам | ClickHouse | Число показаний на каждом шарде, `_shard_num` из `fact_meter_readings_dist` |
| Потребление по месяцам | ClickHouse | Сумма дневного и ночного потребления за месяц: разница последнего и первого показания по каждому объекту и счётчику |
| Собираемость по месяцам счетов | ClickHouse | Начислено по счетам и оплачено по `invoice_deadline`, поэтому январский платёж за декабрьский счёт попадает в декабрь |
| Собираемость, % | ClickHouse | Оплачено от начисленного за весь период |
| Топ-10 объектов за последний месяц | ClickHouse | Объекты с наибольшим потреблением в последнем месяце, за который есть показания |

Собираемость считается через `UNION ALL` счетов и платежей, а не `JOIN`: соединение двух `_dist`-таблиц ClickHouse по умолчанию запрещает.

## Данные

`make gen` запускает `gen/generate.py` и пишет CSV с заголовком в `data/`. Генерация детерминирована, повторный запуск даёт те же файлы.

| Таблица | Строк | Что внутри |
| --- | --- | --- |
| `dim_realty` | 1 000 | Пять домов, 90% квартир и 10% нежилых помещений |
| `dim_gauges` | 1 049 | Счётчик на объект плюс замены |
| `dim_tariffs` | 3 | Три версии тарифа «День-Ночь», открытая до `2099-01-01` |
| `dim_users` | 1 000 | Собственник на объект, у 10% заполнен `phone_prev` |
| `fact_gauge_bindings` | 1 098 | Установка на каждый объект, у 49 объектов аннулирование и новая установка с `version = 2` |
| `fact_invoice` | 36 000 | Счёт на объект за каждый из 36 месяцев с 2023-11 по 2026-10, цена по версии тарифа этого месяца, `deadline` 10-е число следующего месяца |

Показания и платежи датасетом не загружаются, они приходят из Kafka. Потребление для счетов генератор считает по дням в памяти.

`make load` запускает `scripts/load.sh`: по HTTP делает `TRUNCATE ... ON CLUSTER` каждой локальной таблицы и затем `INSERT ... FORMAT CSVWithNames` в её `_dist`-обёртку.
Повторная загрузка не создаёт дублей, потому что всегда начинается с пустых таблиц.
Побочный эффект: изменения, сделанные через API после загрузки, при повторном `make load` теряются.

`make load` не трогает `fact_meter_readings` и `fact_payments`, поэтому данные из Kafka при перезагрузке справочников и счетов сохраняются.

Пары установка/аннулирование ClickHouse схлопывает уже при вставке, если они попали в один блок.
Поэтому `count()` без `FINAL` показывает 1 000 привязок сразу после загрузки.

## Сценарии кластера

Все сценарии ЛР2 выполнены вручную через SQL и kafka-console-producer. Команды, вывод и что он показывает собраны в [docs/cluster-scenarios.md](docs/cluster-scenarios.md):

- показание легло на свой шард;
- репликация внутри шарда;
- корректировка из потока;
- сервис лабы 1 работает на кластере;
- отказ второй реплики;
- платежи и собираемость;
- потребление читается со всех шардов.

## Сценарии SCD

Все сценарии из задания выполнены вручную через API и SQL. Для каждого в [docs/scenarios.md](docs/scenarios.md) приведены запросы, их вывод и что он показывает:

- собственник сменил фамилию (SCD 1);
- собственник сменил телефон дважды (SCD 3);
- изменился тариф с 1 ноября (SCD 2);
- пересчёт счёта за старый месяц (SCD 2);
- корректировка показания (ReplacingMergeTree);
- замена счётчика (VersionedCollapsingMergeTree);
- ошибочная строка с лишним нулём (DELETE).

## Структура репозитория

```
.
├── app/
│   ├── main.py         # сборка приложения и обработка ошибок
│   ├── routes.py       # эндпоинты и проверка запросов
│   ├── services.py     # логика SCD и проверки существования
│   ├── repository.py   # SQL-запросы
│   ├── models.py       # тела запросов
│   ├── db.py           # клиент ClickHouse
│   └── streamer.py     # продюсер показаний и платежей в Kafka
├── gen/generate.py     # генератор датасетов
├── scripts/load.sh     # загрузка CSV в ClickHouse
├── scripts/keeper_cleanup.sh  # очистка Keeper после удаления таблиц
├── sql/schema.sql      # создание таблиц
├── sql/kafka.sql       # приём из Kafka на шарде {n}
├── sql/teardown.sql    # удаление таблиц
├── api/openapi.json    # схема API
├── docs/scenarios.md   # сценарии SCD с SQL
├── docs/cluster-scenarios.md  # сценарии кластера
├── docker-compose.yml
├── Dockerfile
├── Makefile
└── .env.local
```
