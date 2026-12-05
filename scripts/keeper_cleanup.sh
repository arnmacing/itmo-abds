#!/usr/bin/env bash
set -e

keeper() {
    docker compose --env-file .env.local exec -T energosbyt_keeper1 clickhouse-keeper-client -p 9181 -q "$1"
}

keeper "rmr /clickhouse/tables"

# Сам узел очереди не удаляем, иначе нумерация задач начнётся заново и узлы кластера их пропустят
query=""
for task in $(keeper "ls /clickhouse/task_queue/ddl"); do
    query+="rmr /clickhouse/task_queue/ddl/$task; "
done
if [ -n "$query" ]; then
    keeper "$query"
fi
