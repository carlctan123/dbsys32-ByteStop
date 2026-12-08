# ByteStop Computer Shop – Community Database System

DBSYS32 Database Systems 2 · Final Project
Group: **ByteStop**

| Member | Role |
|---|---|
| Carl Tan | Database lead (schema, MySQL script, procedural SQL) |
| Jose Rogaciano Cabulao | Back-end developer (connects the app to MySQL and MongoDB Atlas) |
| Kobe Mendoza | Front-end developer (screens and forms) |
| Jerric Calandria | Documentation and testing lead (test results, README, screenshots) |

ByteStop is a neighborhood computer shop that rents out PCs by the hour and does printing.
This system replaces the shop's paper logbook. Staff use it to start and end PC rentals, bill
customers correctly, record print jobs, load prepaid balance for members, collect customer
feedback, and see daily sales.

| Part | Technology |
|---|---|
| Relational database | MySQL / MariaDB (XAMPP), 9 tables in 3NF |
| Procedural SQL | 6 stored procedures, 3 functions, 6 triggers (5 BEFORE, 1 AFTER) |
| NoSQL database | MongoDB Atlas (free M0 cluster), 2 collections |
| Application | PHP 8 (PDO + `mongodb` extension), HTML, CSS, a little JavaScript |

## Folder structure

```
/app        PHP application (6 screens)
/database   ByteStop_M3_Database.sql  - the final MySQL script (tables, data, procedures, functions, triggers, views, tests)
/nosql      ByteStop_M4_Queries.js    - MongoDB collections, sample documents and queries
/docs       Milestone PDFs (M1 proposal, M2 data model, M3 tests, M4 evidence, M5 walkthrough, final documentation)
```

## Setup

### 1. MySQL (XAMPP)
1. Start **Apache** and **MySQL** in the XAMPP Control Panel.
2. Open http://localhost/phpmyadmin, go to the **Import** tab, choose
   `database/ByteStop_M3_Database.sql`, and click **Go**.
   The script creates the database `bytestop_db` from scratch and runs its own tests.

### 2. MongoDB Atlas
1. Create a free **M0** cluster on https://cloud.mongodb.com.
2. **Database Access**: add a database user (for example `bytestop_app`) with *Read and write to any database*.
3. **Network Access**: add your current IP address (or `0.0.0.0/0` while testing).
4. Open **MongoDB Compass**, connect with the cluster's connection string, open the
   **>_ MONGOSH** panel, and run `nosql/ByteStop_M4_Queries.js` (paste it step by step).
   This creates the database `bytestop_nosql` with the collections `customer_feedback` and `activity_logs`.

### 3. Enable MongoDB in XAMPP's PHP
1. Open http://localhost/dashboard/phpinfo.php and note the **PHP Version** (for example 8.2),
   **Thread Safety** (XAMPP: *enabled* = TS) and **Architecture** (x64).
2. Download the matching Windows DLL of the `mongodb` extension from
   https://pecl.php.net/package/mongodb/1.21.1/windows (it has builds for PHP 8.1 to 8.4).
   Choose your PHP version, **Thread Safe (TS) x64**.
3. Copy `php_mongodb.dll` from the zip into `C:\xampp\php\ext`.
4. Open `C:\xampp\php\php.ini`, add the line `extension=mongodb`, save, and **restart Apache**.
5. Check phpinfo again: a **mongodb** section should now appear.

The app uses only the extension's built-in classes (`MongoDB\Driver\Manager`), so Composer is not needed.
If the extension or Atlas is not available, the MySQL screens still work and the app shows a yellow warning.

### 4. Run the app
1. Copy this whole folder to `C:\xampp\htdocs\dbsys32-ByteStop`.
2. Copy `app/config.example.php` to `app/config.php` and fill in:
   - your MySQL user and password (XAMPP default: `root` with an empty password)
   - your Atlas connection string and password
   `config.php` is in `.gitignore`, so it is never pushed to GitHub.
3. Open http://localhost/dbsys32-ByteStop/app/login.php
4. Sample staff accounts: `admin` (owner), `jessa`, `ronald`, `kim` (cashiers).
   Passwords are stored only as bcrypt hashes; the demo password is kept outside the repository.

## Screens and the database each one uses

| # | Screen | MySQL | MongoDB Atlas |
|---|---|---|---|
| 1 | **Login** (`login.php`) | reads `staff` (password_verify) | writes `activity_logs` (login / login_failed) |
| 2 | **PC Dashboard** (`index.php`) | `v_pc_status`, **`sp_start_session`**, **`sp_end_session`**, `sp_daily_sales`; triggers on `sessions` and `payments` | writes `activity_logs` |
| 3 | **Printing** (`printing.php`) | `v_print_job_details`, **`sp_add_print_job`**, **`sp_pay_print_job`**, `fn_print_cost`; triggers on `print_jobs` and `payments` | writes `activity_logs` |
| 4 | **Members** (`customers.php`) | `customers`, `v_customer_balances`, **`sp_topup`**, `fn_customer_balance` | reads `customer_feedback` (count per member), writes `activity_logs` |
| 5 | **Feedback** (`feedback.php`) | reads `customers`, `pcs` for the drop-downs | **reads and writes `customer_feedback`** (insert, find, update, aggregate) |
| 6 | **Reports** (`reports.php`) | **`sp_daily_sales`** (2 result sets), `v_session_details` | **reads `activity_logs`** and runs 3 aggregation pipelines on `customer_feedback` |

## Business rules and what enforces them

| Rule | Enforced by |
|---|---|
| BR-1 A PC under maintenance cannot be rented. | `trg_sessions_before_insert` |
| BR-2 A PC can only have one open session at a time. | `trg_sessions_before_insert` |
| BR-3 A member can only have one open session at a time. | `trg_sessions_before_insert` |
| BR-4 Rental uses the rate at start time: minimum 30 min, then per started 15 min. | `fn_session_fee`, `trg_sessions_before_insert` (copies the rate), `sp_end_session` |
| BR-5 A finished session cannot be edited and is paid exactly once. | `trg_sessions_before_update`, `trg_payments_before_insert`, `uq_payments_session`, `sp_end_session` |
| BR-6 A print job keeps the price per page at the time it was made. | `trg_print_jobs_before_insert` |
| BR-7 Print cost = pages × copies × price, 10% off at 50+ pages; only pending jobs can be paid or cancelled; paid jobs become done. | `fn_print_cost`, `sp_pay_print_job`, `trg_print_jobs_before_update`, `trg_payments_after_insert` |
| BR-8 Walk-in customers pay cash only. | `trg_payments_before_insert` |
| BR-9 A member cannot spend more prepaid balance than they have. | `fn_customer_balance`, `trg_payments_before_insert` |
| BR-10 A top-up must be from ₱20 to ₱5,000. | `sp_topup`, `chk_topups_amount` |

## Security notes
- No passwords or connection strings are stored in the repository (`app/config.php` is ignored by Git).
- Staff passwords are hashed with `password_hash()`; every SQL query uses prepared statements.
- Every form has a CSRF token, and all output is escaped with `htmlspecialchars()`.

## Milestone tags
`m1` proposal · `m2` data model · `m3` relational build · `m4` NoSQL · `m5` app integration · `final`

## Changes after feedback
| Milestone | Instructor feedback | What was changed |
|---|---|---|
| M1 | _(write the feedback here)_ | _(write the fix here)_ |
| M2 | | |
| M3 | | |
| M4 | | |
| M5 | | |
