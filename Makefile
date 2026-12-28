include .env.local

COMPOSE = docker compose --env-file .env.local
CH = clickhouse-client --queries-file /dev/stdin
KAFKA = $(COMPOSE) exec -T energosbyt_kafka
BROKER = --bootstrap-server energosbyt_kafka:9092
TOPICS = gauges_shard1 gauges_shard2 gauges_shard3 payments_shard1 payments_shard2 payments_shard3
GROUPS = clickhouse_gauges_shard1 clickhouse_gauges_shard2 clickhouse_gauges_shard3 \
	clickhouse_payments_shard1 clickhouse_payments_shard2 clickhouse_payments_shard3

.PHONY: run rund services stop clean gen load schema kafka-schema setup teardown streamer-start streamer-stop \
	airflow-dirs airflow-wait demo-orphan demo-fix
.DEFAULT_GOAL = run

# Runs all services in detached mode.
run: airflow-dirs
	$(COMPOSE) up -d --build

# Runs all services without detached mode (for debugging).
rund: airflow-dirs
	$(COMPOSE) up --build

# Shows all service statuses.
services:
	$(COMPOSE) ps

# Stops all running services.
stop:
	$(COMPOSE) down

# Cleans up all resources including volumes.
clean:
	$(COMPOSE) down -v

# Generates datasets into data/.
gen:
	python3 gen/generate.py

# Loads CSV from data/ into ClickHouse.
load:
	./scripts/load.sh

# Creates local and Distributed tables on the cluster.
schema:
	$(COMPOSE) exec -T energosbyt_ch1 $(CH) < sql/schema.sql

# Creates Kafka topics, Kafka tables and materialized views on the first replica of each shard.
kafka-schema:
	for t in $(TOPICS); do $(KAFKA) kafka-topics $(BROKER) --create --if-not-exists --topic $$t --partitions 1; done
	for n in 1 2 3; do sed "s/{n}/$$n/g" sql/kafka.sql | $(COMPOSE) exec -T energosbyt_ch$$((2 * n - 1)) $(CH); done

# Creates the schema, generates and loads datasets.
setup: schema kafka-schema gen load

# Drops all tables, Keeper paths, Kafka topics and consumer groups.
teardown:
	$(COMPOSE) exec -T energosbyt_ch1 $(CH) < sql/teardown.sql
	./scripts/keeper_cleanup.sh
	for g in $(GROUPS); do \
		while $(KAFKA) kafka-consumer-groups $(BROKER) --describe --members --group $$g 2>/dev/null | grep -q "^$$g "; do sleep 5; done; \
	done
	-$(KAFKA) kafka-consumer-groups $(BROKER) --delete $(addprefix --group ,$(GROUPS))
	for t in $(TOPICS); do $(KAFKA) kafka-topics $(BROKER) --delete --if-exists --topic $$t; done

# Starts the producer of readings and payments in the background.
streamer-start:
	$(COMPOSE) --profile manual up -d --build energosbyt_streamer

# Stops the producer.
streamer-stop:
	$(COMPOSE) --profile manual rm -sf energosbyt_streamer

# Creates the Airflow log directory writable for the container user, on Linux Docker would create it as root.
airflow-dirs:
	@mkdir -p volume/airflow/logs
	@chmod 777 volume/airflow/logs 2>/dev/null || true

# Waits until the Airflow API, scheduler and dag processor are healthy.
airflow-wait:
	@for i in $$(seq 1 120); do \
		health=$$(curl -fs http://localhost:$(AIRFLOW_PORT)/api/v2/monitor/health | tr -d ' '); \
		if echo "$$health" | grep -q '"scheduler":{"status":"healthy"' && echo "$$health" | grep -q '"dag_processor":{"status":"healthy"'; then \
			echo "Airflow is ready: http://localhost:$(AIRFLOW_PORT)"; exit 0; \
		fi; \
		sleep 5; \
	done; \
	echo "Airflow did not become ready"; exit 1

# Adds an orphan payment to the November 2023 invoices.
demo-orphan:
	$(COMPOSE) exec -T energosbyt_ch1 $(CH) < sql/demo_orphan.sql

# Removes the orphan payment from fact_payments.
demo-fix:
	$(COMPOSE) exec -T energosbyt_ch1 $(CH) < sql/demo_fix.sql
