-- =====================================================================
-- ByteStop Computer Shop - Community Database System
-- DBSYS32 Final Project | Milestone 3: Relational Build
-- File: ByteStop_M3_Database.sql
--
-- Runs from top to bottom on an empty MySQL 8 / MariaDB 10.4+ server
-- (XAMPP: phpMyAdmin > Import > choose this file > Go, or
--  command line: mysql -u root < ByteStop_M3_Database.sql).
--
-- Contents
--   PART 1  Database and 9 tables (3NF) with PK, FK, NOT NULL, UNIQUE, CHECK, DEFAULT
--   PART 2  Functions (3) + tests
--   PART 3  Sample data (10+ rows in every main table)
--   PART 4  Triggers (5: four BEFORE, one AFTER) + tests
--   PART 5  Stored procedures (6, all with IN and OUT/result parameters) + tests
--   PART 6  Views and report queries that use the functions inside SELECT
--
-- Business rules (from the M1 proposal / M2 data model)
--   BR-1  A PC under maintenance cannot be rented.
--   BR-2  A PC can only have one open session at a time.
--   BR-3  A member can only have one open session at a time.
--   BR-4  Rental is billed at the hourly rate in effect when the session started:
--         minimum 30 minutes, then per started 15 minutes.
--   BR-5  A finished session cannot be edited, and is paid exactly once.
--   BR-6  A print job keeps the price per page in effect when it was created.
--   BR-7  Print cost = pages x copies x price; 10% off at 50+ printed pages.
--         Only pending jobs can be paid or cancelled; a paid job becomes "done".
--   BR-8  Walk-in customers pay cash only. Members can pay cash or prepaid balance.
--   BR-9  A member cannot spend more prepaid balance than they have.
--   BR-10 A top-up must be from 20 to 5,000 pesos.
--
-- Expected-error tests use the helper test_expect_error (PART 2), which runs
-- the statement and SHOWS the SIGNAL / CHECK message as a result instead of
-- stopping the script. To see a raw red error in phpMyAdmin, copy the
-- statement inside the quotes and run it by itself in the SQL tab.
-- =====================================================================

-- =====================================================================
-- PART 1  DATABASE AND TABLES
-- =====================================================================
DROP DATABASE IF EXISTS bytestop_db;
CREATE DATABASE bytestop_db CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
USE bytestop_db;

CREATE TABLE staff (
    staff_id      INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    full_name     VARCHAR(100) NOT NULL,
    username      VARCHAR(30)  NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    role          ENUM('admin','cashier') NOT NULL DEFAULT 'cashier',
    is_active     TINYINT(1) NOT NULL DEFAULT 1,
    created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_staff_username UNIQUE (username),
    CONSTRAINT chk_staff_active CHECK (is_active IN (0,1))
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 2. customers: registered members (walk-in customers are not stored)
--    The prepaid balance is NOT stored here; it is computed by
--    fn_customer_balance() from topups and payments (keeps 3NF).
-- ---------------------------------------------------------------------
CREATE TABLE customers (
    customer_id  INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    full_name    VARCHAR(100) NOT NULL,
    contact_no   VARCHAR(15)  NOT NULL,
    email        VARCHAR(100) NULL,
    member_since DATE NOT NULL DEFAULT (CURRENT_DATE),
    CONSTRAINT uq_customers_contact UNIQUE (contact_no),
    CONSTRAINT uq_customers_email   UNIQUE (email),
    CONSTRAINT chk_customers_contact CHECK (contact_no REGEXP '^09[0-9]{9}$')
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 3. pc_types: kinds of stations and their hourly rate
-- ---------------------------------------------------------------------
CREATE TABLE pc_types (
    type_id     INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    type_name   VARCHAR(30) NOT NULL,
    hourly_rate DECIMAL(8,2) NOT NULL,
    description VARCHAR(150) NULL,
    CONSTRAINT uq_pc_types_name UNIQUE (type_name),
    CONSTRAINT chk_pc_types_rate CHECK (hourly_rate > 0)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 4. pcs: individual computers. "In use" is not stored; it is derived
--    from sessions that have no end_time (see v_pc_status).
-- ---------------------------------------------------------------------
CREATE TABLE pcs (
    pc_id   INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    pc_code VARCHAR(10) NOT NULL,
    type_id INT UNSIGNED NOT NULL,
    status  ENUM('active','maintenance') NOT NULL DEFAULT 'active',
    CONSTRAINT uq_pcs_code UNIQUE (pc_code),
    CONSTRAINT fk_pcs_type FOREIGN KEY (type_id) REFERENCES pc_types(type_id)
        ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 5. sessions: one PC rental. customer_id is NULL for walk-ins.
--    rate_applied keeps the hourly rate at the time of rental, so later
--    rate changes do not rewrite old sales (historical fact, not redundancy).
-- ---------------------------------------------------------------------
CREATE TABLE sessions (
    session_id   INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    pc_id        INT UNSIGNED NOT NULL,
    customer_id  INT UNSIGNED NULL,
    staff_id     INT UNSIGNED NOT NULL,
    start_time   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    end_time     DATETIME NULL,
    rate_applied DECIMAL(8,2) NOT NULL DEFAULT 0,
    CONSTRAINT fk_sessions_pc       FOREIGN KEY (pc_id)       REFERENCES pcs(pc_id)             ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_sessions_customer FOREIGN KEY (customer_id) REFERENCES customers(customer_id) ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_sessions_staff    FOREIGN KEY (staff_id)    REFERENCES staff(staff_id)        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_sessions_time CHECK (end_time IS NULL OR end_time >= start_time)
) ENGINE=InnoDB;
CREATE INDEX idx_sessions_open ON sessions (pc_id, end_time);
CREATE INDEX idx_sessions_start ON sessions (start_time);

-- ---------------------------------------------------------------------
-- 6. print_rates: price per page by paper size and color
-- ---------------------------------------------------------------------
CREATE TABLE print_rates (
    rate_id        INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    paper_size     ENUM('Short','Long','A4') NOT NULL,
    color_mode     ENUM('Black & White','Colored') NOT NULL,
    price_per_page DECIMAL(6,2) NOT NULL,
    CONSTRAINT uq_print_rates UNIQUE (paper_size, color_mode),
    CONSTRAINT chk_print_rates_price CHECK (price_per_page > 0)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 7. print_jobs: printing requests. price_per_page is a snapshot of the
--    rate at the time of the job (same reason as sessions.rate_applied).
-- ---------------------------------------------------------------------
CREATE TABLE print_jobs (
    job_id         INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    customer_id    INT UNSIGNED NULL,
    staff_id       INT UNSIGNED NOT NULL,
    rate_id        INT UNSIGNED NOT NULL,
    file_name      VARCHAR(120) NOT NULL,
    pages          SMALLINT UNSIGNED NOT NULL,
    copies         SMALLINT UNSIGNED NOT NULL DEFAULT 1,
    price_per_page DECIMAL(6,2) NOT NULL DEFAULT 0,
    status         ENUM('pending','done','cancelled') NOT NULL DEFAULT 'pending',
    created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_print_customer FOREIGN KEY (customer_id) REFERENCES customers(customer_id) ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_print_staff    FOREIGN KEY (staff_id)    REFERENCES staff(staff_id)        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_print_rate     FOREIGN KEY (rate_id)     REFERENCES print_rates(rate_id)   ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_print_pages  CHECK (pages BETWEEN 1 AND 500),
    CONSTRAINT chk_print_copies CHECK (copies BETWEEN 1 AND 100)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 8. payments: one payment for one session OR one print job (never both).
-- ---------------------------------------------------------------------
CREATE TABLE payments (
    payment_id   INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    session_id   INT UNSIGNED NULL,
    print_job_id INT UNSIGNED NULL,
    staff_id     INT UNSIGNED NOT NULL,
    amount       DECIMAL(10,2) NOT NULL,
    method       ENUM('cash','balance') NOT NULL DEFAULT 'cash',
    paid_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_payments_session UNIQUE (session_id),
    CONSTRAINT uq_payments_job     UNIQUE (print_job_id),
    CONSTRAINT fk_payments_session FOREIGN KEY (session_id)   REFERENCES sessions(session_id) ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT fk_payments_job     FOREIGN KEY (print_job_id) REFERENCES print_jobs(job_id)   ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT fk_payments_staff   FOREIGN KEY (staff_id)     REFERENCES staff(staff_id)      ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_payments_amount CHECK (amount >= 0),
    CONSTRAINT chk_payments_one_target CHECK ((session_id IS NULL) <> (print_job_id IS NULL))
) ENGINE=InnoDB;
CREATE INDEX idx_payments_paid_at ON payments (paid_at);

-- ---------------------------------------------------------------------
-- 9. topups: prepaid load added to a member's account
-- ---------------------------------------------------------------------
CREATE TABLE topups (
    topup_id    INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    customer_id INT UNSIGNED NOT NULL,
    staff_id    INT UNSIGNED NOT NULL,
    amount      DECIMAL(10,2) NOT NULL,
    created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_topups_customer FOREIGN KEY (customer_id) REFERENCES customers(customer_id) ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_topups_staff    FOREIGN KEY (staff_id)    REFERENCES staff(staff_id)        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_topups_amount CHECK (amount BETWEEN 20 AND 5000)
) ENGINE=InnoDB;

-- Test PART 1: list the tables that were created
SHOW TABLES;

-- =====================================================================
-- PART 2  FUNCTIONS
-- =====================================================================
DELIMITER $$

-- fn_session_fee  (BR-4)
-- Rental fee: minimum 30 minutes, then billed per started 15 minutes.
CREATE FUNCTION fn_session_fee(p_minutes INT, p_hourly_rate DECIMAL(8,2))
RETURNS DECIMAL(10,2)
DETERMINISTIC NO SQL
BEGIN
    DECLARE v_billable INT;
    IF p_minutes IS NULL OR p_minutes < 0 THEN
        SET p_minutes = 0;
    END IF;
    SET v_billable = GREATEST(30, CEIL(p_minutes / 15) * 15);
    RETURN ROUND(v_billable / 60 * p_hourly_rate, 2);
END$$

-- fn_print_cost  (BR-7)
-- pages x copies x price per page, 10% off when 50 or more pages are printed.
CREATE FUNCTION fn_print_cost(p_pages INT, p_copies INT, p_price DECIMAL(6,2))
RETURNS DECIMAL(10,2)
DETERMINISTIC NO SQL
BEGIN
    DECLARE v_total_pages INT DEFAULT p_pages * p_copies;
    DECLARE v_cost DECIMAL(10,2) DEFAULT v_total_pages * p_price;
    IF v_total_pages >= 50 THEN
        SET v_cost = v_cost * 0.90;
    END IF;
    RETURN ROUND(v_cost, 2);
END$$

-- fn_customer_balance  (BR-9)
-- Prepaid balance = all top-ups minus everything paid with "balance".
-- The balance is computed, not stored, so it can never go out of sync (3NF).
CREATE FUNCTION fn_customer_balance(p_customer_id INT UNSIGNED)
RETURNS DECIMAL(10,2)
READS SQL DATA
BEGIN
    DECLARE v_in  DECIMAL(10,2) DEFAULT 0;
    DECLARE v_out DECIMAL(10,2) DEFAULT 0;

    SELECT IFNULL(SUM(amount), 0) INTO v_in
      FROM topups WHERE customer_id = p_customer_id;

    SELECT IFNULL(SUM(p.amount), 0) INTO v_out
      FROM payments p
      LEFT JOIN sessions   s ON s.session_id = p.session_id
      LEFT JOIN print_jobs j ON j.job_id     = p.print_job_id
     WHERE p.method = 'balance'
       AND COALESCE(s.customer_id, j.customer_id) = p_customer_id;

    RETURN v_in - v_out;
END$$

-- test_expect_error: TEST HELPER ONLY (not part of the app).
-- Runs a statement that should fail and shows the error message.
CREATE PROCEDURE test_expect_error(IN p_test VARCHAR(120), IN p_statement TEXT)
BEGIN
    DECLARE v_result TEXT DEFAULT 'NO ERROR - the rule was NOT enforced!';
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_result = MESSAGE_TEXT;
    SET @test_sql = p_statement;
    PREPARE test_stmt FROM @test_sql;
    EXECUTE test_stmt;
    DEALLOCATE PREPARE test_stmt;
    SELECT p_test AS test, v_result AS result_message;
END$$

DELIMITER ;

-- Tests for the functions (used inside SELECT)
SELECT 'BR-4' AS rule,
       fn_session_fee(10, 15.00)  AS `10 min Regular (expect 7.50, minimum 30 min)`,
       fn_session_fee(31, 15.00)  AS `31 min Regular (expect 11.25, rounds up to 45)`,
       fn_session_fee(120, 25.00) AS `2 hours Gaming (expect 50.00)`;
SELECT 'BR-7' AS rule,
       fn_print_cost(10, 2, 3.00) AS `20 pages (expect 60.00)`,
       fn_print_cost(25, 2, 3.00) AS `50 pages with 10% off (expect 135.00)`;
-- fn_customer_balance is tested after the sample data is loaded (PART 3).

-- =====================================================================
-- PART 3  SAMPLE DATA
-- Staff passwords are bcrypt hashes only, never plain text.
-- =====================================================================
INSERT INTO staff (staff_id, full_name, username, password_hash, role) VALUES
(1, 'Shop Owner',       'admin',  '$2y$10$OS/CxFlgW2NOMkoRv1QXUup1Lbkz.Lc8LOVu42MH5YSLS/KHx7Br.', 'admin'),
(2, 'Jessa Mae Alcos',  'jessa',  '$2y$10$OS/CxFlgW2NOMkoRv1QXUup1Lbkz.Lc8LOVu42MH5YSLS/KHx7Br.', 'cashier'),
(3, 'Ronald Cabahug',   'ronald', '$2y$10$OS/CxFlgW2NOMkoRv1QXUup1Lbkz.Lc8LOVu42MH5YSLS/KHx7Br.', 'cashier'),
(4, 'Kimberly Sanchez', 'kim',    '$2y$10$OS/CxFlgW2NOMkoRv1QXUup1Lbkz.Lc8LOVu42MH5YSLS/KHx7Br.', 'cashier');

INSERT INTO customers (customer_id, full_name, contact_no, email, member_since) VALUES
(1,  'Kyle Andrei Ompad',      '09171234501', 'kyle.ompad@example.com',  '2026-06-14'),
(2,  'Princess Joy Tabura',    '09181234502', 'pjtabura@example.com',    '2026-07-02'),
(3,  'Mark Anthony Sumalinog', '09191234503', NULL,                      '2026-08-20'),
(4,  'Bea Louise Cañete',      '09201234504', 'bea.canete@example.com',  '2026-09-11'),
(5,  'John Lloyd Bacalso',     '09211234505', 'jlbacalso@example.com',   '2026-10-05'),
(6,  'Angel Mae Pepito',       '09221234506', NULL,                      '2026-11-18'),
(7,  'Christian Dave Ybañez',  '09231234507', 'cdybanez@example.com',    '2026-06-30'),
(8,  'Rhea Mae Gonzaga',       '09241234508', 'rhea.gonzaga@example.com','2026-08-02'),
(9,  'Jerome Paul Dela Cerna', '09251234509', NULL,                      '2026-09-25'),
(10, 'Kristine Joy Labra',     '09261234510', 'kjlabra@example.com',     '2026-10-19'),
(11, 'Nathaniel Ouano',        '09271234511', 'nat.ouano@example.com',   '2026-11-03'),
(12, 'Shaira Mae Pino',        '09281234512', NULL,                      '2026-11-27');

INSERT INTO pc_types (type_id, type_name, hourly_rate, description) VALUES
(1, 'Regular',   15.00, 'Office, browsing, school work'),
(2, 'Gaming',    25.00, 'RTX graphics, 144Hz monitor'),
(3, 'Streaming', 40.00, 'Private booth, webcam, mic, RTX graphics');

INSERT INTO pcs (pc_id, pc_code, type_id) VALUES
(1,'PC-01',1),(2,'PC-02',1),(3,'PC-03',1),(4,'PC-04',1),(5,'PC-05',1),(6,'PC-06',1),
(7,'PC-07',2),(8,'PC-08',2),(9,'PC-09',2),(10,'PC-10',2),
(11,'PC-11',3),(12,'PC-12',3);

INSERT INTO print_rates (rate_id, paper_size, color_mode, price_per_page) VALUES
(1,'Short','Black & White', 3.00),
(2,'Short','Colored',      10.00),
(3,'Long', 'Black & White', 4.00),
(4,'Long', 'Colored',      12.00),
(5,'A4',   'Black & White', 3.00),
(6,'A4',   'Colored',      10.00);

INSERT INTO topups (customer_id, staff_id, amount, created_at) VALUES
(1,  2, 200.00, '2026-12-01 09:05:00'),
(2,  2, 100.00, '2026-12-01 13:20:00'),
(7,  3, 150.00, '2026-12-01 17:45:00'),
(4,  3, 300.00, '2026-12-02 16:00:00'),
(8,  4, 100.00, '2026-12-02 18:10:00'),
(5,  3,  50.00, '2026-12-03 10:10:00'),
(10, 2, 100.00, '2026-12-03 14:30:00'),
(1,  2, 100.00, '2026-12-04 18:30:00'),
(11, 4, 200.00, '2026-12-05 10:00:00'),
(9,  4,  50.00, '2026-12-05 15:20:00');

-- Finished sessions, Dec 1-5 (rate_applied = rate of the PC type at that time)
INSERT INTO sessions (session_id, pc_id, customer_id, staff_id, start_time, end_time, rate_applied) VALUES
(1,   7, 1,    2, '2026-12-01 09:10:00', '2026-12-01 11:40:00', 25.00),
(2,   1, NULL, 2, '2026-12-01 10:00:00', '2026-12-01 10:25:00', 15.00),
(3,   2, 3,    2, '2026-12-01 14:15:00', '2026-12-01 15:20:00', 15.00),
(4,   8, 7,    3, '2026-12-01 17:50:00', '2026-12-01 19:50:00', 25.00),
(5,  11, 2,    3, '2026-12-02 19:00:00', '2026-12-02 21:05:00', 40.00),
(6,   8, NULL, 3, '2026-12-02 20:30:00', '2026-12-02 22:00:00', 25.00),
(7,   3, 4,    3, '2026-12-03 08:30:00', '2026-12-03 10:00:00', 15.00),
(8,   9, 5,    2, '2026-12-03 15:45:00', '2026-12-03 17:50:00', 25.00),
(9,  12, 8,    4, '2026-12-03 18:00:00', '2026-12-03 19:00:00', 40.00),
(10,  4, NULL, 2, '2026-12-04 11:00:00', '2026-12-04 11:48:00', 15.00),
(11, 10, 1,    2, '2026-12-04 18:35:00', '2026-12-04 22:35:00', 25.00),
(12,  1, 10,   2, '2026-12-04 13:10:00', '2026-12-04 15:00:00', 15.00),
(13,  5, 6,    3, '2026-12-05 13:00:00', '2026-12-05 14:03:00', 15.00),
(14,  9, 11,   4, '2026-12-05 10:15:00', '2026-12-05 12:45:00', 25.00);

INSERT INTO payments (session_id, staff_id, amount, method, paid_at) VALUES
(1,  2, fn_session_fee(150, 25.00), 'balance', '2026-12-01 11:40:00'),
(2,  2, fn_session_fee(25,  15.00), 'cash',    '2026-12-01 10:25:00'),
(3,  2, fn_session_fee(65,  15.00), 'cash',    '2026-12-01 15:20:00'),
(4,  3, fn_session_fee(120, 25.00), 'balance', '2026-12-01 19:50:00'),
(5,  3, fn_session_fee(125, 40.00), 'balance', '2026-12-02 21:05:00'),
(6,  3, fn_session_fee(90,  25.00), 'cash',    '2026-12-02 22:00:00'),
(7,  3, fn_session_fee(90,  15.00), 'balance', '2026-12-03 10:00:00'),
(8,  2, fn_session_fee(125, 25.00), 'cash',    '2026-12-03 17:50:00'),
(9,  4, fn_session_fee(60,  40.00), 'balance', '2026-12-03 19:00:00'),
(10, 2, fn_session_fee(48,  15.00), 'cash',    '2026-12-04 11:48:00'),
(11, 2, fn_session_fee(240, 25.00), 'balance', '2026-12-04 22:35:00'),
(12, 2, fn_session_fee(110, 15.00), 'balance', '2026-12-04 15:00:00'),
(13, 3, fn_session_fee(63,  15.00), 'cash',    '2026-12-05 14:03:00'),
(14, 4, fn_session_fee(150, 25.00), 'balance', '2026-12-05 12:45:00');

-- Print jobs (price_per_page = price at that time)
INSERT INTO print_jobs (job_id, customer_id, staff_id, rate_id, file_name, pages, copies, price_per_page, status, created_at) VALUES
(1,  3,    2, 1, 'Research_Chapter1-3.docx', 42, 1,  3.00, 'done',      '2026-12-01 14:20:00'),
(2,  NULL, 2, 2, 'Poster_Intrams.pdf',        1, 3, 10.00, 'done',      '2026-12-02 09:15:00'),
(3,  4,    3, 3, 'Thesis_Final_Draft.pdf',   68, 1,  4.00, 'done',      '2026-12-03 08:40:00'),
(4,  NULL, 3, 6, 'Resume_and_Portfolio.pdf',  5, 2, 10.00, 'done',      '2026-12-04 10:30:00'),
(5,  7,    3, 1, 'Lab_Report_Physics.pdf',    8, 1,  3.00, 'done',      '2026-12-01 18:00:00'),
(6,  NULL, 2, 5, 'Enrollment_Form.pdf',       2, 2,  3.00, 'done',      '2026-12-02 08:05:00'),
(7,  10,   2, 4, 'Org_Tarpaulin_Layout.pdf',  1, 4, 12.00, 'done',      '2026-12-03 14:40:00'),
(8,  NULL, 4, 1, 'Quiz_Reviewer.docx',       15, 1,  3.00, 'done',      '2026-12-04 16:20:00'),
(9,  8,    4, 3, 'Case_Study_Final.pdf',     22, 3,  4.00, 'done',      '2026-12-05 09:30:00'),
(10, NULL, 3, 2, 'Birthday_Invite.pdf',       1, 10,10.00, 'cancelled', '2026-12-05 11:10:00'),
(11, 2,    2, 1, 'Reviewer_DBSYS.pdf',       12, 5,  3.00, 'pending',   '2026-12-05 16:00:00'),
(12, 9,    4, 6, 'Photo_Collage.pdf',         3, 1, 10.00, 'pending',   '2026-12-05 17:30:00');

INSERT INTO payments (print_job_id, staff_id, amount, method, paid_at) VALUES
(1, 2, fn_print_cost(42, 1, 3.00),  'cash',    '2026-12-01 14:30:00'),
(2, 2, fn_print_cost(1,  3, 10.00), 'cash',    '2026-12-02 09:20:00'),
(3, 3, fn_print_cost(68, 1, 4.00),  'balance', '2026-12-03 08:55:00'),
(4, 3, fn_print_cost(5,  2, 10.00), 'cash',    '2026-12-04 10:40:00'),
(5, 3, fn_print_cost(8,  1, 3.00),  'balance', '2026-12-01 18:05:00'),
(6, 2, fn_print_cost(2,  2, 3.00),  'cash',    '2026-12-02 08:10:00'),
(7, 2, fn_print_cost(1,  4, 12.00), 'balance', '2026-12-03 14:50:00'),
(8, 4, fn_print_cost(15, 1, 3.00),  'cash',    '2026-12-04 16:30:00'),
(9, 4, fn_print_cost(22, 3, 4.00),  'cash',    '2026-12-05 09:45:00');

-- One PC under repair
UPDATE pcs SET status = 'maintenance' WHERE pc_code = 'PC-06';

-- Test PART 3: row counts and fn_customer_balance inside a SELECT (BR-9)
SELECT 'staff' AS table_name, COUNT(*) AS `rows` FROM staff UNION ALL
SELECT 'customers', COUNT(*) FROM customers UNION ALL
SELECT 'pc_types', COUNT(*) FROM pc_types UNION ALL
SELECT 'pcs', COUNT(*) FROM pcs UNION ALL
SELECT 'sessions', COUNT(*) FROM sessions UNION ALL
SELECT 'print_rates', COUNT(*) FROM print_rates UNION ALL
SELECT 'print_jobs', COUNT(*) FROM print_jobs UNION ALL
SELECT 'payments', COUNT(*) FROM payments UNION ALL
SELECT 'topups', COUNT(*) FROM topups;

SELECT customer_id, full_name, fn_customer_balance(customer_id) AS prepaid_balance
FROM customers ORDER BY customer_id;

-- =====================================================================
-- PART 4  TRIGGERS
-- =====================================================================
DELIMITER $$

-- trg_sessions_before_insert  (BEFORE, BR-1, BR-2, BR-3, BR-4)
CREATE TRIGGER trg_sessions_before_insert
BEFORE INSERT ON sessions
FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(15);
    DECLARE v_rate DECIMAL(8,2);

    SELECT p.status, t.hourly_rate INTO v_status, v_rate
      FROM pcs p JOIN pc_types t ON t.type_id = p.type_id
     WHERE p.pc_id = NEW.pc_id;

    IF v_status = 'maintenance' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This PC is under maintenance and cannot be rented.';
    END IF;

    IF NEW.end_time IS NULL AND EXISTS (
        SELECT 1 FROM sessions WHERE pc_id = NEW.pc_id AND end_time IS NULL) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This PC is already in use.';
    END IF;

    IF NEW.end_time IS NULL AND NEW.customer_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM sessions WHERE customer_id = NEW.customer_id AND end_time IS NULL) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This member already has an open session on another PC.';
    END IF;

    -- BR-4: remember the hourly rate in effect right now
    IF NEW.rate_applied IS NULL OR NEW.rate_applied = 0 THEN
        SET NEW.rate_applied = v_rate;
    END IF;
END$$

-- trg_sessions_before_update  (BEFORE, BR-5)
CREATE TRIGGER trg_sessions_before_update
BEFORE UPDATE ON sessions
FOR EACH ROW
BEGIN
    IF OLD.end_time IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A finished session can no longer be changed.';
    END IF;
    IF NEW.pc_id <> OLD.pc_id OR NEW.rate_applied <> OLD.rate_applied THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The PC and rate of a session cannot be changed after it starts.';
    END IF;
END$$

-- trg_print_jobs_before_insert  (BEFORE, BR-6)
CREATE TRIGGER trg_print_jobs_before_insert
BEFORE INSERT ON print_jobs
FOR EACH ROW
BEGIN
    IF NEW.price_per_page IS NULL OR NEW.price_per_page = 0 THEN
        SET NEW.price_per_page = (SELECT price_per_page FROM print_rates WHERE rate_id = NEW.rate_id);
    END IF;
END$$

-- trg_print_jobs_before_update  (BEFORE, BR-7)
CREATE TRIGGER trg_print_jobs_before_update
BEFORE UPDATE ON print_jobs
FOR EACH ROW
BEGIN
    IF OLD.status <> 'pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only pending print jobs can be changed.';
    END IF;
END$$

-- trg_payments_before_insert  (BEFORE, BR-5, BR-7, BR-8, BR-9)
CREATE TRIGGER trg_payments_before_insert
BEFORE INSERT ON payments
FOR EACH ROW
BEGIN
    DECLARE v_customer INT UNSIGNED DEFAULT NULL;
    DECLARE v_job_status VARCHAR(10) DEFAULT NULL;
    DECLARE v_end DATETIME DEFAULT NULL;

    IF NEW.session_id IS NOT NULL THEN
        SELECT customer_id, end_time INTO v_customer, v_end FROM sessions WHERE session_id = NEW.session_id;
        IF v_end IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A session can only be paid after it ends.';
        END IF;
    ELSE
        SELECT customer_id, status INTO v_customer, v_job_status FROM print_jobs WHERE job_id = NEW.print_job_id;
        IF v_job_status <> 'pending' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only pending print jobs can be paid.';
        END IF;
    END IF;

    IF NEW.method = 'balance' THEN
        IF v_customer IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Walk-in customers must pay in cash.';
        END IF;
        IF fn_customer_balance(v_customer) < NEW.amount THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Not enough prepaid balance. Pay in cash or top up first.';
        END IF;
    END IF;
END$$

-- trg_payments_after_insert  (AFTER, BR-7)
-- As soon as a print job is paid, it is marked "done" automatically.
CREATE TRIGGER trg_payments_after_insert
AFTER INSERT ON payments
FOR EACH ROW
BEGIN
    IF NEW.print_job_id IS NOT NULL THEN
        UPDATE print_jobs SET status = 'done' WHERE job_id = NEW.print_job_id;
    END IF;
END$$

DELIMITER ;

-- Tests for the triggers ------------------------------------------------
-- BR-1: PC-06 is under maintenance
CALL test_expect_error('BR-1 rent a PC under maintenance',
    'INSERT INTO sessions (pc_id, staff_id) VALUES (6, 2)');

-- BR-4: the trigger fills in rate_applied (PC-08 is Gaming = 25.00)
INSERT INTO sessions (pc_id, customer_id, staff_id, start_time) VALUES (8, 3, 2, NOW() - INTERVAL 40 MINUTE);
SET @open_session = LAST_INSERT_ID();
SELECT session_id, pc_id, customer_id, rate_applied AS `rate_applied (expect 25.00)`
FROM sessions WHERE session_id = @open_session;

-- BR-2: PC-08 now has an open session
CALL test_expect_error('BR-2 second session on a PC in use',
    'INSERT INTO sessions (pc_id, staff_id) VALUES (8, 2)');

-- BR-3: member 3 already has an open session on PC-08
CALL test_expect_error('BR-3 member opens a second session',
    'INSERT INTO sessions (pc_id, customer_id, staff_id) VALUES (9, 3, 2)');

-- BR-5: finished sessions are final
CALL test_expect_error('BR-5 edit a finished session',
    'UPDATE sessions SET end_time = NOW() WHERE session_id = 1');
CALL test_expect_error('BR-5 pay an open session',
    CONCAT('INSERT INTO payments (session_id, staff_id, amount) VALUES (', @open_session, ', 2, 10)'));

-- BR-6: the trigger copies the current price per page (rate 4 = Long Colored 12.00)
INSERT INTO print_jobs (customer_id, staff_id, rate_id, file_name, pages, copies) VALUES (12, 2, 4, 'Trigger_Test.pdf', 2, 1);
SET @test_job = LAST_INSERT_ID();
SELECT job_id, price_per_page AS `price_per_page (expect 12.00)`, status FROM print_jobs WHERE job_id = @test_job;

-- BR-8: walk-in job paid with balance
CALL test_expect_error('BR-8 walk-in pays with balance',
    'INSERT INTO payments (session_id, staff_id, amount, method) VALUES (2, 2, 7.50, ''balance'')');

-- BR-9: member 12 has no balance
CALL test_expect_error('BR-9 pay more than the prepaid balance',
    CONCAT('INSERT INTO payments (print_job_id, staff_id, amount, method) VALUES (', @test_job, ', 2, 24, ''balance'')'));

-- BR-7 (AFTER trigger): paying the job in cash marks it "done"
INSERT INTO payments (print_job_id, staff_id, amount, method) VALUES (@test_job, 2, fn_print_cost(2, 1, 12.00), 'cash');
SELECT job_id, status AS `status (expect done)` FROM print_jobs WHERE job_id = @test_job;

-- BR-7: a done or cancelled job cannot be changed or paid again
CALL test_expect_error('BR-7 change a done print job',
    CONCAT('UPDATE print_jobs SET copies = 5 WHERE job_id = ', @test_job));
CALL test_expect_error('BR-7 pay a cancelled print job',
    'INSERT INTO payments (print_job_id, staff_id, amount) VALUES (10, 2, 100)');

-- Constraint tests (CHECK / UNIQUE)
CALL test_expect_error('BR-10 top-up above 5,000 (CHECK)',
    'INSERT INTO topups (customer_id, staff_id, amount) VALUES (1, 2, 9000)');
CALL test_expect_error('Contact number format (CHECK)',
    'INSERT INTO customers (full_name, contact_no) VALUES (''Bad Number'', ''12345'')');
CALL test_expect_error('Duplicate contact number (UNIQUE)',
    'INSERT INTO customers (full_name, contact_no) VALUES (''Copy'', ''09171234501'')');
CALL test_expect_error('Payment for session AND print job (CHECK)',
    'INSERT INTO payments (session_id, print_job_id, staff_id, amount) VALUES (1, 1, 2, 10)');

-- =====================================================================
-- PART 5  STORED PROCEDURES
-- =====================================================================
DELIMITER $$

-- sp_start_session  (BR-1..BR-4)  IN pc, customer, staff | OUT new session id
CREATE PROCEDURE sp_start_session(
    IN  p_pc_id INT UNSIGNED,
    IN  p_customer_id INT UNSIGNED,   -- NULL for a walk-in
    IN  p_staff_id INT UNSIGNED,
    OUT p_session_id INT UNSIGNED)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pcs WHERE pc_id = p_pc_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'PC not found.';
    END IF;
    INSERT INTO sessions (pc_id, customer_id, staff_id, start_time)
    VALUES (p_pc_id, p_customer_id, p_staff_id, NOW());
    SET p_session_id = LAST_INSERT_ID();
END$$

-- sp_end_session  (BR-4, BR-5, BR-8, BR-9)  IN session, method, staff | OUT amount
-- Ends the session, computes the fee and records the payment in ONE
-- transaction. If the payment is rejected, the session stays open.
CREATE PROCEDURE sp_end_session(
    IN  p_session_id INT UNSIGNED,
    IN  p_method VARCHAR(10),
    IN  p_staff_id INT UNSIGNED,
    OUT p_amount DECIMAL(10,2))
BEGIN
    DECLARE v_start DATETIME DEFAULT NULL;
    DECLARE v_end   DATETIME DEFAULT NULL;
    DECLARE v_rate  DECIMAL(8,2);
    DECLARE v_now   DATETIME DEFAULT NOW();

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_method NOT IN ('cash', 'balance') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment method must be cash or balance.';
    END IF;

    START TRANSACTION;
    SELECT start_time, end_time, rate_applied
      INTO v_start, v_end, v_rate
      FROM sessions WHERE session_id = p_session_id FOR UPDATE;

    IF v_start IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Session not found.';
    END IF;
    IF v_end IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This session has already ended.';
    END IF;

    UPDATE sessions SET end_time = v_now WHERE session_id = p_session_id;
    SET p_amount = fn_session_fee(CEIL(TIMESTAMPDIFF(SECOND, v_start, v_now) / 60), v_rate);

    INSERT INTO payments (session_id, staff_id, amount, method, paid_at)
    VALUES (p_session_id, p_staff_id, p_amount, p_method, v_now);
    COMMIT;
END$$

-- sp_add_print_job  (BR-6)  IN customer, staff, rate, file, pages, copies | OUT job id
CREATE PROCEDURE sp_add_print_job(
    IN  p_customer_id INT UNSIGNED,
    IN  p_staff_id INT UNSIGNED,
    IN  p_rate_id INT UNSIGNED,
    IN  p_file_name VARCHAR(120),
    IN  p_pages SMALLINT UNSIGNED,
    IN  p_copies SMALLINT UNSIGNED,
    OUT p_job_id INT UNSIGNED)
BEGIN
    IF TRIM(IFNULL(p_file_name, '')) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'File name is required.';
    END IF;
    INSERT INTO print_jobs (customer_id, staff_id, rate_id, file_name, pages, copies)
    VALUES (p_customer_id, p_staff_id, p_rate_id, TRIM(p_file_name), p_pages, p_copies);
    SET p_job_id = LAST_INSERT_ID();
END$$

-- sp_pay_print_job  (BR-7, BR-8, BR-9)  IN job, method, staff | OUT amount
-- The AFTER INSERT trigger on payments marks the job "done".
CREATE PROCEDURE sp_pay_print_job(
    IN  p_job_id INT UNSIGNED,
    IN  p_method VARCHAR(10),
    IN  p_staff_id INT UNSIGNED,
    OUT p_amount DECIMAL(10,2))
BEGIN
    DECLARE v_status VARCHAR(10) DEFAULT NULL;
    DECLARE v_pages INT; DECLARE v_copies INT; DECLARE v_price DECIMAL(6,2);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_method NOT IN ('cash', 'balance') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment method must be cash or balance.';
    END IF;

    START TRANSACTION;
    SELECT status, pages, copies, price_per_page
      INTO v_status, v_pages, v_copies, v_price
      FROM print_jobs WHERE job_id = p_job_id FOR UPDATE;

    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Print job not found.';
    END IF;

    SET p_amount = fn_print_cost(v_pages, v_copies, v_price);
    INSERT INTO payments (print_job_id, staff_id, amount, method)
    VALUES (p_job_id, p_staff_id, p_amount, p_method);
    COMMIT;
END$$

-- sp_topup  (BR-10)  IN customer, amount, staff | OUT new balance
CREATE PROCEDURE sp_topup(
    IN  p_customer_id INT UNSIGNED,
    IN  p_amount DECIMAL(10,2),
    IN  p_staff_id INT UNSIGNED,
    OUT p_new_balance DECIMAL(10,2))
BEGIN
    IF NOT EXISTS (SELECT 1 FROM customers WHERE customer_id = p_customer_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Member not found.';
    END IF;
    IF p_amount < 20 OR p_amount > 5000 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A top-up must be from 20 to 5,000 pesos.';
    END IF;
    INSERT INTO topups (customer_id, staff_id, amount) VALUES (p_customer_id, p_staff_id, p_amount);
    SET p_new_balance = fn_customer_balance(p_customer_id);
END$$

-- sp_daily_sales  IN date | 2 result sets: day totals, rental sales per PC type
CREATE PROCEDURE sp_daily_sales(IN p_date DATE)
BEGIN
    SELECT  p_date AS report_date,
            COUNT(p.session_id)   AS sessions_paid,
            COUNT(p.print_job_id) AS print_jobs_paid,
            IFNULL(SUM(CASE WHEN p.session_id   IS NOT NULL THEN p.amount END), 0) AS rental_sales,
            IFNULL(SUM(CASE WHEN p.print_job_id IS NOT NULL THEN p.amount END), 0) AS printing_sales,
            IFNULL(SUM(CASE WHEN p.method = 'cash'    THEN p.amount END), 0) AS cash_collected,
            IFNULL(SUM(CASE WHEN p.method = 'balance' THEN p.amount END), 0) AS paid_by_balance,
            IFNULL(SUM(p.amount), 0) AS total_sales,
            (SELECT IFNULL(SUM(amount), 0) FROM topups WHERE DATE(created_at) = p_date) AS topups_received
    FROM payments p
    WHERE DATE(p.paid_at) = p_date;

    SELECT  t.type_name,
            COUNT(*) AS sessions,
            SUM(CEIL(TIMESTAMPDIFF(SECOND, s.start_time, s.end_time) / 60)) AS minutes_used,
            SUM(p.amount) AS sales
    FROM payments p
    JOIN sessions s ON s.session_id = p.session_id
    JOIN pcs pc     ON pc.pc_id = s.pc_id
    JOIN pc_types t ON t.type_id = pc.type_id
    WHERE DATE(p.paid_at) = p_date
    GROUP BY t.type_name
    ORDER BY sales DESC;
END$$

DELIMITER ;

-- Tests for the procedures ----------------------------------------------
-- sp_start_session: walk-in on PC-03 (works)
CALL sp_start_session(3, NULL, 2, @sid);
SELECT @sid AS new_session_id, pc_id, start_time, rate_applied FROM sessions WHERE session_id = @sid;

-- sp_start_session: rules from the BEFORE INSERT trigger still apply
CALL test_expect_error('sp_start_session on a PC in use (BR-2)', 'CALL sp_start_session(3, NULL, 2, @x)');
CALL test_expect_error('sp_start_session on a missing PC',      'CALL sp_start_session(99, NULL, 2, @x)');

-- sp_end_session: walk-in cannot use balance; the session stays open (rollback)
CALL test_expect_error('sp_end_session walk-in with balance (BR-8)', CONCAT('CALL sp_end_session(', @sid, ', ''balance'', 2, @amt)'));
SELECT session_id, end_time AS `end_time (expect NULL, still open)` FROM sessions WHERE session_id = @sid;

-- sp_end_session: pay cash (works). Fee is the 30-minute minimum = 7.50
CALL sp_end_session(@sid, 'cash', 2, @amt);
SELECT @amt AS `amount charged (expect 7.50)`;
CALL test_expect_error('sp_end_session twice (BR-5)', CONCAT('CALL sp_end_session(', @sid, ', ''cash'', 2, @amt)'));

-- sp_end_session: member 3 on PC-08, pay by balance with no balance (BR-9)
CALL test_expect_error('sp_end_session member without balance (BR-9)', CONCAT('CALL sp_end_session(', @open_session, ', ''balance'', 2, @amt)'));

-- sp_topup: give member 3 some load (works), then a bad amount (BR-10)
CALL sp_topup(3, 100.00, 2, @bal);
SELECT @bal AS `new balance of member 3 (expect 100.00)`;
CALL test_expect_error('sp_topup amount too small (BR-10)', 'CALL sp_topup(3, 5, 2, @bal)');

-- now the balance payment works
CALL sp_end_session(@open_session, 'balance', 2, @amt);
SELECT @amt AS `charged for 40 min Gaming = 45 billed (expect 18.75)`, fn_customer_balance(3) AS `balance left (expect 81.25)`;

-- sp_add_print_job + sp_pay_print_job (works, AFTER trigger sets status done)
CALL sp_add_print_job(1, 2, 2, 'Colored_Chart.pdf', 2, 1, @job);
CALL sp_pay_print_job(@job, 'balance', 2, @amt);
SELECT @job AS job_id, @amt AS `amount (expect 20.00)`, status AS `status (expect done)` FROM print_jobs WHERE job_id = @job;
CALL test_expect_error('sp_add_print_job without file name', 'CALL sp_add_print_job(1, 2, 1, '' '', 1, 1, @x)');
CALL test_expect_error('sp_add_print_job with 0 pages (CHECK)', 'CALL sp_add_print_job(1, 2, 1, ''a.pdf'', 0, 1, @x)');
CALL test_expect_error('sp_pay_print_job twice (BR-7)', CONCAT('CALL sp_pay_print_job(', @job, ', ''cash'', 2, @amt)'));
CALL test_expect_error('sp_pay_print_job not enough balance (BR-9)', 'CALL sp_pay_print_job(11, ''balance'', 2, @amt)');

-- sp_daily_sales for Dec 5, 2026
CALL sp_daily_sales('2026-12-05');

-- =====================================================================
-- PART 6  VIEWS (functions used inside SELECT) - used by the app screens
-- =====================================================================

-- Current state of every PC, with the running fee of an open session
CREATE OR REPLACE VIEW v_pc_status AS
SELECT  p.pc_id, p.pc_code, t.type_name, t.hourly_rate, p.status,
        s.session_id, s.start_time,
        c.customer_id, IFNULL(c.full_name, 'Walk-in') AS customer_name,
        CASE WHEN p.status = 'maintenance' THEN 'Maintenance'
             WHEN s.session_id IS NULL   THEN 'Available'
             ELSE 'In use' END AS availability,
        CASE WHEN s.session_id IS NULL THEN NULL
             ELSE CEIL(TIMESTAMPDIFF(SECOND, s.start_time, NOW()) / 60) END AS minutes_used,
        CASE WHEN s.session_id IS NULL THEN NULL
             ELSE fn_session_fee(CEIL(TIMESTAMPDIFF(SECOND, s.start_time, NOW()) / 60), s.rate_applied) END AS running_fee
FROM pcs p
JOIN pc_types t       ON t.type_id = p.type_id
LEFT JOIN sessions s  ON s.pc_id = p.pc_id AND s.end_time IS NULL
LEFT JOIN customers c ON c.customer_id = s.customer_id;

-- Sessions with minutes used and payment
CREATE OR REPLACE VIEW v_session_details AS
SELECT  s.session_id, p.pc_code, t.type_name, s.start_time, s.end_time,
        IFNULL(c.full_name, 'Walk-in') AS customer_name, s.customer_id,
        st.full_name AS staff_name, s.rate_applied,
        CEIL(TIMESTAMPDIFF(SECOND, s.start_time, IFNULL(s.end_time, NOW())) / 60) AS minutes_used,
        pay.amount AS amount_paid, pay.method AS payment_method
FROM sessions s
JOIN pcs p           ON p.pc_id = s.pc_id
JOIN pc_types t      ON t.type_id = p.type_id
JOIN staff st        ON st.staff_id = s.staff_id
LEFT JOIN customers c ON c.customer_id = s.customer_id
LEFT JOIN payments pay ON pay.session_id = s.session_id;

-- Print jobs with their cost
CREATE OR REPLACE VIEW v_print_job_details AS
SELECT  j.job_id, j.file_name, r.paper_size, r.color_mode, j.pages, j.copies,
        j.price_per_page, fn_print_cost(j.pages, j.copies, j.price_per_page) AS total_cost,
        j.status, j.created_at, j.customer_id,
        IFNULL(c.full_name, 'Walk-in') AS customer_name,
        st.full_name AS staff_name, pay.method AS payment_method
FROM print_jobs j
JOIN print_rates r    ON r.rate_id = j.rate_id
JOIN staff st         ON st.staff_id = j.staff_id
LEFT JOIN customers c ON c.customer_id = j.customer_id
LEFT JOIN payments pay ON pay.print_job_id = j.job_id;

-- Members with their computed prepaid balance
CREATE OR REPLACE VIEW v_customer_balances AS
SELECT c.customer_id, c.full_name, c.contact_no, c.email, c.member_since,
       fn_customer_balance(c.customer_id) AS balance
FROM customers c;

-- Open sessions "right now" so the app dashboard has something to show
INSERT INTO sessions (pc_id, customer_id, staff_id, start_time) VALUES
(7,  5,    2, NOW() - INTERVAL 47 MINUTE),
(2,  NULL, 2, NOW() - INTERVAL 12 MINUTE),
(11, 1,    2, NOW() - INTERVAL 95 MINUTE);

-- Tests for the views
SELECT pc_code, type_name, availability, customer_name, minutes_used, running_fee FROM v_pc_status ORDER BY pc_code;
SELECT * FROM v_customer_balances ORDER BY balance DESC;
SELECT job_id, file_name, pages, copies, price_per_page, total_cost, status FROM v_print_job_details ORDER BY job_id;

-- Report: income per day using fn_session_fee and fn_print_cost
SELECT DATE(paid_at) AS day,
       SUM(CASE WHEN session_id IS NOT NULL THEN amount ELSE 0 END)   AS rental,
       SUM(CASE WHEN print_job_id IS NOT NULL THEN amount ELSE 0 END) AS printing,
       SUM(amount) AS total
FROM payments GROUP BY DATE(paid_at) ORDER BY day;

-- End of script
