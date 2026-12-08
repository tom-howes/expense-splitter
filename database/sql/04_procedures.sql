-- =====================================================================
-- Part 1: stored procedures
--
-- Conventions
--   * Public procedures (called by the Flask app) take p_actor_id, the
--     logged-in user, and check permissions themselves.
--   * Public procedures that write run in one transaction. On any error
--     they ROLLBACK and RESIGNAL, so the app receives the original error.
--   * Business-rule errors use SQLSTATE '45000' with a message written
--     for the end user; the app can show MESSAGE_TEXT as is.
--   * Internal helpers (sp_calculate_shares, sp_generate_settlements,
--     sp_write_expense_details) never start or end a transaction; they
--     always run inside the caller's transaction.
--
-- JSON formats used by the expense procedures
--   participants: [{"user_id": 1}, {"user_id": 2}]                (equal)
--                 [{"user_id": 1, "percent": 60}, {"user_id": 2, "percent": 40}]
--                 ignored for itemized expenses
--   items:        [{"name": "Burger", "price": 12.50, "user_ids": [1, 2]}]
--   adjustments:  [{"type": "tax", "amount": 3.20,
--                   "allocation": "proportional", "description": "Sales tax"}]
-- =====================================================================
USE expense_splitter;

DELIMITER $$

-- =====================================================================
-- Users
-- =====================================================================

DROP PROCEDURE IF EXISTS sp_register_user $$
CREATE PROCEDURE sp_register_user(
  IN  p_first_name    VARCHAR(50),
  IN  p_last_name     VARCHAR(50),
  IN  p_email         VARCHAR(255),
  IN  p_password_hash VARCHAR(255),
  OUT p_user_id       INT)
COMMENT 'Create an account. The password must already be hashed by the app.'
BEGIN
  IF COALESCE(TRIM(p_first_name), '') = '' OR COALESCE(TRIM(p_last_name), '') = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'First and last name are required.';
  END IF;
  IF COALESCE(TRIM(p_email), '') NOT LIKE '%_@_%._%' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Enter a valid email address.';
  END IF;
  IF COALESCE(p_password_hash, '') = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A password is required.';
  END IF;
  IF EXISTS (SELECT 1 FROM app_user WHERE email = LOWER(TRIM(p_email))) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An account with this email already exists.';
  END IF;

  INSERT INTO app_user (first_name, last_name, email, password_hash)
  VALUES (p_first_name, p_last_name, p_email, p_password_hash);
  SET p_user_id = LAST_INSERT_ID();
END $$

DROP PROCEDURE IF EXISTS sp_get_login $$
CREATE PROCEDURE sp_get_login(IN p_email VARCHAR(255))
COMMENT 'Return the id and password hash for an email; the app verifies the password'
BEGIN
  SELECT user_id, first_name, last_name, email, password_hash
    FROM app_user
   WHERE email = LOWER(TRIM(p_email));
END $$

DROP PROCEDURE IF EXISTS sp_update_profile $$
CREATE PROCEDURE sp_update_profile(
  IN p_actor_id   INT,
  IN p_first_name VARCHAR(50),
  IN p_last_name  VARCHAR(50),
  IN p_email      VARCHAR(255))
COMMENT 'Update the logged-in user''s name and email'
BEGIN
  IF NOT EXISTS (SELECT 1 FROM app_user WHERE user_id = p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'User not found.';
  END IF;
  IF COALESCE(TRIM(p_first_name), '') = '' OR COALESCE(TRIM(p_last_name), '') = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'First and last name are required.';
  END IF;
  IF COALESCE(TRIM(p_email), '') NOT LIKE '%_@_%._%' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Enter a valid email address.';
  END IF;
  IF EXISTS (SELECT 1 FROM app_user
              WHERE email = LOWER(TRIM(p_email)) AND user_id <> p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Another account already uses this email.';
  END IF;

  UPDATE app_user
     SET first_name = p_first_name, last_name = p_last_name, email = p_email
   WHERE user_id = p_actor_id;
END $$

DROP PROCEDURE IF EXISTS sp_update_password $$
CREATE PROCEDURE sp_update_password(IN p_actor_id INT, IN p_password_hash VARCHAR(255))
COMMENT 'Replace the password hash of the logged-in user'
BEGIN
  IF COALESCE(p_password_hash, '') = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A password is required.';
  END IF;
  UPDATE app_user SET password_hash = p_password_hash WHERE user_id = p_actor_id;
  IF ROW_COUNT() = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'User not found.';
  END IF;
END $$

-- =====================================================================
-- Settle-up (internal helpers)
-- =====================================================================

-- Greedy settle-up: repeatedly match the member owed the most with the
-- member who owes the most. At most (members with non-zero balance - 1)
-- payments; not guaranteed to be the fewest possible.
DROP PROCEDURE IF EXISTS sp_generate_settlements $$
CREATE PROCEDURE sp_generate_settlements(IN p_group_id INT)
COMMENT 'Internal: replace the pending settlements of a group (greedy). No transaction of its own.'
BEGIN
  DECLARE v_creditor, v_debtor INT;
  DECLARE v_credit, v_debt, v_amount DECIMAL(12,2);
  DECLARE v_none BOOLEAN DEFAULT FALSE;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_none = TRUE;

  DELETE FROM settlement WHERE group_id = p_group_id AND status = 'pending';

  DROP TEMPORARY TABLE IF EXISTS tmp_balance;
  CREATE TEMPORARY TABLE tmp_balance (
    user_id INT PRIMARY KEY,
    balance DECIMAL(12,2) NOT NULL
  );
  INSERT INTO tmp_balance (user_id, balance)
  SELECT user_id, fn_member_balance(p_group_id, user_id)
    FROM group_member
   WHERE group_id = p_group_id;
  DELETE FROM tmp_balance WHERE balance = 0;

  settle_loop: LOOP
    SET v_none = FALSE;
    SELECT user_id, balance INTO v_creditor, v_credit
      FROM tmp_balance WHERE balance > 0
     ORDER BY balance DESC, user_id LIMIT 1;
    IF v_none THEN LEAVE settle_loop; END IF;

    SELECT user_id, balance INTO v_debtor, v_debt
      FROM tmp_balance WHERE balance < 0
     ORDER BY balance ASC, user_id LIMIT 1;
    IF v_none THEN LEAVE settle_loop; END IF;

    SET v_amount = LEAST(v_credit, -v_debt);
    INSERT INTO settlement (group_id, payer_id, receiver_id, amount)
    VALUES (p_group_id, v_debtor, v_creditor, v_amount);

    UPDATE tmp_balance SET balance = balance - v_amount WHERE user_id = v_creditor;
    UPDATE tmp_balance SET balance = balance + v_amount WHERE user_id = v_debtor;
    DELETE FROM tmp_balance WHERE balance = 0;
  END LOOP;

  DROP TEMPORARY TABLE IF EXISTS tmp_balance;
END $$

-- Recalculate every share of one expense from its split method, items,
-- assignments and adjustments. This is the only code that writes
-- expense_share.amount_owed, which keeps shares in sync (BR14).
DROP PROCEDURE IF EXISTS sp_calculate_shares $$
CREATE PROCEDURE sp_calculate_shares(IN p_expense_id INT)
COMMENT 'Internal: recalculate amount_owed for every participant of an expense. No transaction of its own.'
BEGIN
  DECLARE v_method VARCHAR(20);
  DECLARE v_subtotal, v_total DECIMAL(10,2);
  DECLARE v_count, v_left_cents, v_step INT;

  SELECT split_method, subtotal_amount INTO v_method, v_subtotal
    FROM expense WHERE expense_id = p_expense_id;
  IF v_method IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expense not found.';
  END IF;

  SET v_total = fn_expense_total(p_expense_id);
  IF v_total <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The total after taxes, discounts and credits must be greater than zero.';
  END IF;

  DROP TEMPORARY TABLE IF EXISTS tmp_share;
  CREATE TEMPORARY TABLE tmp_share (
    user_id    INT PRIMARY KEY,
    base       DECIMAL(20,6) NOT NULL DEFAULT 0,
    raw_amount DECIMAL(20,6) NOT NULL DEFAULT 0,
    cents      BIGINT        NOT NULL DEFAULT 0
  );

  -- 1. Base amount of each participant, before adjustments
  IF v_method = 'itemized' THEN
    IF NOT EXISTS (SELECT 1 FROM expense_item WHERE expense_id = p_expense_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An itemized expense needs at least one item.';
    END IF;
    IF EXISTS (SELECT 1 FROM expense_item i
                WHERE i.expense_id = p_expense_id
                  AND NOT EXISTS (SELECT 1 FROM item_assignment a WHERE a.item_id = i.item_id)) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Every item must be assigned to at least one member.';
    END IF;
    IF (SELECT SUM(price) FROM expense_item WHERE expense_id = p_expense_id) <> v_subtotal THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The item prices must add up to the subtotal.';
    END IF;

    INSERT INTO tmp_share (user_id, base)
    SELECT a.user_id, SUM(i.price / k.assignees)
      FROM expense_item i
      JOIN item_assignment a ON a.item_id = i.item_id
      JOIN (SELECT item_id, COUNT(*) AS assignees
              FROM item_assignment GROUP BY item_id) k ON k.item_id = i.item_id
     WHERE i.expense_id = p_expense_id
     GROUP BY a.user_id;

    -- participants of an itemized expense are derived from the items
    DELETE FROM expense_share WHERE expense_id = p_expense_id;
    INSERT INTO expense_share (expense_id, user_id, amount_owed, share_percent)
    SELECT p_expense_id, user_id, 0, NULL FROM tmp_share;
  ELSE
    IF EXISTS (SELECT 1 FROM expense_item WHERE expense_id = p_expense_id) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only itemized expenses can have items.';
    END IF;
    SELECT COUNT(*) INTO v_count FROM expense_share WHERE expense_id = p_expense_id;
    IF v_count = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Pick at least one participant.';
    END IF;

    IF v_method = 'equal' THEN
      UPDATE expense_share SET share_percent = NULL WHERE expense_id = p_expense_id;
      INSERT INTO tmp_share (user_id, base)
      SELECT user_id, v_subtotal / v_count FROM expense_share WHERE expense_id = p_expense_id;
    ELSE
      IF EXISTS (SELECT 1 FROM expense_share
                  WHERE expense_id = p_expense_id AND share_percent IS NULL) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Enter a percentage for every participant.';
      END IF;
      IF (SELECT SUM(share_percent) FROM expense_share WHERE expense_id = p_expense_id) <> 100 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The percentages must add up to 100.';
      END IF;
      INSERT INTO tmp_share (user_id, base)
      SELECT user_id, v_subtotal * share_percent / 100
        FROM expense_share WHERE expense_id = p_expense_id;
    END IF;
  END IF;

  SELECT COUNT(*) INTO v_count FROM tmp_share;

  -- 2. Add each participant's part of every adjustment
  --    tax adds, discount and credit subtract;
  --    proportional: by base / subtotal, equal: evenly
  UPDATE tmp_share t
     SET t.raw_amount = t.base + COALESCE((
           SELECT SUM(CASE WHEN a.adjustment_type = 'tax' THEN 1 ELSE -1 END
                      * CASE WHEN a.allocation_method = 'proportional'
                             THEN a.amount * t.base / v_subtotal
                             ELSE a.amount / v_count END)
             FROM expense_adjustment a
            WHERE a.expense_id = p_expense_id), 0);

  IF EXISTS (SELECT 1 FROM tmp_share WHERE raw_amount < 0) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A discount or credit split equally is larger than one participant''s share.';
  END IF;

  -- 3. Round down to cents, then hand out the leftover cents one at a
  --    time starting with the lowest user_id (BR7)
  UPDATE tmp_share SET cents = FLOOR(raw_amount * 100);
  SET v_left_cents = ROUND(v_total * 100) - (SELECT SUM(cents) FROM tmp_share);

  DROP TEMPORARY TABLE IF EXISTS tmp_rank;
  CREATE TEMPORARY TABLE tmp_rank (user_id INT PRIMARY KEY, rn INT NOT NULL);
  INSERT INTO tmp_rank (user_id, rn)
  SELECT user_id, ROW_NUMBER() OVER (ORDER BY user_id) FROM tmp_share;

  WHILE v_left_cents <> 0 DO
    SET v_step = LEAST(ABS(v_left_cents), v_count);
    UPDATE tmp_share t JOIN tmp_rank r ON r.user_id = t.user_id
       SET t.cents = t.cents + SIGN(v_left_cents)
     WHERE r.rn <= v_step;
    SET v_left_cents = v_left_cents - SIGN(v_left_cents) * v_step;
  END WHILE;

  -- 4. Write the shares
  UPDATE expense_share s
    JOIN tmp_share t ON t.user_id = s.user_id
     SET s.amount_owed = t.cents / 100
   WHERE s.expense_id = p_expense_id;

  IF (SELECT SUM(amount_owed) FROM expense_share WHERE expense_id = p_expense_id) <> v_total THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Internal error: the shares do not add up to the total.';
  END IF;

  DROP TEMPORARY TABLE IF EXISTS tmp_share;
  DROP TEMPORARY TABLE IF EXISTS tmp_rank;
END $$

-- Insert participants, items, assignments and adjustments from JSON,
-- then calculate the shares. Used by sp_add_expense and sp_update_expense.
DROP PROCEDURE IF EXISTS sp_write_expense_details $$
CREATE PROCEDURE sp_write_expense_details(
  IN p_expense_id   INT,
  IN p_participants JSON,
  IN p_items        JSON,
  IN p_adjustments  JSON)
COMMENT 'Internal: write the children of an expense from JSON and calculate shares. No transaction of its own.'
BEGIN
  DECLARE v_method VARCHAR(20);
  DECLARE v_i, v_n INT DEFAULT 0;
  DECLARE v_item_id INT;
  DECLARE v_name VARCHAR(100);
  DECLARE v_price DECIMAL(10,2);
  DECLARE v_user_ids JSON;

  SELECT split_method INTO v_method FROM expense WHERE expense_id = p_expense_id;

  SET p_participants = COALESCE(p_participants, JSON_ARRAY());
  SET p_items        = COALESCE(p_items, JSON_ARRAY());
  SET p_adjustments  = COALESCE(p_adjustments, JSON_ARRAY());
  IF JSON_TYPE(p_participants) <> 'ARRAY' OR JSON_TYPE(p_items) <> 'ARRAY'
     OR JSON_TYPE(p_adjustments) <> 'ARRAY' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Participants, items and adjustments must be JSON arrays.';
  END IF;

  -- Adjustments
  IF EXISTS (SELECT 1 FROM JSON_TABLE(p_adjustments, '$[*]' COLUMNS (
               adj_type VARCHAR(20)   PATH '$.type',
               amount   DECIMAL(10,2) PATH '$.amount',
               alloc    VARCHAR(20)   PATH '$.allocation')) j
              WHERE j.adj_type IS NULL OR j.adj_type NOT IN ('tax','discount','credit')
                 OR j.amount IS NULL OR j.amount <= 0
                 OR COALESCE(j.alloc, 'proportional') NOT IN ('proportional','equal')) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Each adjustment needs a type (tax, discount, credit), an amount above zero, and a valid allocation.';
  END IF;

  INSERT INTO expense_adjustment (expense_id, adjustment_type, amount, allocation_method, description)
  SELECT p_expense_id, j.adj_type, j.amount, COALESCE(j.alloc, 'proportional'), NULLIF(TRIM(j.descr), '')
    FROM JSON_TABLE(p_adjustments, '$[*]' COLUMNS (
           adj_type VARCHAR(20)   PATH '$.type',
           amount   DECIMAL(10,2) PATH '$.amount',
           alloc    VARCHAR(20)   PATH '$.allocation',
           descr    VARCHAR(100)  PATH '$.description')) j;

  IF v_method = 'itemized' THEN
    -- Items and their assignments
    SET v_n = JSON_LENGTH(p_items);
    IF v_n = 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An itemized expense needs at least one item.';
    END IF;
    WHILE v_i < v_n DO
      SET v_name     = JSON_UNQUOTE(JSON_EXTRACT(p_items, CONCAT('$[', v_i, '].name')));
      SET v_price    = JSON_EXTRACT(p_items, CONCAT('$[', v_i, '].price'));
      SET v_user_ids = JSON_EXTRACT(p_items, CONCAT('$[', v_i, '].user_ids'));
      IF COALESCE(TRIM(v_name), '') = '' OR v_price IS NULL OR v_price <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Each item needs a name and a price above zero.';
      END IF;
      IF v_user_ids IS NULL OR JSON_TYPE(v_user_ids) <> 'ARRAY' OR JSON_LENGTH(v_user_ids) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Every item must be assigned to at least one member.';
      END IF;

      INSERT INTO expense_item (expense_id, item_name, price)
      VALUES (p_expense_id, TRIM(v_name), v_price);
      SET v_item_id = LAST_INSERT_ID();

      INSERT INTO item_assignment (item_id, user_id)
      SELECT DISTINCT v_item_id, j.uid
        FROM JSON_TABLE(v_user_ids, '$[*]' COLUMNS (uid INT PATH '$')) j;
      SET v_i = v_i + 1;
    END WHILE;
  ELSE
    -- Participants (and percentages for percentage splits)
    IF JSON_LENGTH(p_items) > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only itemized expenses can have items.';
    END IF;
    IF (SELECT COUNT(*) FROM JSON_TABLE(p_participants, '$[*]' COLUMNS (uid INT PATH '$.user_id')) j
         WHERE j.uid IS NULL) > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Each participant needs a user_id.';
    END IF;
    IF (SELECT COUNT(*) - COUNT(DISTINCT j.uid)
          FROM JSON_TABLE(p_participants, '$[*]' COLUMNS (uid INT PATH '$.user_id')) j) > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A participant is listed more than once.';
    END IF;

    INSERT INTO expense_share (expense_id, user_id, amount_owed, share_percent)
    SELECT p_expense_id, j.uid, 0,
           CASE WHEN v_method = 'percentage' THEN j.pct ELSE NULL END
      FROM JSON_TABLE(p_participants, '$[*]' COLUMNS (
             uid INT          PATH '$.user_id',
             pct DECIMAL(5,2) PATH '$.percent')) j;
  END IF;

  CALL sp_calculate_shares(p_expense_id);
END $$

-- =====================================================================
-- Groups and membership
-- =====================================================================

DROP PROCEDURE IF EXISTS sp_create_group $$
CREATE PROCEDURE sp_create_group(
  IN  p_actor_id   INT,
  IN  p_group_name VARCHAR(100),
  IN  p_group_type VARCHAR(20),
  OUT p_group_id   INT)
COMMENT 'Create a group; the creator becomes its admin (BR2)'
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  IF NOT EXISTS (SELECT 1 FROM app_user WHERE user_id = p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'User not found.';
  END IF;
  IF COALESCE(TRIM(p_group_name), '') = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The group needs a name.';
  END IF;
  IF COALESCE(p_group_type, 'other') NOT IN ('trip','household','dinner','other') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Group type must be trip, household, dinner, or other.';
  END IF;

  START TRANSACTION;
    INSERT INTO expense_group (group_name, group_type)
    VALUES (TRIM(p_group_name), COALESCE(p_group_type, 'other'));
    SET p_group_id = LAST_INSERT_ID();
    INSERT INTO group_member (group_id, user_id, role)
    VALUES (p_group_id, p_actor_id, 'admin');
  COMMIT;
END $$

DROP PROCEDURE IF EXISTS sp_update_group $$
CREATE PROCEDURE sp_update_group(
  IN p_actor_id   INT,
  IN p_group_id   INT,
  IN p_group_name VARCHAR(100),
  IN p_group_type VARCHAR(20))
COMMENT 'Rename a group or change its type (admin only)'
BEGIN
  IF NOT fn_is_admin(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the group admin can change the group.';
  END IF;
  IF COALESCE(TRIM(p_group_name), '') = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The group needs a name.';
  END IF;
  IF COALESCE(p_group_type, '') NOT IN ('trip','household','dinner','other') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Group type must be trip, household, dinner, or other.';
  END IF;
  UPDATE expense_group
     SET group_name = TRIM(p_group_name), group_type = p_group_type
   WHERE group_id = p_group_id;
END $$

DROP PROCEDURE IF EXISTS sp_delete_group $$
CREATE PROCEDURE sp_delete_group(IN p_actor_id INT, IN p_group_id INT)
COMMENT 'Delete a group and everything in it (admin only). The only way completed settlements are removed (BR22).'
BEGIN
  IF NOT fn_is_admin(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the group admin can delete the group.';
  END IF;
  -- ON DELETE CASCADE removes members, expenses (and their items,
  -- assignments, adjustments, shares) and settlements
  DELETE FROM expense_group WHERE group_id = p_group_id;
END $$

DROP PROCEDURE IF EXISTS sp_add_member $$
CREATE PROCEDURE sp_add_member(
  IN  p_actor_id INT,
  IN  p_group_id INT,
  IN  p_email    VARCHAR(255),
  OUT p_user_id  INT)
COMMENT 'Add an existing user to a group by email (admin only)'
BEGIN
  DECLARE v_user_id INT DEFAULT NULL;

  IF NOT fn_is_admin(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the group admin can add members.';
  END IF;
  SELECT MAX(user_id) INTO v_user_id FROM app_user WHERE email = LOWER(TRIM(p_email));
  IF v_user_id IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No account uses that email.';
  END IF;
  IF fn_is_member(p_group_id, v_user_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'That user is already a member of this group.';
  END IF;

  INSERT INTO group_member (group_id, user_id, role) VALUES (p_group_id, v_user_id, 'member');
  SET p_user_id = v_user_id;
END $$

DROP PROCEDURE IF EXISTS sp_remove_member $$
CREATE PROCEDURE sp_remove_member(IN p_actor_id INT, IN p_group_id INT, IN p_user_id INT)
COMMENT 'Remove a member whose balance is zero (admin only)'
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  IF NOT fn_is_admin(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the group admin can remove members.';
  END IF;
  IF NOT fn_is_member(p_group_id, p_user_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'That user is not a member of this group.';
  END IF;

  START TRANSACTION;
    -- the trigger blocks removing the admin or a member with a balance
    DELETE FROM group_member WHERE group_id = p_group_id AND user_id = p_user_id;
    CALL sp_generate_settlements(p_group_id);
  COMMIT;
END $$

DROP PROCEDURE IF EXISTS sp_leave_group $$
CREATE PROCEDURE sp_leave_group(IN p_actor_id INT, IN p_group_id INT)
COMMENT 'Leave a group; the balance must be zero and the admin must transfer the role first'
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  IF NOT fn_is_member(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;

  START TRANSACTION;
    DELETE FROM group_member WHERE group_id = p_group_id AND user_id = p_actor_id;
    CALL sp_generate_settlements(p_group_id);
  COMMIT;
END $$

DROP PROCEDURE IF EXISTS sp_transfer_admin $$
CREATE PROCEDURE sp_transfer_admin(IN p_actor_id INT, IN p_group_id INT, IN p_new_admin_id INT)
COMMENT 'Hand the admin role to another member (admin only)'
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  IF NOT fn_is_admin(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the group admin can transfer the admin role.';
  END IF;
  IF p_new_admin_id = p_actor_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are already the admin of this group.';
  END IF;
  IF NOT fn_is_member(p_group_id, p_new_admin_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The new admin must be a member of this group.';
  END IF;

  START TRANSACTION;
    -- demote first so the group never has two admins
    UPDATE group_member SET role = 'member' WHERE group_id = p_group_id AND user_id = p_actor_id;
    UPDATE group_member SET role = 'admin'  WHERE group_id = p_group_id AND user_id = p_new_admin_id;
  COMMIT;
END $$

-- =====================================================================
-- Expenses
-- =====================================================================

-- An expense that involves someone who has left the group cannot be
-- changed, because that would give a non-member a balance again.
DROP PROCEDURE IF EXISTS sp_check_expense_editable $$
CREATE PROCEDURE sp_check_expense_editable(IN p_actor_id INT, IN p_expense_id INT, OUT p_group_id INT)
COMMENT 'Internal: permission and former-member checks before changing an expense'
BEGIN
  DECLARE v_created_by INT;

  SELECT MAX(group_id), MAX(created_by) INTO p_group_id, v_created_by
    FROM expense WHERE expense_id = p_expense_id;
  IF p_group_id IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expense not found.';
  END IF;
  IF p_actor_id <> v_created_by AND NOT fn_is_admin(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the member who recorded this expense or the group admin can change it.';
  END IF;
  IF EXISTS (SELECT 1 FROM expense e
              WHERE e.expense_id = p_expense_id AND NOT fn_is_member(e.group_id, e.paid_by))
     OR EXISTS (SELECT 1 FROM expense_share s
                 WHERE s.expense_id = p_expense_id AND NOT fn_is_member(p_group_id, s.user_id)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This expense involves a former member of the group and can no longer be changed.';
  END IF;
END $$

DROP PROCEDURE IF EXISTS sp_add_expense $$
CREATE PROCEDURE sp_add_expense(
  IN  p_actor_id     INT,
  IN  p_group_id     INT,
  IN  p_category_id  INT,
  IN  p_paid_by      INT,
  IN  p_description  VARCHAR(200),
  IN  p_subtotal     DECIMAL(10,2),
  IN  p_split_method VARCHAR(20),
  IN  p_expense_date DATE,
  IN  p_participants JSON,
  IN  p_items        JSON,
  IN  p_adjustments  JSON,
  OUT p_expense_id   INT)
COMMENT 'Record an expense with its split, items and adjustments; recalculates pending settlements'
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  IF NOT fn_is_member(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM expense_category WHERE category_id = p_category_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Pick a valid category.';
  END IF;
  IF COALESCE(TRIM(p_description), '') = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The expense needs a description.';
  END IF;
  IF p_subtotal IS NULL OR p_subtotal <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The subtotal must be greater than zero.';
  END IF;
  IF COALESCE(p_split_method, '') NOT IN ('equal','percentage','itemized') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Split method must be equal, percentage, or itemized.';
  END IF;

  START TRANSACTION;
    INSERT INTO expense (group_id, category_id, paid_by, created_by, description,
                         subtotal_amount, split_method, expense_date)
    VALUES (p_group_id, p_category_id, p_paid_by, p_actor_id, p_description,
            p_subtotal, p_split_method, COALESCE(p_expense_date, CURRENT_DATE));
    SET p_expense_id = LAST_INSERT_ID();
    CALL sp_write_expense_details(p_expense_id, p_participants, p_items, p_adjustments);
    CALL sp_generate_settlements(p_group_id);
  COMMIT;
END $$

DROP PROCEDURE IF EXISTS sp_update_expense $$
CREATE PROCEDURE sp_update_expense(
  IN p_actor_id     INT,
  IN p_expense_id   INT,
  IN p_category_id  INT,
  IN p_paid_by      INT,
  IN p_description  VARCHAR(200),
  IN p_subtotal     DECIMAL(10,2),
  IN p_split_method VARCHAR(20),
  IN p_expense_date DATE,
  IN p_participants JSON,
  IN p_items        JSON,
  IN p_adjustments  JSON)
COMMENT 'Edit an expense (recorder or admin). Replaces its split, items and adjustments.'
BEGIN
  DECLARE v_group_id INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  CALL sp_check_expense_editable(p_actor_id, p_expense_id, v_group_id);
  IF NOT EXISTS (SELECT 1 FROM expense_category WHERE category_id = p_category_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Pick a valid category.';
  END IF;
  IF COALESCE(TRIM(p_description), '') = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The expense needs a description.';
  END IF;
  IF p_subtotal IS NULL OR p_subtotal <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The subtotal must be greater than zero.';
  END IF;
  IF COALESCE(p_split_method, '') NOT IN ('equal','percentage','itemized') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Split method must be equal, percentage, or itemized.';
  END IF;

  START TRANSACTION;
    DELETE FROM expense_item       WHERE expense_id = p_expense_id;  -- cascades to item_assignment
    DELETE FROM expense_adjustment WHERE expense_id = p_expense_id;
    DELETE FROM expense_share      WHERE expense_id = p_expense_id;
    UPDATE expense
       SET category_id = p_category_id, paid_by = p_paid_by, description = p_description,
           subtotal_amount = p_subtotal, split_method = p_split_method,
           expense_date = COALESCE(p_expense_date, expense_date)
     WHERE expense_id = p_expense_id;
    CALL sp_write_expense_details(p_expense_id, p_participants, p_items, p_adjustments);
    CALL sp_generate_settlements(v_group_id);
  COMMIT;
END $$

DROP PROCEDURE IF EXISTS sp_delete_expense $$
CREATE PROCEDURE sp_delete_expense(IN p_actor_id INT, IN p_expense_id INT)
COMMENT 'Delete an expense and its items, adjustments and shares (recorder or admin)'
BEGIN
  DECLARE v_group_id INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  CALL sp_check_expense_editable(p_actor_id, p_expense_id, v_group_id);
  START TRANSACTION;
    DELETE FROM expense WHERE expense_id = p_expense_id;  -- cascades to children
    CALL sp_generate_settlements(v_group_id);
  COMMIT;
END $$

DROP PROCEDURE IF EXISTS sp_set_item_assignment $$
CREATE PROCEDURE sp_set_item_assignment(IN p_actor_id INT, IN p_item_id INT, IN p_user_ids JSON)
COMMENT 'Change who an item is assigned to (recorder or admin); shares are recalculated in the same transaction'
BEGIN
  DECLARE v_expense_id, v_group_id INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  SELECT MAX(expense_id) INTO v_expense_id FROM expense_item WHERE item_id = p_item_id;
  IF v_expense_id IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Item not found.';
  END IF;
  CALL sp_check_expense_editable(p_actor_id, v_expense_id, v_group_id);
  IF p_user_ids IS NULL OR JSON_TYPE(p_user_ids) <> 'ARRAY' OR JSON_LENGTH(p_user_ids) = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Every item must be assigned to at least one member.';
  END IF;

  START TRANSACTION;
    DELETE FROM item_assignment WHERE item_id = p_item_id;
    INSERT INTO item_assignment (item_id, user_id)
    SELECT DISTINCT p_item_id, j.uid FROM JSON_TABLE(p_user_ids, '$[*]' COLUMNS (uid INT PATH '$')) j;
    CALL sp_calculate_shares(v_expense_id);
    CALL sp_generate_settlements(v_group_id);
  COMMIT;
END $$

-- =====================================================================
-- Settlements
-- =====================================================================

DROP PROCEDURE IF EXISTS sp_complete_settlement $$
CREATE PROCEDURE sp_complete_settlement(IN p_actor_id INT, IN p_settlement_id INT, IN p_date_paid DATE)
COMMENT 'The receiver confirms a pending payment (BR19). p_date_paid NULL means today.'
BEGIN
  DECLARE v_receiver INT;
  DECLARE v_status VARCHAR(20);

  SELECT MAX(receiver_id), MAX(status) INTO v_receiver, v_status
    FROM settlement WHERE settlement_id = p_settlement_id;
  IF v_receiver IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Settlement not found.';
  END IF;
  IF v_status = 'completed' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This payment was already confirmed.';
  END IF;
  IF p_actor_id <> v_receiver THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only the person receiving this payment can confirm it.';
  END IF;
  IF p_date_paid > CURRENT_DATE THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The payment date cannot be in the future.';
  END IF;

  UPDATE settlement
     SET status = 'completed', date_completed = COALESCE(p_date_paid, CURRENT_DATE)
   WHERE settlement_id = p_settlement_id;
END $$

DROP PROCEDURE IF EXISTS sp_regenerate_settlements $$
CREATE PROCEDURE sp_regenerate_settlements(IN p_actor_id INT, IN p_group_id INT)
COMMENT 'Recalculate the suggested payments of a group on demand (any member)'
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  IF NOT fn_is_member(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;
  START TRANSACTION;
    CALL sp_generate_settlements(p_group_id);
  COMMIT;
END $$

-- Called by the nightly event: a safety net that rebuilds the pending
-- settlements of every group from the current balances.
DROP PROCEDURE IF EXISTS sp_refresh_all_settlements $$
CREATE PROCEDURE sp_refresh_all_settlements()
COMMENT 'Rebuild pending settlements for every group (used by ev_nightly_refresh_settlements)'
BEGIN
  DECLARE v_group_id INT DEFAULT 0;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

  group_loop: LOOP
    SELECT MIN(group_id) INTO v_group_id FROM expense_group WHERE group_id > v_group_id;
    IF v_group_id IS NULL THEN LEAVE group_loop; END IF;
    START TRANSACTION;
      CALL sp_generate_settlements(v_group_id);
    COMMIT;
  END LOOP;
END $$

-- =====================================================================
-- Read and report procedures
-- =====================================================================

DROP PROCEDURE IF EXISTS sp_get_user_groups $$
CREATE PROCEDURE sp_get_user_groups(IN p_actor_id INT)
COMMENT 'Groups of the logged-in user with their role and balance'
BEGIN
  SELECT g.group_id, g.group_name, g.group_type, g.date_created, gm.role, gm.date_joined,
         (SELECT COUNT(*) FROM group_member x WHERE x.group_id = g.group_id) AS member_count,
         fn_member_balance(g.group_id, p_actor_id) AS my_balance
    FROM group_member gm
    JOIN expense_group g ON g.group_id = gm.group_id
   WHERE gm.user_id = p_actor_id
   ORDER BY g.group_name;
END $$

DROP PROCEDURE IF EXISTS sp_get_group_expenses $$
CREATE PROCEDURE sp_get_group_expenses(IN p_actor_id INT, IN p_group_id INT)
COMMENT 'Expenses of a group, newest first (members only)'
BEGIN
  IF NOT fn_is_member(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;
  SELECT d.*,
         (d.created_by = p_actor_id OR fn_is_admin(p_group_id, p_actor_id)) AS can_edit
    FROM v_expense_detail d
   WHERE d.group_id = p_group_id
   ORDER BY d.expense_date DESC, d.expense_id DESC;
END $$

DROP PROCEDURE IF EXISTS sp_get_expense $$
CREATE PROCEDURE sp_get_expense(IN p_actor_id INT, IN p_expense_id INT)
COMMENT 'One expense with its shares, items (with assignees) and adjustments: four result sets'
BEGIN
  DECLARE v_group_id INT;
  SELECT MAX(group_id) INTO v_group_id FROM expense WHERE expense_id = p_expense_id;
  IF v_group_id IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expense not found.';
  END IF;
  IF NOT fn_is_member(v_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;

  SELECT * FROM v_expense_detail WHERE expense_id = p_expense_id;

  SELECT s.user_id, CONCAT(u.first_name, ' ', u.last_name) AS member_name,
         s.share_percent, s.amount_owed
    FROM expense_share s JOIN app_user u ON u.user_id = s.user_id
   WHERE s.expense_id = p_expense_id ORDER BY s.user_id;

  SELECT i.item_id, i.item_name, i.price,
         GROUP_CONCAT(a.user_id ORDER BY a.user_id) AS user_ids,
         GROUP_CONCAT(CONCAT(u.first_name, ' ', u.last_name) ORDER BY a.user_id SEPARATOR ', ') AS assigned_to
    FROM expense_item i
    JOIN item_assignment a ON a.item_id = i.item_id
    JOIN app_user u ON u.user_id = a.user_id
   WHERE i.expense_id = p_expense_id
   GROUP BY i.item_id, i.item_name, i.price ORDER BY i.item_id;

  SELECT adjustment_id, adjustment_type, amount, allocation_method, description
    FROM expense_adjustment WHERE expense_id = p_expense_id ORDER BY adjustment_id;
END $$

DROP PROCEDURE IF EXISTS sp_get_group_balances $$
CREATE PROCEDURE sp_get_group_balances(IN p_actor_id INT, IN p_group_id INT)
COMMENT 'Balances and pending suggested payments of a group: two result sets'
BEGIN
  IF NOT fn_is_member(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;
  SELECT user_id, member_name, role, balance
    FROM v_group_balances WHERE group_id = p_group_id ORDER BY balance DESC, user_id;
  SELECT * FROM v_settlement_detail
   WHERE group_id = p_group_id AND status = 'pending' ORDER BY amount DESC;
END $$

DROP PROCEDURE IF EXISTS sp_report_spending_by_category $$
CREATE PROCEDURE sp_report_spending_by_category(
  IN p_actor_id INT, IN p_group_id INT, IN p_from DATE, IN p_to DATE)
COMMENT 'Report: spending per category and its share of the group total (dates optional)'
BEGIN
  IF NOT fn_is_member(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;
  SELECT c.category_name,
         COUNT(*) AS expense_count,
         SUM(t.total_amount) AS total_spent,
         ROUND(100 * SUM(t.total_amount) / SUM(SUM(t.total_amount)) OVER (), 1) AS percent_of_total
    FROM expense e
    JOIN v_expense_total t  ON t.expense_id = e.expense_id
    JOIN expense_category c ON c.category_id = e.category_id
   WHERE e.group_id = p_group_id
     AND (p_from IS NULL OR e.expense_date >= p_from)
     AND (p_to   IS NULL OR e.expense_date <= p_to)
   GROUP BY c.category_name
   ORDER BY total_spent DESC;
END $$

DROP PROCEDURE IF EXISTS sp_report_member_contribution $$
CREATE PROCEDURE sp_report_member_contribution(IN p_actor_id INT, IN p_group_id INT)
COMMENT 'Report: what each member paid vs. consumed, and the portion of the group total they covered'
BEGIN
  IF NOT fn_is_member(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;
  SELECT u.user_id,
         CONCAT(u.first_name, ' ', u.last_name) AS member_name,
         COALESCE(p.paid, 0) AS total_paid,
         COALESCE(o.owed, 0) AS total_consumed,
         ROUND(100 * COALESCE(p.paid, 0) / NULLIF(g.group_total, 0), 1) AS percent_of_total_paid,
         ROUND(100 * COALESCE(o.owed, 0) / NULLIF(g.group_total, 0), 1) AS percent_of_total_consumed
    FROM group_member gm
    JOIN app_user u ON u.user_id = gm.user_id
    CROSS JOIN (SELECT COALESCE(SUM(total_amount), 0) AS group_total
                  FROM v_expense_total WHERE group_id = p_group_id) g
    LEFT JOIN (SELECT paid_by, SUM(total_amount) AS paid
                 FROM v_expense_total WHERE group_id = p_group_id
                GROUP BY paid_by) p ON p.paid_by = gm.user_id
    LEFT JOIN (SELECT s.user_id, SUM(s.amount_owed) AS owed
                 FROM expense_share s JOIN expense e ON e.expense_id = s.expense_id
                WHERE e.group_id = p_group_id
                GROUP BY s.user_id) o ON o.user_id = gm.user_id
   WHERE gm.group_id = p_group_id
   ORDER BY total_paid DESC;
END $$

DROP PROCEDURE IF EXISTS sp_report_monthly_spending $$
CREATE PROCEDURE sp_report_monthly_spending(IN p_actor_id INT, IN p_group_id INT)
COMMENT 'Report: total spending per month with a running total'
BEGIN
  IF NOT fn_is_member(p_group_id, p_actor_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not a member of this group.';
  END IF;
  SELECT DATE_FORMAT(e.expense_date, '%Y-%m') AS month,
         COUNT(*) AS expense_count,
         SUM(t.total_amount) AS total_spent,
         SUM(SUM(t.total_amount)) OVER (ORDER BY DATE_FORMAT(e.expense_date, '%Y-%m')) AS running_total
    FROM expense e
    JOIN v_expense_total t ON t.expense_id = e.expense_id
   WHERE e.group_id = p_group_id
   GROUP BY DATE_FORMAT(e.expense_date, '%Y-%m')
   ORDER BY month;
END $$

DELIMITER ;
