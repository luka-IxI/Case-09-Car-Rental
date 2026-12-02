-- =============================================================================
-- Case 09. Автокөлікті жалға беру жүйесі / Система проката автомобилей
-- Файл 01_schema.sql: структура учебной базы данных для PostgreSQL 10 и новее
-- =============================================================================
--
-- КАК ЗАПУСКАТЬ (подробности в README.md)
--   1) Создайте ПУСТУЮ базу данных, например car_rental_db, в кодировке UTF8.
--   2) Откройте Query Tool именно этой базы, загрузите файл и выполните целиком.
--   3) Затем выполните 02_seed_data.sql в той же базе.
--
-- CREATE DATABASE в этот файл не включён: команду нельзя выполнять внутри
-- транзакции и в той же сессии, где создаются таблицы. Если нужно показать её
-- отдельно, выполните одну эту команду, подключившись к базе postgres:
--   -- CREATE DATABASE car_rental_db WITH ENCODING 'UTF8';
--
-- В файле нет DROP и TRUNCATE. Весь скрипт выполняется одной транзакцией:
-- если появится ошибка, выполните ROLLBACK; исправьте причину и запустите
-- файл заново на той же пустой базе (ничего не будет создано наполовину).
--
-- Что реализовано автоматически (проверяет сама база):
--   * полный бак при выдаче: CHECK checkout_fuel_pct = 100 (таблица rental_details);
--   * любой уровень топлива 0-100% при возврате; штрафа за топливо в схеме нет:
--     в списке типов штрафов (fines.fine_type) такого типа нет;
--   * выдача и возврат фиксируются целиком: заполнены все поля либо ни одно (проверка CHECK);
--   * связи ремонтов, штрафов и платежей с арендой и машиной (составные внешние ключи);
--   * оплачиваемые сутки и тип аренды совпадают с датами (short = краткосрочная, long = долгосрочная; CHECK + функции).
-- Что база НЕ проверяет сама (применяется явным вызовом функции или запросом):
--   * правило скидки лояльности: см. fn_loyalty_discount_pct() и v_customer_loyalty;
--     CHECK допускает только значения скидки 0 и 10, но не проверяет право на неё;
--   * отсутствие пересечений аренд одной машины и согласованность car_status
--     с арендами: это обеспечено данными и проверяется запросами, не ограничением.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Вспомогательные функции (используются в CHECK таблицы rentals)
-- -----------------------------------------------------------------------------

-- УЧЕБНОЕ ДОПУЩЕНИЕ 1: оплачиваемые сутки = плановая длительность аренды в
-- часах, делённая на 24 и округлённая вверх, но не меньше 1.
-- Каждые начатые сутки оплачиваются полностью.
CREATE OR REPLACE FUNCTION fn_billable_days(p_pickup TIMESTAMPTZ, p_return TIMESTAMPTZ)
RETURNS INTEGER
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT GREATEST(1, CEIL(EXTRACT(EPOCH FROM (p_return - p_pickup)) / 86400.0))::INTEGER;
$$;

-- УЧЕБНОЕ ДОПУЩЕНИЕ 2: аренда на 14 и более оплачиваемых суток считается
-- долгосрочной (long), меньше 14 суток считается краткосрочной (short).
CREATE OR REPLACE FUNCTION fn_rental_term(p_billable_days INTEGER)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE WHEN p_billable_days >= 14 THEN 'long' ELSE 'short' END;
$$;

-- -----------------------------------------------------------------------------
-- 1. branches: филиалы (по правилам компании действуют ровно два)
-- -----------------------------------------------------------------------------
CREATE TABLE branches (
    branch_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_code  VARCHAR(10)  NOT NULL UNIQUE,
    branch_name  VARCHAR(100) NOT NULL,
    city         VARCHAR(80)  NOT NULL,
    address      VARCHAR(200) NOT NULL,
    phone        VARCHAR(30),
    opened_on    DATE         NOT NULL,
    is_active    BOOLEAN      NOT NULL DEFAULT TRUE,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- -----------------------------------------------------------------------------
-- 2. employees: сотрудники филиалов
-- -----------------------------------------------------------------------------
CREATE TABLE employees (
    employee_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    employee_code  VARCHAR(20)  NOT NULL UNIQUE,
    branch_id      BIGINT       NOT NULL REFERENCES branches (branch_id) ON DELETE RESTRICT,
    first_name     VARCHAR(80)  NOT NULL,
    last_name      VARCHAR(80)  NOT NULL,
    phone          VARCHAR(30),
    email          VARCHAR(150) NOT NULL UNIQUE,
    job_title      VARCHAR(30)  NOT NULL,
    hired_on       DATE         NOT NULL,
    is_active      BOOLEAN      NOT NULL DEFAULT TRUE,
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_employee_job_title
        CHECK (job_title IN ('director', 'branch_manager', 'rental_agent',
                             'inspector', 'mechanic', 'accountant'))
);

-- -----------------------------------------------------------------------------
-- 3. customers: клиенты (скидка лояльности не хранится: она вычисляется)
-- -----------------------------------------------------------------------------
CREATE TABLE customers (
    customer_id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_code          VARCHAR(20)  NOT NULL UNIQUE,
    first_name             VARCHAR(80)  NOT NULL,
    last_name              VARCHAR(80)  NOT NULL,
    phone                  VARCHAR(30)  NOT NULL,
    email                  VARCHAR(150) NOT NULL UNIQUE,
    driver_license_number  VARCHAR(40)  NOT NULL UNIQUE,
    license_issued_on      DATE         NOT NULL,
    license_expires_on     DATE         NOT NULL,
    date_of_birth          DATE         NOT NULL,
    customer_status        VARCHAR(20)  NOT NULL DEFAULT 'active',
    created_at             TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_customer_license_dates CHECK (license_expires_on > license_issued_on),
    CONSTRAINT chk_customer_license_after_birth CHECK (license_issued_on > date_of_birth),
    CONSTRAINT chk_customer_status CHECK (customer_status IN ('active', 'blocked'))
);

-- -----------------------------------------------------------------------------
-- 4. car_brands: марки
-- -----------------------------------------------------------------------------
CREATE TABLE car_brands (
    brand_id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    brand_name         VARCHAR(80)  NOT NULL UNIQUE,
    country_of_origin  VARCHAR(80)  NOT NULL,
    is_active          BOOLEAN      NOT NULL DEFAULT TRUE,
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- -----------------------------------------------------------------------------
-- 5. car_categories: классы автомобилей (ценовая категория проката)
--    daily_rate_kzt: ТЕКУЩИЙ тариф класса. Для уже оформленных аренд действует
--    тариф, зафиксированный в rental_details.daily_rate_kzt.
-- -----------------------------------------------------------------------------
CREATE TABLE car_categories (
    category_id     BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    category_code   VARCHAR(30)   NOT NULL UNIQUE,
    category_name   VARCHAR(100)  NOT NULL UNIQUE,
    description     TEXT,
    daily_rate_kzt  NUMERIC(12,2) NOT NULL,
    min_driver_age  SMALLINT      NOT NULL DEFAULT 21,
    is_active       BOOLEAN       NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_category_daily_rate CHECK (daily_rate_kzt > 0),
    CONSTRAINT chk_category_driver_age CHECK (min_driver_age BETWEEN 18 AND 100)
);

-- -----------------------------------------------------------------------------
-- 6. car_models: модели каталога
--    top10_rank_2025: место в опубликованном топ-10 продаж новых авто в Казахстане
--    за 2025 год (1-10). NULL означает, что модель в этот рейтинг не входит и
--    относится к учебной подборке каталога.
-- -----------------------------------------------------------------------------
CREATE TABLE car_models (
    model_id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    brand_id           BIGINT       NOT NULL REFERENCES car_brands (brand_id) ON DELETE RESTRICT,
    category_id        BIGINT       NOT NULL REFERENCES car_categories (category_id) ON DELETE RESTRICT,
    model_name         VARCHAR(100) NOT NULL,
    body_type          VARCHAR(30)  NOT NULL,
    seat_count         SMALLINT     NOT NULL DEFAULT 5,
    transmission_type  VARCHAR(20)  NOT NULL,
    fuel_type          VARCHAR(20)  NOT NULL,
    top10_rank_2025    SMALLINT     UNIQUE,
    is_active          BOOLEAN      NOT NULL DEFAULT TRUE,
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_car_model_brand_name UNIQUE (brand_id, model_name),
    CONSTRAINT chk_model_body_type
        CHECK (body_type IN ('sedan', 'hatchback', 'liftback', 'wagon', 'crossover',
                             'suv', 'minivan', 'van', 'pickup')),
    CONSTRAINT chk_model_seat_count CHECK (seat_count BETWEEN 2 AND 20),
    CONSTRAINT chk_model_transmission CHECK (transmission_type IN ('automatic', 'manual', 'other')),
    CONSTRAINT chk_model_fuel_type CHECK (fuel_type IN ('gasoline', 'diesel', 'hybrid', 'electric', 'other')),
    CONSTRAINT chk_model_top10_rank CHECK (top10_rank_2025 IS NULL OR top10_rank_2025 BETWEEN 1 AND 10)
);

-- -----------------------------------------------------------------------------
-- 7. cars: конкретные автомобили парка
--    branch_id: домашний филиал автомобиля.
--    odometer_km: последнее известное показание одометра.
--    car_status: операционное состояние на момент загрузки данных.
-- -----------------------------------------------------------------------------
CREATE TABLE cars (
    car_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    fleet_code    VARCHAR(20)  NOT NULL UNIQUE,
    plate_number  VARCHAR(30)  NOT NULL UNIQUE,
    vin_code      CHAR(17)     UNIQUE,
    model_id      BIGINT       NOT NULL REFERENCES car_models (model_id) ON DELETE RESTRICT,
    branch_id     BIGINT       NOT NULL REFERENCES branches (branch_id) ON DELETE RESTRICT,
    model_year    SMALLINT     NOT NULL,
    color         VARCHAR(40)  NOT NULL,
    odometer_km   INTEGER      NOT NULL DEFAULT 0,
    car_status    VARCHAR(20)  NOT NULL DEFAULT 'available',
    acquired_on   DATE         NOT NULL,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_car_year CHECK (model_year BETWEEN 1990 AND 2100),
    CONSTRAINT chk_car_odometer CHECK (odometer_km >= 0),
    CONSTRAINT chk_car_status
        CHECK (car_status IN ('available', 'rented', 'cleaning', 'maintenance', 'repair', 'retired')),
    CONSTRAINT chk_car_vin_length CHECK (vin_code IS NULL OR LENGTH(BTRIM(vin_code)) = 17)
);

-- -----------------------------------------------------------------------------
-- 8. rentals: договор аренды (заголовок). Запись можно создать при бронировании,
--    до выдачи автомобиля: фактические данные выдачи лежат в rental_details.
--    Статус "просрочена" не хранится: он вычисляется (active и плановый возврат
--    уже прошёл).
--    discount_pct: скидка лояльности, зафиксированная в договоре (0 или 10).
-- -----------------------------------------------------------------------------
CREATE TABLE rentals (
    rental_id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rental_code            VARCHAR(20)  NOT NULL UNIQUE,
    customer_id            BIGINT       NOT NULL REFERENCES customers (customer_id) ON DELETE RESTRICT,
    booked_by_employee_id  BIGINT       REFERENCES employees (employee_id) ON DELETE SET NULL,
    pickup_branch_id       BIGINT       NOT NULL REFERENCES branches (branch_id) ON DELETE RESTRICT,
    return_branch_id       BIGINT       NOT NULL REFERENCES branches (branch_id) ON DELETE RESTRICT,
    booked_at              TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    scheduled_pickup_at    TIMESTAMPTZ  NOT NULL,
    scheduled_return_at    TIMESTAMPTZ  NOT NULL,
    billable_days          INTEGER      NOT NULL,
    rental_term            VARCHAR(10)  NOT NULL,
    rental_status          VARCHAR(20)  NOT NULL DEFAULT 'reserved',
    rental_purpose         VARCHAR(20)  NOT NULL DEFAULT 'leisure',
    discount_pct           NUMERIC(5,2) NOT NULL DEFAULT 0,
    notes                  TEXT,
    CONSTRAINT chk_rental_dates CHECK (scheduled_return_at > scheduled_pickup_at),
    CONSTRAINT chk_rental_booking_order CHECK (booked_at <= scheduled_pickup_at),
    CONSTRAINT chk_rental_billable_days
        CHECK (billable_days = fn_billable_days(scheduled_pickup_at, scheduled_return_at)),
    CONSTRAINT chk_rental_term_values CHECK (rental_term IN ('short', 'long')),
    CONSTRAINT chk_rental_term_matches CHECK (rental_term = fn_rental_term(billable_days)),
    CONSTRAINT chk_rental_status
        CHECK (rental_status IN ('reserved', 'active', 'completed', 'cancelled')),
    CONSTRAINT chk_rental_purpose
        CHECK (rental_purpose IN ('business', 'leisure', 'event', 'other')),
    CONSTRAINT chk_rental_discount CHECK (discount_pct IN (0, 10))
);

-- -----------------------------------------------------------------------------
-- 9. rental_details: автомобили в аренде (связующая таблица rentals <-> cars, M:M)
--    Поля выдачи и возврата пустые до соответствующего события.
--    daily_rate_kzt: тариф за сутки, зафиксированный в договоре на момент
--    бронирования (история тарифов).
-- -----------------------------------------------------------------------------
CREATE TABLE rental_details (
    rental_detail_id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rental_id                BIGINT        NOT NULL REFERENCES rentals (rental_id) ON DELETE RESTRICT,
    car_id                   BIGINT        NOT NULL REFERENCES cars (car_id) ON DELETE RESTRICT,
    daily_rate_kzt           NUMERIC(12,2) NOT NULL,
    issued_by_employee_id    BIGINT        REFERENCES employees (employee_id) ON DELETE SET NULL,
    received_by_employee_id  BIGINT        REFERENCES employees (employee_id) ON DELETE SET NULL,
    picked_up_at             TIMESTAMPTZ,
    checkout_odometer_km     INTEGER,
    checkout_fuel_pct        SMALLINT,
    returned_at              TIMESTAMPTZ,
    return_odometer_km       INTEGER,
    return_fuel_pct          SMALLINT,
    returned_clean           BOOLEAN,
    returned_with_damage     BOOLEAN,
    quick_check_notes        TEXT,
    CONSTRAINT uq_rental_car UNIQUE (rental_id, car_id),
    CONSTRAINT uq_detail_rental UNIQUE (rental_detail_id, rental_id),
    CONSTRAINT uq_detail_car UNIQUE (rental_detail_id, car_id),
    CONSTRAINT chk_detail_rate CHECK (daily_rate_kzt > 0),
    -- выдача: время, пробег и топливо заполняются только вместе
    CONSTRAINT chk_detail_checkout_all_or_none CHECK (
        (picked_up_at IS NULL AND checkout_odometer_km IS NULL AND checkout_fuel_pct IS NULL)
        OR
        (picked_up_at IS NOT NULL AND checkout_odometer_km IS NOT NULL AND checkout_fuel_pct IS NOT NULL)
    ),
    -- при выдаче бак всегда полный
    CONSTRAINT chk_detail_checkout_full_tank
        CHECK (checkout_fuel_pct IS NULL OR checkout_fuel_pct = 100),
    CONSTRAINT chk_detail_checkout_odometer
        CHECK (checkout_odometer_km IS NULL OR checkout_odometer_km >= 0),
    -- возврат: время, пробег, топливо, чистота и повреждения заполняются только вместе
    CONSTRAINT chk_detail_return_all_or_none CHECK (
        (returned_at IS NULL AND return_odometer_km IS NULL AND return_fuel_pct IS NULL
            AND returned_clean IS NULL AND returned_with_damage IS NULL)
        OR
        (returned_at IS NOT NULL AND return_odometer_km IS NOT NULL AND return_fuel_pct IS NOT NULL
            AND returned_clean IS NOT NULL AND returned_with_damage IS NOT NULL)
    ),
    CONSTRAINT chk_detail_return_needs_pickup CHECK (returned_at IS NULL OR picked_up_at IS NOT NULL),
    CONSTRAINT chk_detail_return_time CHECK (returned_at IS NULL OR returned_at >= picked_up_at),
    CONSTRAINT chk_detail_return_odometer
        CHECK (return_odometer_km IS NULL OR return_odometer_km >= checkout_odometer_km),
    -- при возврате допустим любой уровень топлива от 0 до 100% (штрафа за топливо нет)
    CONSTRAINT chk_detail_return_fuel
        CHECK (return_fuel_pct IS NULL OR return_fuel_pct BETWEEN 0 AND 100)
);

-- -----------------------------------------------------------------------------
-- 10. insurance: полисы, оформленные на автомобиль в конкретной аренде (0..1 на строку)
--     premium_kzt: стоимость полиса для компании.
--     Статус полиса не хранится: он вычисляется по датам и статусу аренды.
-- -----------------------------------------------------------------------------
CREATE TABLE insurance (
    insurance_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rental_detail_id  BIGINT        NOT NULL UNIQUE REFERENCES rental_details (rental_detail_id) ON DELETE RESTRICT,
    provider_name     VARCHAR(120)  NOT NULL,
    policy_number     VARCHAR(60)   NOT NULL UNIQUE,
    coverage_type     VARCHAR(30)   NOT NULL,
    valid_from        DATE          NOT NULL,
    valid_to          DATE          NOT NULL,
    premium_kzt       NUMERIC(12,2) NOT NULL,
    deductible_kzt    NUMERIC(12,2) NOT NULL DEFAULT 0,
    created_at        TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_insurance_dates CHECK (valid_to >= valid_from),
    CONSTRAINT chk_insurance_coverage CHECK (coverage_type IN ('basic', 'comprehensive', 'premium')),
    CONSTRAINT chk_insurance_premium CHECK (premium_kzt >= 0),
    CONSTRAINT chk_insurance_deductible CHECK (deductible_kzt >= 0)
);

-- -----------------------------------------------------------------------------
-- 11. maintenance: плановое техническое обслуживание (ТО)
--     Стоимость указывается только у завершённых работ.
-- -----------------------------------------------------------------------------
CREATE TABLE maintenance (
    maintenance_id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    car_id                    BIGINT        NOT NULL REFERENCES cars (car_id) ON DELETE RESTRICT,
    performed_by_employee_id  BIGINT        REFERENCES employees (employee_id) ON DELETE SET NULL,
    maintenance_type          VARCHAR(40)   NOT NULL,
    service_provider          VARCHAR(120),
    scheduled_on              DATE          NOT NULL,
    completed_on              DATE,
    odometer_km               INTEGER       NOT NULL,
    cost_kzt                  NUMERIC(12,2) NOT NULL DEFAULT 0,
    maintenance_status        VARCHAR(20)   NOT NULL DEFAULT 'planned',
    notes                     TEXT,
    created_at                TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_maint_type
        CHECK (maintenance_type IN ('oil_change', 'tire_service', 'brake_service', 'technical_inspection')),
    CONSTRAINT chk_maint_status
        CHECK (maintenance_status IN ('planned', 'in_progress', 'completed', 'cancelled')),
    CONSTRAINT chk_maint_dates CHECK (completed_on IS NULL OR completed_on >= scheduled_on),
    CONSTRAINT chk_maint_completed_date CHECK ((maintenance_status = 'completed') = (completed_on IS NOT NULL)),
    CONSTRAINT chk_maint_odometer CHECK (odometer_km >= 0),
    CONSTRAINT chk_maint_cost CHECK (cost_kzt >= 0),
    CONSTRAINT chk_maint_cost_only_completed CHECK (maintenance_status = 'completed' OR cost_kzt = 0)
);

-- -----------------------------------------------------------------------------
-- 12. repairs: ремонты. rental_detail_id заполняется, если повреждение найдено
--     при возврате; составной внешний ключ гарантирует, что эта строка аренды
--     относится именно к той машине, которая указана в car_id.
-- -----------------------------------------------------------------------------
CREATE TABLE repairs (
    repair_id                BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    car_id                   BIGINT        NOT NULL REFERENCES cars (car_id) ON DELETE RESTRICT,
    rental_detail_id         BIGINT,
    reported_by_employee_id  BIGINT        REFERENCES employees (employee_id) ON DELETE SET NULL,
    repair_type              VARCHAR(30)   NOT NULL,
    problem_description      TEXT          NOT NULL,
    reported_at              TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    completed_at             TIMESTAMPTZ,
    repair_cost_kzt          NUMERIC(12,2) NOT NULL DEFAULT 0,
    customer_charge_kzt      NUMERIC(12,2) NOT NULL DEFAULT 0,
    repair_status            VARCHAR(20)   NOT NULL DEFAULT 'open',
    notes                    TEXT,
    CONSTRAINT fk_repair_detail_car
        FOREIGN KEY (rental_detail_id, car_id)
        REFERENCES rental_details (rental_detail_id, car_id) ON DELETE RESTRICT,
    CONSTRAINT chk_repair_type
        CHECK (repair_type IN ('body', 'glass', 'engine', 'suspension', 'electrical', 'interior')),
    CONSTRAINT chk_repair_status
        CHECK (repair_status IN ('open', 'in_progress', 'completed', 'cancelled')),
    CONSTRAINT chk_repair_completed_at CHECK ((repair_status = 'completed') = (completed_at IS NOT NULL)),
    CONSTRAINT chk_repair_time_order CHECK (completed_at IS NULL OR completed_at >= reported_at),
    CONSTRAINT chk_repair_cost CHECK (repair_cost_kzt >= 0),
    CONSTRAINT chk_repair_charge CHECK (customer_charge_kzt >= 0 AND customer_charge_kzt <= repair_cost_kzt)
);

-- -----------------------------------------------------------------------------
-- 13. fines: штрафы и начисления клиенту.
--     Типов штрафа четыре; штрафа за топливо нет (правило компании).
--     Составной внешний ключ гарантирует, что rental_detail_id принадлежит
--     той же аренде, которая указана в rental_id.
-- -----------------------------------------------------------------------------
CREATE TABLE fines (
    fine_id                BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rental_id              BIGINT        NOT NULL REFERENCES rentals (rental_id) ON DELETE RESTRICT,
    rental_detail_id       BIGINT,
    issued_by_employee_id  BIGINT        REFERENCES employees (employee_id) ON DELETE SET NULL,
    fine_type              VARCHAR(30)   NOT NULL,
    description            TEXT          NOT NULL,
    amount_kzt             NUMERIC(12,2) NOT NULL,
    issued_at              TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    due_at                 TIMESTAMPTZ,
    fine_status            VARCHAR(20)   NOT NULL DEFAULT 'unpaid',
    notes                  TEXT,
    CONSTRAINT uq_fine_rental UNIQUE (fine_id, rental_id),
    CONSTRAINT fk_fine_detail_rental
        FOREIGN KEY (rental_detail_id, rental_id)
        REFERENCES rental_details (rental_detail_id, rental_id) ON DELETE RESTRICT,
    CONSTRAINT chk_fine_type
        CHECK (fine_type IN ('late_return', 'unclean_return', 'damage', 'traffic_violation')),
    CONSTRAINT chk_fine_amount CHECK (amount_kzt > 0),
    CONSTRAINT chk_fine_status CHECK (fine_status IN ('unpaid', 'partially_paid', 'paid', 'cancelled')),
    CONSTRAINT chk_fine_due CHECK (due_at IS NULL OR due_at >= issued_at),
    -- штраф за состояние или нарушение относится к конкретной машине в аренде
    CONSTRAINT chk_fine_detail_required
        CHECK (fine_type = 'late_return' OR rental_detail_id IS NOT NULL)
);

-- -----------------------------------------------------------------------------
-- 14. payments: платежи по арендам и штрафам.
--     Составной внешний ключ гарантирует, что штраф, который оплачивается,
--     относится к той же аренде, что и платёж.
-- -----------------------------------------------------------------------------
CREATE TABLE payments (
    payment_id                BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    payment_code              VARCHAR(24)   NOT NULL UNIQUE,
    rental_id                 BIGINT        NOT NULL REFERENCES rentals (rental_id) ON DELETE RESTRICT,
    fine_id                   BIGINT,
    payment_kind              VARCHAR(20)   NOT NULL,
    amount_kzt                NUMERIC(12,2) NOT NULL,
    paid_at                   TIMESTAMPTZ,
    payment_method            VARCHAR(20)   NOT NULL,
    payment_status            VARCHAR(20)   NOT NULL DEFAULT 'pending',
    processed_by_employee_id  BIGINT        REFERENCES employees (employee_id) ON DELETE SET NULL,
    external_reference        VARCHAR(100),
    notes                     TEXT,
    created_at                TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_payment_fine_rental
        FOREIGN KEY (fine_id, rental_id)
        REFERENCES fines (fine_id, rental_id) ON DELETE RESTRICT,
    CONSTRAINT chk_payment_kind CHECK (payment_kind IN ('rental', 'fine')),
    CONSTRAINT chk_payment_amount CHECK (amount_kzt > 0),
    CONSTRAINT chk_payment_method CHECK (payment_method IN ('cash', 'card', 'bank_transfer', 'online')),
    CONSTRAINT chk_payment_status CHECK (payment_status IN ('pending', 'succeeded', 'failed', 'refunded')),
    -- платёж типа fine всегда связан со штрафом, платёж за аренду - никогда
    CONSTRAINT chk_payment_fine_link CHECK ((payment_kind = 'fine') = (fine_id IS NOT NULL)),
    -- время платежа пусто только у ожидающих платежей
    CONSTRAINT chk_payment_paid_at CHECK ((payment_status = 'pending') = (paid_at IS NULL))
);

-- -----------------------------------------------------------------------------
-- 15. Скидка лояльности: функция и представление
--     ПРАВИЛО (учебное): скидка 10% полагается клиенту, у которого к моменту
--     бронирования есть не менее трёх ЗАВЕРШЁННЫХ аренд и нет неоплаченных штрафов.
--     Штраф считается неоплаченным на момент p_as_of, если он выставлен до этого
--     момента, не аннулирован и сумма успешных платежей по нему на этот момент
--     меньше суммы штрафа.
--     ВАЖНО: это не ограничение таблицы и не триггер. База сама не заставляет
--     подставлять результат функции: при создании аренды значение для
--     rentals.discount_pct нужно получить вызовом fn_loyalty_discount_pct(...).
--     CHECK таблицы rentals лишь допускает значения 0 и 10.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_loyalty_discount_pct(
    p_customer_id BIGINT,
    p_as_of TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
)
RETURNS NUMERIC
LANGUAGE sql
STABLE
AS $$
    SELECT (CASE
        WHEN (
            SELECT COUNT(*)
            FROM (
                SELECT r.rental_id
                FROM rentals r
                JOIN rental_details d ON d.rental_id = r.rental_id
                WHERE r.customer_id = p_customer_id
                  AND r.rental_status = 'completed'
                GROUP BY r.rental_id
                HAVING MAX(d.returned_at) <= p_as_of
            ) AS completed_rentals
        ) >= 3
        AND NOT EXISTS (
            SELECT 1
            FROM fines f
            JOIN rentals fr ON fr.rental_id = f.rental_id
            WHERE fr.customer_id = p_customer_id
              AND f.fine_status <> 'cancelled'
              AND f.issued_at <= p_as_of
              AND f.amount_kzt > COALESCE((
                    SELECT SUM(p.amount_kzt)
                    FROM payments p
                    WHERE p.fine_id = f.fine_id
                      AND p.payment_status = 'succeeded'
                      AND p.paid_at <= p_as_of
              ), 0)
        )
        THEN 10
        ELSE 0
    END)::NUMERIC;
$$;

-- Текущее состояние лояльности каждого клиента (на момент выполнения запроса)
CREATE OR REPLACE VIEW v_customer_loyalty AS
SELECT
    c.customer_id,
    c.customer_code,
    c.first_name,
    c.last_name,
    (SELECT COUNT(*)
       FROM rentals r
      WHERE r.customer_id = c.customer_id
        AND r.rental_status = 'completed')                     AS completed_rentals,
    (SELECT COUNT(*)
       FROM fines f
       JOIN rentals fr ON fr.rental_id = f.rental_id
      WHERE fr.customer_id = c.customer_id
        AND f.fine_status IN ('unpaid', 'partially_paid'))     AS unpaid_fines,
    fn_loyalty_discount_pct(c.customer_id)                     AS discount_pct_now
FROM customers c;

-- -----------------------------------------------------------------------------
-- 16. Индексы для внешних ключей и частых фильтров
--     (PostgreSQL не создаёт индексы по столбцам внешних ключей автоматически)
-- -----------------------------------------------------------------------------
CREATE INDEX idx_employees_branch          ON employees (branch_id);
CREATE INDEX idx_car_models_category       ON car_models (category_id);
CREATE INDEX idx_cars_branch_status        ON cars (branch_id, car_status);
CREATE INDEX idx_cars_model                ON cars (model_id);
CREATE INDEX idx_rentals_customer          ON rentals (customer_id, scheduled_pickup_at);
CREATE INDEX idx_rentals_status_pickup     ON rentals (rental_status, scheduled_pickup_at);
CREATE INDEX idx_rentals_pickup_branch     ON rentals (pickup_branch_id);
CREATE INDEX idx_rentals_return_branch     ON rentals (return_branch_id);
CREATE INDEX idx_rentals_booked_by         ON rentals (booked_by_employee_id);
CREATE INDEX idx_rental_details_car        ON rental_details (car_id, picked_up_at);
CREATE INDEX idx_maintenance_car           ON maintenance (car_id, scheduled_on);
CREATE INDEX idx_maintenance_performed_by  ON maintenance (performed_by_employee_id);
CREATE INDEX idx_repairs_car               ON repairs (car_id, reported_at);
CREATE INDEX idx_repairs_detail            ON repairs (rental_detail_id);
CREATE INDEX idx_fines_rental              ON fines (rental_id, fine_status);
CREATE INDEX idx_fines_detail              ON fines (rental_detail_id);
CREATE INDEX idx_payments_rental           ON payments (rental_id, paid_at);
CREATE INDEX idx_payments_fine             ON payments (fine_id);

-- -----------------------------------------------------------------------------
-- 17. Комментарии к таблицам и ключевым столбцам (словарь для документации)
-- -----------------------------------------------------------------------------
COMMENT ON TABLE branches        IS 'Филиалы компании. Правило компании: действуют ровно два филиала.';
COMMENT ON TABLE employees       IS 'Сотрудники филиалов с должностью и рабочим email.';
COMMENT ON TABLE customers       IS 'Клиенты проката. Скидка лояльности не хранится, а вычисляется функцией fn_loyalty_discount_pct.';
COMMENT ON TABLE car_brands      IS 'Справочник марок автомобилей.';
COMMENT ON TABLE car_categories  IS 'Классы (ценовые категории) проката с текущим суточным тарифом.';
COMMENT ON TABLE car_models      IS 'Каталог моделей. Первые десять моделей помечены местом в опубликованном топ-10 продаж 2025 года, остальные сорок - учебная подборка.';
COMMENT ON TABLE cars            IS 'Конкретные автомобили парка с внутренним кодом CAR-0001 и тестовым номером.';
COMMENT ON TABLE rentals         IS 'Договоры аренды (заголовок): клиент, филиалы, плановые даты, статус, скидка.';
COMMENT ON TABLE rental_details  IS 'Автомобили в аренде (связующая таблица M:M) с тарифом договора, выдачей и возвратом.';
COMMENT ON TABLE insurance       IS 'Полисы, оформленные на автомобиль в конкретной аренде.';
COMMENT ON TABLE maintenance     IS 'Учёт технического обслуживания автомобилей.';
COMMENT ON TABLE repairs         IS 'Ремонты автомобилей, в том числе после повреждений при возврате.';
COMMENT ON TABLE fines           IS 'Штрафы и начисления клиентам: просрочка, грязный возврат, повреждение, нарушение ПДД.';
COMMENT ON TABLE payments        IS 'Платежи по арендам и штрафам со статусами.';

COMMENT ON COLUMN car_models.top10_rank_2025      IS 'Место в опубликованном топ-10 продаж новых автомобилей в Казахстане за 2025 год. NULL означает учебную подборку.';
COMMENT ON COLUMN car_categories.daily_rate_kzt   IS 'Текущий тариф класса за сутки в тенге. Прошлые договоры хранят свой тариф в rental_details.daily_rate_kzt.';
COMMENT ON COLUMN cars.car_status                 IS 'Операционное состояние на момент загрузки данных: available, rented, cleaning, maintenance, repair, retired.';
COMMENT ON COLUMN rentals.billable_days           IS 'Оплачиваемые сутки: плановая длительность в часах / 24, округление вверх, минимум 1 (CHECK и fn_billable_days).';
COMMENT ON COLUMN rentals.rental_term             IS 'short - до 13 оплачиваемых суток, long - от 14 (учебное допущение, fn_rental_term).';
COMMENT ON COLUMN rentals.discount_pct            IS 'Скидка лояльности из договора: 0 или 10. Право на скидку определяет fn_loyalty_discount_pct, а не ограничение таблицы.';
COMMENT ON COLUMN rental_details.daily_rate_kzt   IS 'Тариф за сутки, зафиксированный в договоре на момент бронирования.';
COMMENT ON COLUMN rental_details.checkout_fuel_pct IS 'Уровень топлива при выдаче: всегда 100 (CHECK), пусто до выдачи.';
COMMENT ON COLUMN rental_details.return_fuel_pct  IS 'Уровень топлива при возврате: любое значение 0-100, штрафа за топливо нет.';
COMMENT ON COLUMN rental_details.returned_clean   IS 'Результат короткой проверки при возврате: машина чистая (TRUE) или требует уборки (FALSE).';
COMMENT ON COLUMN rental_details.returned_with_damage IS 'Результат короткой проверки при возврате: найдены новые повреждения (TRUE) или нет (FALSE).';
COMMENT ON COLUMN insurance.premium_kzt           IS 'Стоимость полиса для компании.';
COMMENT ON COLUMN maintenance.cost_kzt            IS 'Стоимость работ, указывается только у завершённого ТО.';
COMMENT ON COLUMN repairs.customer_charge_kzt     IS 'Часть стоимости ремонта, выставленная клиенту (соответствующий штраф damage).';
COMMENT ON COLUMN payments.payment_status         IS 'pending - ожидается, succeeded - проведён, failed - отклонён, refunded - возвращён клиенту.';

COMMIT;
