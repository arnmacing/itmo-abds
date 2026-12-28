-- Платёж в срок ноябрьских счетов 2023 от объекта 999999, которого нет в dim_realty и fact_invoice
INSERT INTO energosbyt.fact_payments_dist (realty_id, user_id, price, invoice_deadline, created_at)
SETTINGS distributed_foreground_insert = 1, insert_quorum = 2
VALUES (999999, 1, 77777, '2023-12-10', now());
