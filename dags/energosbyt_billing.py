from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from airflow.exceptions import AirflowException
from airflow.sdk import BaseHook, dag, get_current_context, task

CONN_ID = "energosbyt_ch"
TIMEZONE = ZoneInfo("Europe/Moscow")

INSERT_SETTINGS = {
    "distributed_foreground_insert": 1,
    "insert_quorum": 2,
    "insert_deduplicate": 0,
    "parallel_distributed_insert_select": 0,
}

INVOICE_OF_MONTH = (
    "toStartOfMonth(dateSub(deadline, INTERVAL 1 MONTH)) = {month:Date}"
)
PAYMENT_OF_MONTH = (
    "toStartOfMonth(dateSub(invoice_deadline, INTERVAL 1 MONTH)) = {month:Date}"
)
MONTH_INVOICES = f"(SELECT realty_id, deadline FROM fact_invoice_dist WHERE {INVOICE_OF_MONTH})"
ORPHAN_OF_MONTH = (
    f"{PAYMENT_OF_MONTH} "
    f"AND (realty_id, invoice_deadline) GLOBAL NOT IN {MONTH_INVOICES}"
)

REFRESH_SQL = f"""
INSERT INTO mart_billing_dist (billing_month, realty_id, address, charged, paid, debt)
SELECT
    {{month:Date}},
    i.realty_id,
    r.address,
    i.charged,
    p.paid,
    toInt64(i.charged) - toInt64(p.paid)
FROM
(
    SELECT realty_id, sum(price) AS charged
    FROM fact_invoice_dist
    WHERE {INVOICE_OF_MONTH}
    GROUP BY realty_id
) AS i
GLOBAL LEFT JOIN
(
    SELECT realty_id, sum(price) AS paid
    FROM fact_payments_dist
    WHERE {PAYMENT_OF_MONTH}
        AND (realty_id, invoice_deadline) GLOBAL IN {MONTH_INVOICES}
    GROUP BY realty_id
) AS p ON p.realty_id = i.realty_id
GLOBAL LEFT JOIN dim_realty_dist AS r ON r.id = i.realty_id
"""

QUARANTINE_SQL = f"""
INSERT INTO bad_payments_dist (realty_id, user_id, price, invoice_deadline, created_at, quarantined_at)
SELECT realty_id, user_id, price, invoice_deadline, created_at, now()
FROM fact_payments_dist
WHERE {ORPHAN_OF_MONTH}
    AND (realty_id, user_id, price, invoice_deadline, created_at) GLOBAL NOT IN
    (
        SELECT realty_id, user_id, price, invoice_deadline, created_at
        FROM bad_payments_dist
    )
"""


def ch_client():
    import clickhouse_connect

    conn = BaseHook.get_connection(CONN_ID)
    return clickhouse_connect.get_client(
        host=conn.host,
        port=conn.port,
        username=conn.login,
        password=conn.password or "",
        database=conn.schema,
    )


def billing_month() -> str:
    """Месяц витрины: первое число месяца, в котором началось окно прогона."""
    start = get_current_context()["data_interval_start"].astimezone(TIMEZONE)
    return start.strftime("%Y-%m-01")


@dag(
    dag_id="energosbyt_billing",
    description="Ежемесячная витрина собираемости платежей",
    schedule="0 3 11 * *",
    start_date=datetime(2023, 11, 1, tzinfo=TIMEZONE),
    catchup=False,
    max_active_runs=1,
    default_args={"retries": 2, "retry_delay": timedelta(seconds=15)},
)
def energosbyt_billing():
    @task
    def refresh_billing_month() -> str:
        """Пересобирает партицию месяца: удаляет её и вставляет заново."""
        month = billing_month()
        partition = month[:7].replace("-", "")
        with ch_client() as client:
            client.command(
                "ALTER TABLE mart_billing ON CLUSTER energosbyt "
                f"DROP PARTITION ID '{partition}' SETTINGS alter_sync = 2"
            )
            client.command(
                REFRESH_SQL, parameters={"month": month}, settings=INSERT_SETTINGS
            )
        print(f"партиция {partition} пересобрана")
        return month

    @task
    def validate_billing(month: str) -> dict:
        """Роняет прогон при расхождении витрины со счетами, платежи-сироты только считает."""
        params = {"month": month}
        with ch_client() as client:
            rows, charged, paid = client.query(
                "SELECT count(), sum(charged), sum(paid) FROM mart_billing_dist "
                "WHERE billing_month = {month:Date}",
                parameters=params,
            ).first_row
            invoices, invoiced = client.query(
                f"SELECT count(), sum(price) FROM fact_invoice_dist WHERE {INVOICE_OF_MONTH}",
                parameters=params,
            ).first_row
            orphans = client.query(
                f"SELECT count() FROM fact_payments_dist WHERE {ORPHAN_OF_MONTH}",
                parameters=params,
            ).first_row[0]
        stats = {
            "month": month,
            "rows": rows,
            "invoices": invoices,
            "charged": charged,
            "invoiced": invoiced,
            "paid": paid,
            "orphans": orphans,
        }
        print(f"проверка витрины: {stats}")
        if rows != invoices or charged != invoiced:
            raise AirflowException(f"витрина не сходится со счетами: {stats}")
        return stats

    @task.branch
    def pick_path(stats: dict) -> str:
        return "quarantine" if stats["orphans"] else "publish"

    @task
    def quarantine(stats: dict) -> str:
        """Складывает платежи-сироты месяца в bad_payments."""
        with ch_client() as client:
            client.command(
                QUARANTINE_SQL,
                parameters={"month": stats["month"]},
                settings=INSERT_SETTINGS,
            )
        text = f"платежи без счёта отправлены в карантин: {stats['orphans']}"
        print(text)
        return text

    @task
    def publish(stats: dict) -> str:
        text = f"витрина месяца {stats['month']} опубликована"
        print(text)
        return text

    @task(trigger_rule="none_failed_min_one_success")
    def summary(stats: dict, quarantined: str | None, published: str | None) -> None:
        """Сводка прогона. От невыполненной ветки приходит None."""
        print(f"месяц:     {stats['month']}")
        print(f"начислено: {stats['charged'] / 100:.2f} руб.")
        print(f"собрано:   {stats['paid'] / 100:.2f} руб.")
        print(f"сироты:    {stats['orphans']}")
        print(f"итог:      {quarantined or published}")

    stats = validate_billing(refresh_billing_month())
    quarantined = quarantine(stats)
    published = publish(stats)
    pick_path(stats) >> [quarantined, published]
    summary(stats, quarantined, published)


energosbyt_billing()
