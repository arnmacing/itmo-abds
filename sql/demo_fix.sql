-- Убирает платежи-сироты из факта на всех репликах. Записи в bad_payments остаются как история разбора
ALTER TABLE energosbyt.fact_payments ON CLUSTER energosbyt
DELETE WHERE realty_id = 999999
SETTINGS mutations_sync = 2;
