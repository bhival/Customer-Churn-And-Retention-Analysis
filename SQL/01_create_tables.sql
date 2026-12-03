-- ConnectSphere | Create the schema before importing the cleaned CSVs in Workbench.
CREATE DATABASE IF NOT EXISTS connect_sphere CHARACTER SET utf8mb4;
USE connect_sphere;

CREATE TABLE IF NOT EXISTS users (
    `user_id` VARCHAR(24) PRIMARY KEY,
    `signup_at` DATETIME NOT NULL,
    `platform` VARCHAR(30),
    `acquisition_channel` VARCHAR(50),
    `city` VARCHAR(80)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS app_events (
    `event_id` VARCHAR(24) PRIMARY KEY,
    `user_id` VARCHAR(24) NOT NULL,
    `session_id` VARCHAR(48),
    `event_at` DATETIME NOT NULL,
    `event_name` VARCHAR(64) NOT NULL,
    `platform` VARCHAR(30),
    INDEX idx_event_user_time (user_id, event_at),
    INDEX idx_event_name_user_time (event_name, user_id, event_at),
    FOREIGN KEY (user_id) REFERENCES users (user_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS subscriptions (
    `subscription_id` VARCHAR(24) PRIMARY KEY,
    `user_id` VARCHAR(24) NOT NULL,
    `plan` VARCHAR(32) NOT NULL,
    `billing_interval` VARCHAR(16) NOT NULL,
    `recurring_price` DECIMAL(12,2) NOT NULL,
    `currency` CHAR(3) NOT NULL,
    `started_at` DATETIME NOT NULL,
    `cancellation_requested_at` DATETIME,
    `access_ended_at` DATETIME,
    `status` VARCHAR(32) NOT NULL,
    `end_reason` VARCHAR(64),
    FOREIGN KEY (user_id) REFERENCES users (user_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS payment_attempts (
    `attempt_id` VARCHAR(24) PRIMARY KEY,
    `subscription_id` VARCHAR(24) NOT NULL,
    `invoice_id` VARCHAR(40) NOT NULL,
    `attempt_number` INT NOT NULL,
    `attempted_at` DATETIME NOT NULL,
    `amount` DECIMAL(12,2) NOT NULL,
    `currency` CHAR(3) NOT NULL,
    `status` VARCHAR(32) NOT NULL,
    `failure_code` VARCHAR(64),
    UNIQUE KEY uq_invoice_attempt (invoice_id, attempt_number),
    FOREIGN KEY (subscription_id) REFERENCES subscriptions (subscription_id)
) ENGINE=InnoDB;
