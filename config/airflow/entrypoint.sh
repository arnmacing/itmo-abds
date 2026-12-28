#!/usr/bin/env bash
set -e

python - <<'PY'
import json
import os

env = os.environ
with open("/opt/airflow/passwords.json", "w") as f:
    json.dump({env["AIRFLOW_USER"]: env["AIRFLOW_PASSWORD"]}, f)
with open("/opt/airflow/connections.json", "w") as f:
    json.dump(
        {
            "energosbyt_ch": {
                "conn_type": "generic",
                "description": "Кластер ClickHouse, HTTP-интерфейс",
                "host": env["CLICKHOUSE_HOST"],
                "port": int(env["CLICKHOUSE_HTTP_PORT"]),
                "login": env["CLICKHOUSE_USER"],
                "password": env["CLICKHOUSE_PASSWORD"],
                "schema": env["CLICKHOUSE_DATABASE"],
            }
        },
        f,
    )
PY

AIRFLOW__API_AUTH__JWT_SECRET=$(python -c "import secrets; print(secrets.token_hex(32))")
AIRFLOW__API__SECRET_KEY=$AIRFLOW__API_AUTH__JWT_SECRET
export AIRFLOW__API_AUTH__JWT_SECRET AIRFLOW__API__SECRET_KEY

airflow db migrate
airflow connections import --overwrite /opt/airflow/connections.json

airflow dag-processor &
airflow scheduler &
airflow api-server --host 0.0.0.0 --port 8080 &

wait -n
exit 1
