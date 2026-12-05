#!/usr/bin/env bash
set -e

source .env.local

url="http://$CLICKHOUSE_HOST:$CLICKHOUSE_HTTP_PORT/"
auth=(-H "X-ClickHouse-User: $CLICKHOUSE_USER" -H "X-ClickHouse-Key: $CLICKHOUSE_PASSWORD")
tables="dim_realty dim_gauges dim_tariffs dim_users fact_gauge_bindings fact_invoice"

for t in $tables; do
    curl -sS --fail-with-body "${auth[@]}" "$url" --data-binary "TRUNCATE TABLE $CLICKHOUSE_DATABASE.$t ON CLUSTER energosbyt SYNC" >/dev/null
    curl -sS --fail-with-body "${auth[@]}" "$url?distributed_foreground_insert=1&query=INSERT+INTO+$CLICKHOUSE_DATABASE.${t}_dist+FORMAT+CSVWithNames" --data-binary "@data/$t.csv"
    echo "$t loaded"
done
