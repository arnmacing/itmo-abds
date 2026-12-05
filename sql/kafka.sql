-- Приём потока на первой реплике шарда {n}

CREATE TABLE IF NOT EXISTS energosbyt.kafka_gauge_readings_shard{n}
(
    realty_id     UInt64,
    user_id       UInt64,
    tariff_id     UInt64,
    gauge_id      UInt64,
    reading_date  Date,
    day_kw        UInt32,
    night_kw      UInt32,
    created_at    DateTime
)
ENGINE = Kafka
SETTINGS
    kafka_broker_list = 'energosbyt_kafka:9092',
    kafka_topic_list = 'gauges_shard{n}',
    kafka_group_name = 'clickhouse_gauges_shard{n}',
    kafka_format = 'JSONEachRow',
    kafka_num_consumers = 1;

CREATE MATERIALIZED VIEW IF NOT EXISTS energosbyt.mv_kafka_to_meter_readings_shard{n}
TO energosbyt.fact_meter_readings AS
SELECT realty_id, user_id, tariff_id, gauge_id, reading_date, day_kw, night_kw, created_at
FROM energosbyt.kafka_gauge_readings_shard{n};

CREATE TABLE IF NOT EXISTS energosbyt.kafka_payments_shard{n}
(
    realty_id         UInt64,
    user_id           UInt64,
    price             UInt64,
    invoice_deadline  Date,
    created_at        DateTime
)
ENGINE = Kafka
SETTINGS
    kafka_broker_list = 'energosbyt_kafka:9092',
    kafka_topic_list = 'payments_shard{n}',
    kafka_group_name = 'clickhouse_payments_shard{n}',
    kafka_format = 'JSONEachRow',
    kafka_num_consumers = 1;

CREATE MATERIALIZED VIEW IF NOT EXISTS energosbyt.mv_kafka_to_payments_shard{n}
TO energosbyt.fact_payments AS
SELECT realty_id, user_id, price, invoice_deadline, created_at
FROM energosbyt.kafka_payments_shard{n};
