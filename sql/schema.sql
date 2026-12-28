CREATE DATABASE IF NOT EXISTS energosbyt ON CLUSTER energosbyt;

-- Объекты недвижимости
CREATE TABLE IF NOT EXISTS energosbyt.dim_realty ON CLUSTER energosbyt
(
    id          UInt64   COMMENT 'Идентификатор объекта',
    address     String   COMMENT 'Адрес дома',
    square      UInt32   COMMENT 'Площадь, м²',
    type        String   COMMENT 'flat - квартира, nrcp - нежилое помещение',
    number      String   COMMENT 'Номер квартиры (для нежилых помещений пусто)',
    rooms       UInt8    COMMENT 'Количество комнат',
    floor       UInt8    COMMENT 'Этаж',
    porch       UInt8    COMMENT 'Подъезд',
    created_at  DateTime DEFAULT now() COMMENT 'Дата создания записи'
)
ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/dim_realty', '{replica}')
ORDER BY id;

-- Счётчики
CREATE TABLE IF NOT EXISTS energosbyt.dim_gauges ON CLUSTER energosbyt
(
    id          UInt64   COMMENT 'Идентификатор счётчика',
    name        String   COMMENT 'Модель счётчика',
    country     String   COMMENT 'Страна производства',
    created_at  DateTime DEFAULT now() COMMENT 'Дата создания записи'
)
ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/dim_gauges', '{replica}')
ORDER BY id;

-- Тарифы
CREATE TABLE IF NOT EXISTS energosbyt.dim_tariffs ON CLUSTER energosbyt
(
    id                UInt64   COMMENT 'Идентификатор тарифа',
    name              String   COMMENT 'Название тарифа',
    price_day_kwph    UInt32   COMMENT 'Цена кВт/ч в дневное время, копейки',
    price_night_kwph  UInt32   COMMENT 'Цена кВт/ч в ночное время, копейки',
    valid_from        DateTime COMMENT 'Начало действия версии тарифа',
    valid_to          DateTime DEFAULT toDateTime('2099-01-01 00:00:00') COMMENT 'Конец действия версии (2099-01-01 00:00:00 у открытой)',
    created_at        DateTime DEFAULT now() COMMENT 'Дата создания записи',
    updated_at        DateTime DEFAULT now() COMMENT 'Версия строки для ReplacingMergeTree'
)
ENGINE = ReplicatedReplacingMergeTree('/clickhouse/tables/{shard}/dim_tariffs', '{replica}', updated_at)
ORDER BY (id, valid_from);

-- Собственники
CREATE TABLE IF NOT EXISTS energosbyt.dim_users ON CLUSTER energosbyt
(
    id          UInt64   COMMENT 'Идентификатор собственника',
    fio         String   COMMENT 'ФИО (SCD 1: перезаписывается)',
    phone       String   COMMENT 'Текущий телефон (SCD 3)',
    phone_prev  String   DEFAULT '' COMMENT 'Предыдущий телефон, пусто если его не было (SCD 3)',
    created_at  DateTime DEFAULT now() COMMENT 'Дата создания записи',
    updated_at  DateTime DEFAULT now() COMMENT 'Версия строки для ReplacingMergeTree'
)
ENGINE = ReplicatedReplacingMergeTree('/clickhouse/tables/{shard}/dim_users', '{replica}', updated_at)
ORDER BY id;

-- Установка счётчика на объект
CREATE TABLE IF NOT EXISTS energosbyt.fact_gauge_bindings ON CLUSTER energosbyt
(
    gauge_id    UInt64   COMMENT 'Идентификатор счётчика',
    realty_id   UInt64   COMMENT 'Идентификатор объекта',
    created_at  DateTime DEFAULT now() COMMENT 'Дата создания записи',
    sign        Int8     COMMENT '1 - установка, -1 - аннулирование',
    version     UInt64   COMMENT 'Версия привязки'
)
ENGINE = ReplicatedVersionedCollapsingMergeTree('/clickhouse/tables/{shard}/fact_gauge_bindings', '{replica}', sign, version)
ORDER BY (realty_id, gauge_id, version);

-- Показания счётчиков по дням
CREATE TABLE IF NOT EXISTS energosbyt.fact_meter_readings ON CLUSTER energosbyt
(
    realty_id     UInt64   COMMENT 'Идентификатор объекта',
    user_id       UInt64   COMMENT 'Идентификатор собственника',
    tariff_id     UInt64   COMMENT 'Идентификатор тарифа, по которому считается счёт',
    gauge_id      UInt64   COMMENT 'Идентификатор счётчика',
    reading_date  Date     COMMENT 'Дата показания',
    day_kw        UInt32   COMMENT 'Показание дневного счётчика, кВт/ч',
    night_kw      UInt32   COMMENT 'Показание ночного счётчика, кВт/ч',
    created_at    DateTime DEFAULT now() COMMENT 'Время передачи показания, побеждает последняя запись'
)
ENGINE = ReplicatedReplacingMergeTree('/clickhouse/tables/{shard}/fact_meter_readings', '{replica}', created_at)
PARTITION BY toYYYYMM(reading_date)
ORDER BY (realty_id, reading_date);

-- Счета
CREATE TABLE IF NOT EXISTS energosbyt.fact_invoice ON CLUSTER energosbyt
(
    realty_id   UInt64   COMMENT 'Идентификатор объекта',
    user_id     UInt64   COMMENT 'Идентификатор собственника',
    tariff_id   UInt64   COMMENT 'Идентификатор тарифа',
    gauge_id    UInt64   COMMENT 'Идентификатор счётчика',
    day_kw      UInt32   COMMENT 'Потреблённые кВт/ч дневного тарифа',
    night_kw    UInt32   COMMENT 'Потреблённые кВт/ч ночного тарифа',
    price       UInt64   COMMENT 'Сумма счёта, копейки',
    deadline    Date     COMMENT 'Срок оплаты',
    created_at  DateTime DEFAULT now() COMMENT 'Дата выставления счёта'
)
ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/fact_invoice', '{replica}')
PARTITION BY toYear(created_at)
ORDER BY (realty_id, created_at);

-- Платежи
CREATE TABLE IF NOT EXISTS energosbyt.fact_payments ON CLUSTER energosbyt
(
    realty_id         UInt64   COMMENT 'Идентификатор объекта',
    user_id           UInt64   COMMENT 'Идентификатор собственника',
    price             UInt64   COMMENT 'Сумма платежа, копейки',
    invoice_deadline  Date     COMMENT 'Срок оплаты счёта, за который сделан платёж',
    created_at        DateTime DEFAULT now() COMMENT 'Дата платежа'
)
ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/fact_payments', '{replica}')
PARTITION BY toYear(invoice_deadline)
ORDER BY (realty_id, invoice_deadline, created_at);

-- Distributed-обёртки
CREATE TABLE IF NOT EXISTS energosbyt.dim_realty_dist ON CLUSTER energosbyt AS energosbyt.dim_realty
ENGINE = Distributed(energosbyt, energosbyt, dim_realty, (id - 1) % 3);

CREATE TABLE IF NOT EXISTS energosbyt.dim_gauges_dist ON CLUSTER energosbyt AS energosbyt.dim_gauges
ENGINE = Distributed(energosbyt, energosbyt, dim_gauges, (id - 1) % 3);

CREATE TABLE IF NOT EXISTS energosbyt.dim_tariffs_dist ON CLUSTER energosbyt AS energosbyt.dim_tariffs
ENGINE = Distributed(energosbyt, energosbyt, dim_tariffs, (id - 1) % 3);

CREATE TABLE IF NOT EXISTS energosbyt.dim_users_dist ON CLUSTER energosbyt AS energosbyt.dim_users
ENGINE = Distributed(energosbyt, energosbyt, dim_users, (id - 1) % 3);

CREATE TABLE IF NOT EXISTS energosbyt.fact_gauge_bindings_dist ON CLUSTER energosbyt AS energosbyt.fact_gauge_bindings
ENGINE = Distributed(energosbyt, energosbyt, fact_gauge_bindings, (realty_id - 1) % 3);

CREATE TABLE IF NOT EXISTS energosbyt.fact_meter_readings_dist ON CLUSTER energosbyt AS energosbyt.fact_meter_readings
ENGINE = Distributed(energosbyt, energosbyt, fact_meter_readings, (realty_id - 1) % 3);

CREATE TABLE IF NOT EXISTS energosbyt.fact_invoice_dist ON CLUSTER energosbyt AS energosbyt.fact_invoice
ENGINE = Distributed(energosbyt, energosbyt, fact_invoice, (realty_id - 1) % 3);

CREATE TABLE IF NOT EXISTS energosbyt.fact_payments_dist ON CLUSTER energosbyt AS energosbyt.fact_payments
ENGINE = Distributed(energosbyt, energosbyt, fact_payments, (realty_id - 1) % 3);

-- Витрина: строка на объект за месяц счетов
CREATE TABLE IF NOT EXISTS energosbyt.mart_billing ON CLUSTER energosbyt
(
    billing_month  Date    COMMENT 'Первое число месяца, за который выставлены счета',
    realty_id      UInt64  COMMENT 'Идентификатор объекта',
    address        String  COMMENT 'Адрес дома из dim_realty',
    charged        UInt64  COMMENT 'Начислено, копейки',
    paid           UInt64  COMMENT 'Оплачено по этим счетам, копейки',
    debt           Int64   COMMENT 'Долг charged - paid, отрицательный при переплате'
)
ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/mart_billing', '{replica}')
PARTITION BY toYYYYMM(billing_month)
ORDER BY realty_id;

-- Платежи, для которых нет счёта
CREATE TABLE IF NOT EXISTS energosbyt.bad_payments ON CLUSTER energosbyt
(
    realty_id         UInt64   COMMENT 'Идентификатор объекта',
    user_id           UInt64   COMMENT 'Идентификатор собственника',
    price             UInt64   COMMENT 'Сумма платежа, копейки',
    invoice_deadline  Date     COMMENT 'Срок оплаты счёта, за который сделан платёж',
    created_at        DateTime COMMENT 'Дата платежа',
    quarantined_at    DateTime COMMENT 'Когда DAG положил платёж в карантин'
)
ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/bad_payments', '{replica}')
PARTITION BY toYear(invoice_deadline)
ORDER BY (invoice_deadline, realty_id, created_at);

CREATE TABLE IF NOT EXISTS energosbyt.mart_billing_dist ON CLUSTER energosbyt AS energosbyt.mart_billing
ENGINE = Distributed(energosbyt, energosbyt, mart_billing, (realty_id - 1) % 3);

CREATE TABLE IF NOT EXISTS energosbyt.bad_payments_dist ON CLUSTER energosbyt AS energosbyt.bad_payments
ENGINE = Distributed(energosbyt, energosbyt, bad_payments, (realty_id - 1) % 3);
