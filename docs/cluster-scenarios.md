# Сценарии кластера

Все сценарии выполнены после `make setup` и полного прогона продюсера (`make streamer-start`, около 5 минут). SQL запускался так:

```bash
docker compose exec energosbyt_ch1 clickhouse-client --query "..."
```

Контрольные сообщения отправлялись через kafka-console-producer, по одному JSON на строку:

```bash
docker compose exec energosbyt_kafka kafka-console-producer --bootstrap-server localhost:9092 --topic gauges_shard1
```

Даты контрольных показаний взяты после конца периода, 2026-11-01 и позже, чтобы не пересекаться с потоком продюсера.

## Показание легло на свой шард

Объект 1 идёт в `gauges_shard1`, потому что `(1 - 1) % 3 + 1 = 1`.

```json
{"realty_id": 1, "user_id": 1, "tariff_id": 1, "gauge_id": 1, "reading_date": "2026-11-01", "day_kw": 1250, "night_kw": 300, "created_at": "2026-11-01 20:00:00"}
```

```sql
SELECT hostName() AS host, count()
FROM clusterAllReplicas(energosbyt, energosbyt.fact_meter_readings)
WHERE realty_id = 1 AND reading_date = '2026-11-01'
GROUP BY host ORDER BY host
-- energosbyt_ch1  1
-- energosbyt_ch2  1
```

Строка есть только на ch1 и ch2, это шард 1. На остальных узлах её нет, поэтому они не попали в результат.

## Репликация внутри шарда

```sql
SELECT hostName() AS host, count()
FROM clusterAllReplicas(energosbyt, energosbyt.fact_meter_readings)
GROUP BY host ORDER BY host
-- energosbyt_ch1  366065
-- energosbyt_ch2  366065
-- energosbyt_ch3  364968
-- energosbyt_ch4  364968
-- energosbyt_ch5  364968
-- energosbyt_ch6  364968

SELECT hostName() AS host, count()
FROM clusterAllReplicas(energosbyt, energosbyt.fact_payments)
GROUP BY host ORDER BY host
-- energosbyt_ch1  12017
-- energosbyt_ch2  12017
-- energosbyt_ch3  12038
-- energosbyt_ch4  12038
-- energosbyt_ch5  11952
-- energosbyt_ch6  11952
```

Kafka читают только ch1, ch3 и ch5, но у второй реплики каждого шарда столько же строк: они пришли репликацией. На шарде 1 на одну строку больше, это контрольное показание из первого сценария.

## Корректировка из потока

То же показание за ту же дату, но с более поздним `created_at`:

```json
{"realty_id": 1, "user_id": 1, "tariff_id": 1, "gauge_id": 1, "reading_date": "2026-11-01", "day_kw": 1260, "night_kw": 300, "created_at": "2026-11-01 21:00:00"}
```

```sql
SELECT day_kw, night_kw, created_at
FROM energosbyt.fact_meter_readings_dist
WHERE realty_id = 1 AND reading_date = '2026-11-01'
ORDER BY created_at
-- 1250  300  2026-11-01 20:00:00
-- 1260  300  2026-11-01 21:00:00

SELECT day_kw, night_kw, created_at
FROM energosbyt.fact_meter_readings_dist FINAL
WHERE realty_id = 1 AND reading_date = '2026-11-01'
-- 1260  300  2026-11-01 21:00:00
```

Без `FINAL` видны обе строки, пока куски не слились. С `FINAL` остаётся одна, с последним `created_at`. Обе строки лежат на одном шарде, поэтому `ReplacingMergeTree` может их схлопнуть.

## Сервис лабы 1 работает на кластере

```bash
curl 'localhost:8000/realty/1/readings?date_from=2026-10-31&date_to=2026-11-01'
# {"readings":[
#   {"reading_date":"2026-10-31","user_id":1,"tariff_id":1,"gauge_id":1,"day_kw":10957,"night_kw":5992},
#   {"reading_date":"2026-11-01","user_id":1,"tariff_id":1,"gauge_id":1,"day_kw":1260,"night_kw":300}
# ],"count":2}
```

Одна строка за каждую дату, за 2026-11-01 отдаётся скорректированное значение 1260. Сервис читает `fact_meter_readings_dist FINAL`.

## Отказ второй реплики

Останавливаем вторую реплику шарда 1 и отправляем в `gauges_shard1` три показания объекта 4, `(4 - 1) % 3 + 1 = 1`:

```bash
docker compose stop energosbyt_ch2
```

```json
{"realty_id": 4, "user_id": 4, "tariff_id": 1, "gauge_id": 4, "reading_date": "2026-11-01", "day_kw": 900, "night_kw": 200, "created_at": "2026-11-01 20:00:00"}
{"realty_id": 4, "user_id": 4, "tariff_id": 1, "gauge_id": 4, "reading_date": "2026-11-02", "day_kw": 910, "night_kw": 205, "created_at": "2026-11-02 20:00:00"}
{"realty_id": 4, "user_id": 4, "tariff_id": 1, "gauge_id": 4, "reading_date": "2026-11-03", "day_kw": 920, "night_kw": 210, "created_at": "2026-11-03 20:00:00"}
```

```sql
SELECT hostName() AS host, count()
FROM clusterAllReplicas(energosbyt, energosbyt.fact_meter_readings)
WHERE realty_id = 4 AND reading_date >= '2026-11-01'
GROUP BY host ORDER BY host
SETTINGS skip_unavailable_shards = 1
-- energosbyt_ch1  3
```

Поток продолжает писаться на первую реплику, ch2 недоступна.

```bash
docker compose start energosbyt_ch2
```

```sql
SELECT hostName() AS host, count()
FROM clusterAllReplicas(energosbyt, energosbyt.fact_meter_readings)
WHERE realty_id = 4 AND reading_date >= '2026-11-01'
GROUP BY host ORDER BY host
-- energosbyt_ch1  3
-- energosbyt_ch2  3

SELECT hostName() AS host, count()
FROM clusterAllReplicas(energosbyt, energosbyt.fact_meter_readings)
GROUP BY host ORDER BY host
-- energosbyt_ch1  366069
-- energosbyt_ch2  366069
-- ...
```

После старта ch2 забрала пропущенные куски у ch1 через Keeper, счётчики реплик снова совпадают.

## Платежи и собираемость

```sql
SELECT
    (SELECT sum(price) FROM energosbyt.fact_invoice_dist) AS charged,
    (SELECT sum(price) FROM energosbyt.fact_payments_dist) AS paid,
    round(paid / charged * 100, 1) AS percent
-- 6797055410  6111895960  89.9
```

Оплачено больше нуля и меньше начисленного: 10% счетов продюсер оставляет без оплаты. На дашборде панель «Собираемость, %» показывает 89,9%, а на графике «Собираемость по месяцам счетов» оплаченное ниже начисленного в каждом месяце.

## Потребление читается со всех шардов

```sql
SELECT count() AS months, min(month), max(month)
FROM (
    SELECT DISTINCT toStartOfMonth(reading_date) AS month
    FROM energosbyt.fact_meter_readings_dist
    WHERE reading_date <= '2026-10-31'
)
-- 36  2023-11-01  2026-10-01
```

Панель «Потребление по месяцам» после полного прогона показывает все 36 месяцев с 2023-11 по 2026-10. Запрос идёт через `fact_meter_readings_dist`, то есть собирает данные со всех трёх шардов. Контрольные показания из сценариев выше добавляют на график маленький столбик за 2026-11.
