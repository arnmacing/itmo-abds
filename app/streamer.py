import calendar
import json
import os
import random
import time
from collections import defaultdict
from datetime import date, datetime, timedelta

from confluent_kafka import Producer

from app.db import rows

PERIOD_FROM = date(2023, 11, 1)
PERIOD_TO = date(2026, 10, 31)
DAY_SECONDS = 0.25

rng = random.Random(42)
producer = Producer(
    {
        "bootstrap.servers": f"{os.environ['KAFKA_HOST']}:{os.environ['KAFKA_PORT']}",
        "linger.ms": 50,
    }
)


def send(stream, message):
    """Кладёт сообщение в буфер продюсера, топик выбирается по шарду объекта."""
    shard = (message["realty_id"] - 1) % 3 + 1
    producer.produce(f"{stream}_shard{shard}", json.dumps(message, default=str))


def at(day, hour):
    """Время в течение дня с точностью до минуты."""
    return datetime(day.year, day.month, day.day, hour, rng.randint(0, 59))


def daily(total, day):
    """Доля месячного потребления за день, за месяц в сумме ровно total."""
    days = calendar.monthrange(day.year, day.month)[1]
    return total * day.day // days - total * (day.day - 1) // days


def plan_payments(invoices):
    """Платежи по дням: 80% счетов целиком, 10% двумя частями, 10% без оплаты."""
    plan = defaultdict(list)
    for inv in invoices:
        r = rng.random()
        if r < 0.8:
            parts = [inv["price"]]
        elif r < 0.9:
            half = inv["price"] // 2
            parts = [half, inv["price"] - half]
        else:
            continue
        for price in parts:
            day = inv["created_at"].date() + timedelta(days=rng.randint(0, 20))
            plan[day].append(
                {
                    "realty_id": inv["realty_id"],
                    "user_id": inv["user_id"],
                    "price": price,
                    "invoice_deadline": inv["deadline"],
                    "created_at": at(day, rng.randint(8, 22)),
                }
            )
    return plan


def main():
    """Проходит период по дням: показания всех объектов и платежи этого дня."""
    invoices = rows("""
        SELECT realty_id, user_id, tariff_id, gauge_id, day_kw, night_kw, price, deadline, created_at
        FROM fact_invoice_dist
        """)
    usage = {}
    for inv in invoices:
        # счёт за месяц выставляется 1-го числа следующего месяца
        month = (inv["created_at"] - timedelta(days=1)).date().replace(day=1)
        usage[(inv["realty_id"], month)] = inv
    payments = plan_payments(invoices)
    meters = {inv["realty_id"]: {"gauge_id": 0} for inv in invoices}

    day, last = PERIOD_FROM, max(payments)
    while day <= last:
        if day <= PERIOD_TO:
            for realty_id, meter in meters.items():
                inv = usage[(realty_id, day.replace(day=1))]
                if meter["gauge_id"] != inv["gauge_id"]:
                    meter.update(gauge_id=inv["gauge_id"], day_kw=0, night_kw=0)
                meter["day_kw"] += daily(inv["day_kw"], day)
                meter["night_kw"] += daily(inv["night_kw"], day)
                send(
                    "gauges",
                    {
                        "realty_id": realty_id,
                        "user_id": inv["user_id"],
                        "tariff_id": inv["tariff_id"],
                        **meter,
                        "reading_date": day,
                        "created_at": at(day, 20),
                    },
                )
        for payment in payments.get(day, []):
            send("payments", payment)
        producer.flush()
        print(day, flush=True)
        day += timedelta(days=1)
        time.sleep(DAY_SECONDS)


if __name__ == "__main__":
    main()
