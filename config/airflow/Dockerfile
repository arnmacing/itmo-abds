FROM apache/airflow:3.1.0

RUN pip install --no-cache-dir clickhouse-connect==0.8.8

COPY --chmod=755 entrypoint.sh /energosbyt-entrypoint.sh

ENTRYPOINT ["/usr/bin/dumb-init", "--", "/energosbyt-entrypoint.sh"]
