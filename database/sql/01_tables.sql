-- =====================================================================
-- CS 5200 Final Project: HowesTCuellarD
-- Expense splitting app (Splitwise style)
-- Part 1: tables, constraints, indexes
-- MySQL 8.0.16+ (tested on 8.0 and written for 8.4 LTS)
-- =====================================================================

DROP DATABASE IF EXISTS expense_splitter;
CREATE DATABASE expense_splitter
  DEFAULT CHARACTER SET utf8mb4
  DEFAULT COLLATE utf8mb4_0900_ai_ci;
USE expense_splitter;

-- ---------------------------------------------------------------------
-- app_user: a person who uses the application
-- ---------------------------------------------------------------------
CREATE TABLE app_user (
  user_id        INT          NOT NULL AUTO_INCREMENT,
  first_name     VARCHAR(50)  NOT NULL,
  last_name      VARCHAR(50)  NOT NULL,
  email          VARCHAR(255) NOT NULL,
  password_hash  VARCHAR(255) NOT NULL,
  date_created   DATE         NOT NULL DEFAULT (CURRENT_DATE),
  CONSTRAINT pk_app_user PRIMARY KEY (user_id),
  CONSTRAINT ak_app_user_email UNIQUE (email),
  CONSTRAINT ck_app_user_first_name CHECK (TRIM(first_name) <> ''),
  CONSTRAINT ck_app_user_last_name  CHECK (TRIM(last_name) <> ''),
  CONSTRAINT ck_app_user_email      CHECK (email LIKE '%_@_%._%')
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- expense_group: a trip, household, dinner, or other set of people
-- ---------------------------------------------------------------------
CREATE TABLE expense_group (
  group_id      INT          NOT NULL AUTO_INCREMENT,
  group_name    VARCHAR(100) NOT NULL,
  group_type    ENUM('trip','household','dinner','other') NOT NULL DEFAULT 'other',
  date_created  DATE         NOT NULL DEFAULT (CURRENT_DATE),
  CONSTRAINT pk_expense_group PRIMARY KEY (group_id),
  CONSTRAINT ck_expense_group_name CHECK (TRIM(group_name) <> '')
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- group_member: association class of "member of" (AppUser - ExpenseGroup)
-- ---------------------------------------------------------------------
CREATE TABLE group_member (
  group_id     INT  NOT NULL,
  user_id      INT  NOT NULL,
  role         ENUM('admin','member') NOT NULL DEFAULT 'member',
  date_joined  DATE NOT NULL DEFAULT (CURRENT_DATE),
  CONSTRAINT pk_group_member PRIMARY KEY (group_id, user_id),
  CONSTRAINT fk_group_member_group FOREIGN KEY (group_id)
    REFERENCES expense_group (group_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_group_member_user FOREIGN KEY (user_id)
    REFERENCES app_user (user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  INDEX idx_group_member_user (user_id)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- expense_category: fixed lookup list shared by all groups
-- ---------------------------------------------------------------------
CREATE TABLE expense_category (
  category_id    INT         NOT NULL AUTO_INCREMENT,
  category_name  VARCHAR(50) NOT NULL,
  CONSTRAINT pk_expense_category PRIMARY KEY (category_id),
  CONSTRAINT ak_expense_category_name UNIQUE (category_name)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- expense: one purchase recorded in a group
-- /total_amount is derived (fn_expense_total, v_expense_total), not stored
-- ---------------------------------------------------------------------
CREATE TABLE expense (
  expense_id       INT           NOT NULL AUTO_INCREMENT,
  group_id         INT           NOT NULL,
  category_id      INT           NOT NULL,
  paid_by          INT           NOT NULL,
  created_by       INT           NOT NULL,
  description      VARCHAR(200)  NOT NULL,
  subtotal_amount  DECIMAL(10,2) NOT NULL,
  split_method     ENUM('equal','percentage','itemized') NOT NULL,
  expense_date     DATE          NOT NULL DEFAULT (CURRENT_DATE),
  date_created     DATE          NOT NULL DEFAULT (CURRENT_DATE),
  CONSTRAINT pk_expense PRIMARY KEY (expense_id),
  CONSTRAINT fk_expense_group FOREIGN KEY (group_id)
    REFERENCES expense_group (group_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_expense_category FOREIGN KEY (category_id)
    REFERENCES expense_category (category_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_expense_paid_by FOREIGN KEY (paid_by)
    REFERENCES app_user (user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_expense_created_by FOREIGN KEY (created_by)
    REFERENCES app_user (user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT ck_expense_subtotal CHECK (subtotal_amount > 0),
  CONSTRAINT ck_expense_description CHECK (TRIM(description) <> ''),
  INDEX idx_expense_group_date (group_id, expense_date)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- expense_item: one receipt line of an itemized expense
-- ---------------------------------------------------------------------
CREATE TABLE expense_item (
  item_id     INT           NOT NULL AUTO_INCREMENT,
  expense_id  INT           NOT NULL,
  item_name   VARCHAR(100)  NOT NULL,
  price       DECIMAL(10,2) NOT NULL,
  CONSTRAINT pk_expense_item PRIMARY KEY (item_id),
  CONSTRAINT fk_expense_item_expense FOREIGN KEY (expense_id)
    REFERENCES expense (expense_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT ck_expense_item_price CHECK (price > 0),
  CONSTRAINT ck_expense_item_name CHECK (TRIM(item_name) <> '')
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- item_assignment: plain many to many "assigned to" (ExpenseItem - AppUser)
-- ---------------------------------------------------------------------
CREATE TABLE item_assignment (
  item_id  INT NOT NULL,
  user_id  INT NOT NULL,
  CONSTRAINT pk_item_assignment PRIMARY KEY (item_id, user_id),
  CONSTRAINT fk_item_assignment_item FOREIGN KEY (item_id)
    REFERENCES expense_item (item_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_item_assignment_user FOREIGN KEY (user_id)
    REFERENCES app_user (user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  INDEX idx_item_assignment_user (user_id)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- expense_adjustment: tax, discount, or credit (store credit / gift card)
-- ---------------------------------------------------------------------
CREATE TABLE expense_adjustment (
  adjustment_id      INT           NOT NULL AUTO_INCREMENT,
  expense_id         INT           NOT NULL,
  adjustment_type    ENUM('tax','discount','credit') NOT NULL,
  amount             DECIMAL(10,2) NOT NULL,
  allocation_method  ENUM('proportional','equal') NOT NULL DEFAULT 'proportional',
  description        VARCHAR(100)  NULL,
  CONSTRAINT pk_expense_adjustment PRIMARY KEY (adjustment_id),
  CONSTRAINT fk_expense_adjustment_expense FOREIGN KEY (expense_id)
    REFERENCES expense (expense_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT ck_expense_adjustment_amount CHECK (amount > 0)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- expense_share: association class of "owes share of" (Expense - AppUser)
-- amount_owed is stored so the rounded cents are fixed; it is always
-- recalculated by sp_calculate_shares, never edited directly
-- ---------------------------------------------------------------------
CREATE TABLE expense_share (
  expense_id     INT           NOT NULL,
  user_id        INT           NOT NULL,
  amount_owed    DECIMAL(10,2) NOT NULL DEFAULT 0.00,
  share_percent  DECIMAL(5,2)  NULL,
  CONSTRAINT pk_expense_share PRIMARY KEY (expense_id, user_id),
  CONSTRAINT fk_expense_share_expense FOREIGN KEY (expense_id)
    REFERENCES expense (expense_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_expense_share_user FOREIGN KEY (user_id)
    REFERENCES app_user (user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT ck_expense_share_amount CHECK (amount_owed >= 0),
  CONSTRAINT ck_expense_share_percent CHECK (share_percent IS NULL OR share_percent BETWEEN 0.01 AND 100),
  INDEX idx_expense_share_user (user_id)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- settlement: a repayment from payer to receiver inside a group
-- payer <> receiver is enforced by trigger: MySQL does not allow CHECK
-- constraints on columns used by a foreign key with ON UPDATE CASCADE
-- ---------------------------------------------------------------------
CREATE TABLE settlement (
  settlement_id   INT           NOT NULL AUTO_INCREMENT,
  group_id        INT           NOT NULL,
  payer_id        INT           NOT NULL,
  receiver_id     INT           NOT NULL,
  amount          DECIMAL(10,2) NOT NULL,
  status          ENUM('pending','completed') NOT NULL DEFAULT 'pending',
  date_created    DATE          NOT NULL DEFAULT (CURRENT_DATE),
  date_completed  DATE          NULL,
  CONSTRAINT pk_settlement PRIMARY KEY (settlement_id),
  CONSTRAINT fk_settlement_group FOREIGN KEY (group_id)
    REFERENCES expense_group (group_id) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT fk_settlement_payer FOREIGN KEY (payer_id)
    REFERENCES app_user (user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT fk_settlement_receiver FOREIGN KEY (receiver_id)
    REFERENCES app_user (user_id) ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT ck_settlement_amount CHECK (amount > 0),
  CONSTRAINT ck_settlement_completed CHECK (
    (status = 'pending'   AND date_completed IS NULL) OR
    (status = 'completed' AND date_completed IS NOT NULL)),
  INDEX idx_settlement_group_status (group_id, status)
) ENGINE = InnoDB;

-- Fixed category list (DML that the schema needs to work)
INSERT INTO expense_category (category_name) VALUES
  ('Food'), ('Groceries'), ('Rent'), ('Utilities'), ('Travel'),
  ('Transportation'), ('Entertainment'), ('Shopping'), ('Health'), ('Other');
