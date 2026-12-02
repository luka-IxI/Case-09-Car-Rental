-- Case 09: Автокөлікті жалға беру жүйесі / Система проката автомобилей
-- PostgreSQL үшін демонстрациялық сұраулар / Демонстрационные запросы для PostgreSQL.
-- Тек оқуға арналған сұрауларды жеке не топпен орындаңыз / Запросы только для чтения запускайте отдельно или группой.
-- Деректерді өзгертетін мысалдар (31–36) BEGIN/ROLLBACK ішінде орындалады / Примеры изменения данных (31–36) заключены в BEGIN/ROLLBACK.

-- ============================================================
-- SELECT сұраулары / SELECT-запросы
-- ============================================================

-- 1. Барлық филиалдар / Все филиалы
SELECT branch_code, branch_name, city
FROM branches
ORDER BY city;

-- 2. Жалға беруге қолжетімді автомобильдер / Автомобили, доступные для аренды
SELECT fleet_code, plate_number, model_year, car_status
FROM cars
WHERE car_status = 'available'
ORDER BY model_year DESC;

-- 3. Тарифі жоғары жалдау санаттары / Категории с высоким тарифом аренды
SELECT category_name, daily_rate_kzt
FROM car_categories
WHERE daily_rate_kzt >= 30000
ORDER BY daily_rate_kzt DESC;

-- 4. Белсенді клиенттер / Активные клиенты
SELECT customer_code, first_name, last_name, email
FROM customers
WHERE customer_status = 'active'
ORDER BY last_name, first_name;

-- 5. 10 пайыздық жеңілдігі бар жалдаулар / Аренды со скидкой 10 процентов
SELECT rental_code, customer_id, scheduled_pickup_at,
       scheduled_return_at, discount_pct
FROM rentals
WHERE discount_pct = 10
ORDER BY scheduled_pickup_at DESC;

-- 6. Жоспарлы қайтару күні 2027 жылдан басталатын брондалған жалдаулар / Бронирования с плановым возвратом начиная с 2027 года
SELECT rental_code, scheduled_pickup_at, scheduled_return_at, rental_status
FROM rentals
WHERE rental_status = 'reserved'
  AND scheduled_return_at >= TIMESTAMPTZ '2027-01-01 00:00:00+05'
ORDER BY scheduled_return_at;

-- 7. Құны 100 000 теңгеден асатын аяқталған жөндеу жұмыстары / Завершённые ремонты стоимостью свыше 100 000 тенге
SELECT repair_id, car_id, repair_type, completed_at, repair_cost_kzt
FROM repairs
WHERE repair_status = 'completed'
  AND repair_cost_kzt > 100000
ORDER BY repair_cost_kzt DESC;

-- 8. Төленбеген немесе ішінара төленген айыппұлдар / Неоплаченные или частично оплаченные штрафы
SELECT fine_id, rental_detail_id, fine_type, amount_kzt, fine_status
FROM fines
WHERE fine_status IN ('unpaid', 'partially_paid')
ORDER BY amount_kzt DESC;

-- 37. DISTINCT: филиалдар орналасқан бірегей қалалар / DISTINCT: уникальные города, где работают филиалы
SELECT DISTINCT city
FROM branches
ORDER BY city;

-- 38. LIKE және OR: аты немесе тегі A әрпінен басталатын клиенттер / LIKE и OR: клиенты, чьё имя или фамилия начинается на A
SELECT customer_code, first_name, last_name
FROM customers
WHERE first_name LIKE 'A%'
   OR last_name LIKE 'A%'
ORDER BY last_name, first_name
LIMIT 20;

-- 39. BETWEEN және LIMIT: жаңа автопарктегі ең көбі он автомобиль / BETWEEN и LIMIT: до десяти более новых автомобилей автопарка
SELECT fleet_code, plate_number, model_year
FROM cars
WHERE model_year BETWEEN 2020 AND 2026
ORDER BY model_year DESC
LIMIT 10;

-- 40. NOT және AND: соңғы жалдаулардың ішінен жойылмаған және (жеңілдігі бар немесе белсенді) / NOT и AND: недавние аренды, которые не отменены и (имеют скидку или активны)
SELECT rental_code, rental_status, discount_pct, scheduled_pickup_at
FROM rentals
WHERE NOT (rental_status = 'cancelled')
  AND (discount_pct = 10 OR rental_status = 'active')
ORDER BY scheduled_pickup_at DESC
LIMIT 20;

-- ============================================================
-- Жиынтық сұраулар / Агрегатные запросы: COUNT, SUM, AVG, MIN, MAX
-- ============================================================

-- 9. Мәртебесі бойынша топталған автомобильдер / Автомобили, сгруппированные по статусу
SELECT car_status, COUNT(*) AS car_count
FROM cars
GROUP BY car_status
ORDER BY car_count DESC;

-- 10. Төлемдер саны және олардың жалпы сомасы / Количество платежей и их общая сумма
SELECT COUNT(*) AS payment_count,
       SUM(amount_kzt) AS total_paid_kzt
FROM payments;

-- 11. Санаттар бойынша орташа тәуліктік жалдау тарифі / Средний тариф аренды за сутки по категориям
SELECT AVG(daily_rate_kzt) AS average_daily_rate_kzt
FROM car_categories;

-- 12. Жалдауды алудың ең ерте және ең кеш жоспарланған уақыты / Самое раннее и самое позднее запланированное получение автомобиля
SELECT MIN(scheduled_pickup_at) AS first_pickup,
       MAX(scheduled_pickup_at) AS last_pickup
FROM rentals;

-- 13. Жөндеуге жұмсалған жалпы шығын / Общие расходы на ремонт
SELECT SUM(repair_cost_kzt) AS total_repair_cost_kzt
FROM repairs;

-- ============================================================
-- GROUP BY және HAVING
-- ============================================================

-- 14. Кемінде бес жалдауы бар жалдау мәртебелері / Статусы аренды, у которых не менее пяти записей
SELECT rental_status, COUNT(*) AS rental_count
FROM rentals
GROUP BY rental_status
HAVING COUNT(*) >= 5
ORDER BY rental_count DESC;

-- 15. Әр филиалдағы автомобильдер саны / Количество автомобилей в каждом филиале
SELECT b.branch_name, COUNT(c.car_id) AS car_count
FROM branches b
JOIN cars c ON c.branch_id = b.branch_id
GROUP BY b.branch_name
HAVING COUNT(c.car_id) >= 10
ORDER BY car_count DESC;

-- 16. Кемінде 10 000 теңге айыппұлдарды түрі бойынша жинақтау / Сумма штрафов по типам с учётом штрафов от 10 000 тенге
SELECT fine_type, COUNT(*) AS fine_count,
       SUM(amount_kzt) AS total_fines_kzt
FROM fines
WHERE amount_kzt >= 10000
GROUP BY fine_type
HAVING SUM(amount_kzt) > 0
ORDER BY total_fines_kzt DESC;

-- 17. Жөндеу түрлері бойынша шығындар / Расходы по видам ремонта
SELECT repair_type, COUNT(*) AS repair_count,
       SUM(repair_cost_kzt) AS total_repair_cost_kzt
FROM repairs
GROUP BY repair_type
HAVING SUM(repair_cost_kzt) > 0
ORDER BY total_repair_cost_kzt DESC;

-- 18. Мәртебесі бойынша техникалық қызмет көрсету шығындары / Расходы на техобслуживание по статусу
SELECT maintenance_status, COUNT(*) AS service_count,
       SUM(cost_kzt) AS total_cost_kzt
FROM maintenance
GROUP BY maintenance_status
HAVING COUNT(*) >= 1
ORDER BY total_cost_kzt DESC;

-- ============================================================
-- JOIN арқылы біріктіру сұраулары / Запросы с объединением таблиц через JOIN
-- ============================================================

-- 19. Моделі, маркасы және жалдау санаты көрсетілген автомобильдер (төрт кесте) / Автомобили с моделью, маркой и категорией аренды (четыре таблицы)
SELECT c.fleet_code, c.plate_number, b.brand_name,
       m.model_name, cat.category_name
FROM cars c
JOIN car_models m ON m.model_id = c.model_id
JOIN car_brands b ON b.brand_id = m.brand_id
JOIN car_categories cat ON cat.category_id = m.category_id
ORDER BY b.brand_name, m.model_name;

-- 20. Клиент деректері көрсетілген жалдаулар / Аренды с данными клиентов
SELECT r.rental_code, c.customer_code, c.first_name, c.last_name,
       r.scheduled_pickup_at, r.scheduled_return_at, r.rental_status
FROM rentals r
JOIN customers c ON c.customer_id = r.customer_id
ORDER BY r.scheduled_pickup_at DESC;

-- 21. Автомобиль берілетін және қайтарылатын филиалдар / Филиалы выдачи и возврата автомобиля
SELECT r.rental_code,
       pickup.branch_name AS pickup_branch,
       returned.branch_name AS return_branch,
       r.rental_status
FROM rentals r
JOIN branches pickup ON pickup.branch_id = r.pickup_branch_id
JOIN branches returned ON returned.branch_id = r.return_branch_id
ORDER BY r.rental_code;

-- 22. Жалдау, клиент және брондауды рәсімдеген қызметкер (LEFT JOIN) / Аренда, клиент и сотрудник, оформивший бронирование (LEFT JOIN)
SELECT r.rental_code, c.first_name, c.last_name,
       e.first_name AS employee_first_name,
       e.last_name AS employee_last_name
FROM rentals r
JOIN customers c ON c.customer_id = r.customer_id
LEFT JOIN employees e ON e.employee_id = r.booked_by_employee_id
ORDER BY r.rental_code;

-- 23. Барлық филиалдар және оларға бекітілген автомобильдер (LEFT JOIN) / Все филиалы и закреплённые за ними автомобили (LEFT JOIN)
SELECT b.branch_name, c.fleet_code, c.plate_number, c.car_status
FROM branches b
LEFT JOIN cars c ON c.branch_id = b.branch_id
ORDER BY b.branch_name, c.fleet_code;

-- 24. Барлық филиалдар және оларға бекітілген автомобильдер (RIGHT JOIN) / Все филиалы и закреплённые за ними автомобили (RIGHT JOIN)
SELECT b.branch_name, c.fleet_code, c.plate_number, c.car_status
FROM cars c
RIGHT JOIN branches b ON b.branch_id = c.branch_id
ORDER BY b.branch_name, c.fleet_code;

-- 25. Жалдау, таңдалған автомобиль және оның моделі (төрт кесте) / Аренда, выбранный автомобиль и его модель (четыре таблицы)
SELECT r.rental_code, c.fleet_code, m.model_name,
       d.daily_rate_kzt, d.picked_up_at, d.returned_at
FROM rental_details d
JOIN rentals r ON r.rental_id = d.rental_id
JOIN cars c ON c.car_id = d.car_id
JOIN car_models m ON m.model_id = c.model_id
ORDER BY r.rental_code;

-- 26. Барлық филиалдар мен қызметкерлер (FULL OUTER JOIN) / Все филиалы и сотрудники (FULL OUTER JOIN)
SELECT b.branch_name, e.employee_code,
       e.first_name, e.last_name, e.job_title
FROM branches b
FULL OUTER JOIN employees e ON e.branch_id = b.branch_id
ORDER BY b.branch_name, e.last_name;

-- ============================================================
-- CASE қолданылатын сұраулар / Запросы с CASE
-- ============================================================

-- 27. Адамға түсінікті автомобиль мәртебесі / Понятное пользователю описание статуса автомобиля
SELECT fleet_code, plate_number, car_status,
       CASE car_status
           WHEN 'available' THEN 'Available for rental'
           WHEN 'rented' THEN 'Rented by a customer'
           WHEN 'maintenance' THEN 'Under maintenance'
           WHEN 'repair' THEN 'Under repair'
           WHEN 'cleaning' THEN 'Being cleaned'
           WHEN 'retired' THEN 'Retired'
           ELSE 'Other status'
       END AS status_description
FROM cars
ORDER BY fleet_code;

-- 28. Адамға түсінікті жалдау мәртебесі / Понятное пользователю описание статуса аренды
SELECT rental_code, rental_status,
       CASE rental_status
           WHEN 'reserved' THEN 'Reserved'
           WHEN 'active' THEN 'Active'
           WHEN 'completed' THEN 'Completed'
           WHEN 'cancelled' THEN 'Cancelled'
           ELSE 'Other status'
       END AS status_description
FROM rentals
ORDER BY rental_code;

-- 29. Жөндеу құнының санаттары / Категории стоимости ремонта
SELECT repair_id, repair_type, repair_cost_kzt,
       CASE
           WHEN repair_cost_kzt >= 200000 THEN 'High cost'
           WHEN repair_cost_kzt >= 50000 THEN 'Medium cost'
           ELSE 'Low cost'
       END AS cost_category
FROM repairs
ORDER BY repair_cost_kzt DESC;

-- 30. Қайтару кезіндегі автомобильдің күйі / Состояние автомобиля при возврате
SELECT rental_detail_id, car_id, returned_clean, returned_with_damage,
       CASE
           WHEN returned_at IS NULL THEN 'Not yet returned'
           WHEN returned_with_damage THEN 'Returned with damage'
           WHEN NOT returned_clean THEN 'Cleaning required'
           ELSE 'Returned in good condition'
       END AS return_condition
FROM rental_details
ORDER BY rental_detail_id;

-- ============================================================
-- Деректерді өзгертетін командалардың мысалы / Примеры команд, изменяющих данные.
-- Әр нөмірленген транзакцияны толық орындаңыз. ROLLBACK өзгерістерді болдырмайды / Запускайте каждую пронумерованную транзакцию целиком. ROLLBACK отменяет её изменения.
-- ============================================================

-- 31. UPDATE мысалы: бір санат тарифін уақытша көтеру / Пример UPDATE: временно повысить тариф одной категории
BEGIN;
UPDATE car_categories
SET daily_rate_kzt = daily_rate_kzt + 100
WHERE category_id = (SELECT MIN(category_id) FROM car_categories)
RETURNING category_id, category_name, daily_rate_kzt;
ROLLBACK;

-- 32. UPDATE мысалы: жалдау туралы ескертпені уақытша өзгерту / Пример UPDATE: временно изменить примечание к аренде
BEGIN;
UPDATE rentals
SET notes = COALESCE(notes, '') || ' [test UPDATE]'
WHERE rental_id = (SELECT MIN(rental_id) FROM rentals)
RETURNING rental_id, rental_code, notes;
ROLLBACK;

-- 33. DELETE мысалы: жалдауы жоқ бір клиентті уақытша жою / Пример DELETE: временно удалить клиента без аренд
BEGIN;
DELETE FROM customers
WHERE customer_id = (
    SELECT c.customer_id
    FROM customers c
    WHERE NOT EXISTS (
        SELECT 1 FROM rentals r WHERE r.customer_id = c.customer_id
    )
    ORDER BY c.customer_id
    LIMIT 1
)
RETURNING customer_id, customer_code, first_name, last_name;
ROLLBACK;

-- 34. ALTER TABLE мысалы: бағанды уақытша қосу / Пример ALTER TABLE: временно добавить столбец
BEGIN;
ALTER TABLE car_categories ADD COLUMN demo_column TEXT;
ROLLBACK;

-- 35. ALTER TABLE мысалы: бағанның түрін уақытша өзгерту / Пример ALTER TABLE: временно изменить тип столбца
BEGIN;
ALTER TABLE car_categories ADD COLUMN demo_column TEXT;
ALTER TABLE car_categories ALTER COLUMN demo_column TYPE VARCHAR(100);
ROLLBACK;

-- 36. DROP TABLE мысалы: уақытша кесте құрып, кейін жою / Пример DROP TABLE: создать и удалить временную демонстрационную таблицу
BEGIN;
CREATE TABLE demo_table_for_drop (
    demo_id INTEGER PRIMARY KEY,
    demo_note TEXT
);
DROP TABLE demo_table_for_drop;
ROLLBACK;

-- 41. FULL OUTER JOIN нәтижесін UNION арқылы модельдеу (FULL OUTER JOIN қолдауы жоқ жүйелер үшін) / Имитация FULL OUTER JOIN через UNION (для систем без встроенной поддержки FULL OUTER JOIN)
SELECT b.branch_name, e.employee_code,
       e.first_name, e.last_name, e.job_title
FROM branches b
LEFT JOIN employees e ON e.branch_id = b.branch_id
UNION
SELECT b.branch_name, e.employee_code,
       e.first_name, e.last_name, e.job_title
FROM employees e
LEFT JOIN branches b ON b.branch_id = e.branch_id
WHERE b.branch_id IS NULL
ORDER BY branch_name, last_name;

-- ============================================================
-- Case 09 жобасының міндетті бизнес-есептері / Обязательные бизнес-отчёты проекта Case 09
-- ============================================================

-- 42. 2026 жылғы бақылау кезеңінде әр автомобильдің бос тұрған уақыты / Простой каждого автомобиля за период наблюдения 2026 года.
-- Бақылау кезеңі 2026-11-14 күні аяқталады және тестілік деректердің күнімен сәйкес / Период заканчивается 2026-11-14, в соответствии со снимком тестовых данных.
WITH observation AS (
    SELECT TIMESTAMPTZ '2026-01-01 00:00:00+05' AS period_start,
           TIMESTAMPTZ '2026-11-14 00:00:00+05' AS period_end
), rented_days AS (
    SELECT c.car_id,
           SUM(
               GREATEST(
                   0,
                   EXTRACT(EPOCH FROM (
                       LEAST(COALESCE(d.returned_at, o.period_end), o.period_end)
                       - GREATEST(d.picked_up_at, o.period_start, c.acquired_on::timestamptz)
                   )) / 86400.0
               )
           ) AS days_rented
    FROM cars c
    CROSS JOIN observation o
    LEFT JOIN rental_details d
      ON d.car_id = c.car_id
     AND d.picked_up_at IS NOT NULL
     AND d.picked_up_at < o.period_end
     AND COALESCE(d.returned_at, o.period_end)
         > GREATEST(o.period_start, c.acquired_on::timestamptz)
    GROUP BY c.car_id
)
SELECT c.fleet_code,
       c.car_status,
       b.branch_name,
       ROUND((EXTRACT(EPOCH FROM (
           o.period_end - GREATEST(o.period_start, c.acquired_on::timestamptz)
       )) / 86400.0)::numeric, 1) AS days_in_fleet_during_period,
       ROUND(LEAST(COALESCE(rd.days_rented, 0),
                   EXTRACT(EPOCH FROM (
                       o.period_end - GREATEST(o.period_start, c.acquired_on::timestamptz)
                   )) / 86400.0)::numeric, 1) AS days_rented,
       ROUND(GREATEST(0,
           EXTRACT(EPOCH FROM (
               o.period_end - GREATEST(o.period_start, c.acquired_on::timestamptz)
           )) / 86400.0 - COALESCE(rd.days_rented, 0)
       )::numeric, 1) AS estimated_idle_days
FROM cars c
JOIN branches b ON b.branch_id = c.branch_id
CROSS JOIN observation o
LEFT JOIN rented_days rd ON rd.car_id = c.car_id
ORDER BY estimated_idle_days DESC, c.fleet_code;

-- 43. Есептік жалдау үлесі бойынша ең табысты модельдер / Самые доходные модели по расчётному вкладу от аренды.
-- Үлес = аяқталған жалдаулар құны − аяқталған техникалық қызмет пен жөндеу шығындары / Вклад = стоимость завершённых аренд минус расходы на завершённое ТО и ремонт.
-- Есепке жалақы, сақтандыру кірісі, жанармай, амортизация және өзге үстеме шығындар кірмейді / Не учитываются зарплаты, доход от страхования, топливо, амортизация и прочие накладные расходы.
WITH rental_revenue AS (
    SELECT m.model_id,
           COUNT(*) AS completed_rental_lines,
           SUM(d.daily_rate_kzt * r.billable_days
               * (1 - r.discount_pct / 100.0)) AS estimated_rental_revenue_kzt
    FROM rental_details d
    JOIN rentals r ON r.rental_id = d.rental_id
    JOIN cars c ON c.car_id = d.car_id
    JOIN car_models m ON m.model_id = c.model_id
    WHERE r.rental_status = 'completed'
    GROUP BY m.model_id
), direct_costs AS (
    SELECT c.model_id, SUM(x.cost_kzt) AS direct_cost_kzt
    FROM (
        SELECT car_id, cost_kzt
        FROM maintenance
        WHERE maintenance_status = 'completed'
        UNION ALL
        SELECT car_id, repair_cost_kzt AS cost_kzt
        FROM repairs
        WHERE repair_status = 'completed'
    ) x
    JOIN cars c ON c.car_id = x.car_id
    GROUP BY c.model_id
)
SELECT b.brand_name,
       m.model_name,
       COALESCE(rr.completed_rental_lines, 0) AS completed_rental_lines,
       COALESCE(rr.estimated_rental_revenue_kzt, 0) AS estimated_rental_revenue_kzt,
       COALESCE(dc.direct_cost_kzt, 0) AS maintenance_and_repair_cost_kzt,
       COALESCE(rr.estimated_rental_revenue_kzt, 0)
           - COALESCE(dc.direct_cost_kzt, 0) AS estimated_contribution_kzt
FROM car_models m
JOIN car_brands b ON b.brand_id = m.brand_id
LEFT JOIN rental_revenue rr ON rr.model_id = m.model_id
LEFT JOIN direct_costs dc ON dc.model_id = m.model_id
ORDER BY estimated_contribution_kzt DESC, b.brand_name, m.model_name;

-- 44. Филиал мен шығын түрі бойынша аяқталған техникалық қызмет пен жөндеу шығындары / Расходы на завершённое ТО и ремонт по филиалу и типу затрат.
WITH cost_events AS (
    SELECT c.branch_id, 'maintenance'::text AS cost_type, m.cost_kzt AS amount_kzt
    FROM maintenance m
    JOIN cars c ON c.car_id = m.car_id
    WHERE m.maintenance_status = 'completed'
    UNION ALL
    SELECT c.branch_id, 'repair'::text AS cost_type, r.repair_cost_kzt AS amount_kzt
    FROM repairs r
    JOIN cars c ON c.car_id = r.car_id
    WHERE r.repair_status = 'completed'
)
SELECT b.branch_name,
       e.cost_type,
       COUNT(*) AS completed_events,
       SUM(e.amount_kzt) AS total_cost_kzt
FROM cost_events e
JOIN branches b ON b.branch_id = e.branch_id
GROUP BY b.branch_name, e.cost_type
ORDER BY b.branch_name, e.cost_type;
