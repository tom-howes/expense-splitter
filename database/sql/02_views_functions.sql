-- =====================================================================
-- Part 1: views and user-defined functions
-- =====================================================================
USE expense_splitter;

DELIMITER $$

-- /total_amount of one expense: subtotal + taxes - discounts - credits
DROP FUNCTION IF EXISTS fn_expense_total $$
CREATE FUNCTION fn_expense_total(p_expense_id INT)
RETURNS DECIMAL(10,2)
READS SQL DATA
COMMENT 'Derived /total_amount of an expense (subtotal plus taxes, minus discounts and credits)'
BEGIN
  DECLARE v_total DECIMAL(10,2);
  SELECT e.subtotal_amount
         + COALESCE(SUM(CASE WHEN a.adjustment_type = 'tax' THEN a.amount ELSE 0 END), 0)
         - COALESCE(SUM(CASE WHEN a.adjustment_type IN ('discount','credit') THEN a.amount ELSE 0 END), 0)
    INTO v_total
    FROM expense e
    LEFT JOIN expense_adjustment a ON a.expense_id = e.expense_id
   WHERE e.expense_id = p_expense_id
   GROUP BY e.expense_id, e.subtotal_amount;
  RETURN v_total;
END $$

DROP FUNCTION IF EXISTS fn_is_member $$
CREATE FUNCTION fn_is_member(p_group_id INT, p_user_id INT)
RETURNS BOOLEAN
READS SQL DATA
COMMENT 'TRUE if the user is a current member of the group'
BEGIN
  RETURN EXISTS (SELECT 1 FROM group_member
                  WHERE group_id = p_group_id AND user_id = p_user_id);
END $$

DROP FUNCTION IF EXISTS fn_is_admin $$
CREATE FUNCTION fn_is_admin(p_group_id INT, p_user_id INT)
RETURNS BOOLEAN
READS SQL DATA
COMMENT 'TRUE if the user is the admin of the group'
BEGIN
  RETURN EXISTS (SELECT 1 FROM group_member
                  WHERE group_id = p_group_id AND user_id = p_user_id AND role = 'admin');
END $$

-- Balance = paid - owed + completed settlements paid - completed settlements received
-- Positive: the member is owed money. Negative: the member owes money.
DROP FUNCTION IF EXISTS fn_member_balance $$
CREATE FUNCTION fn_member_balance(p_group_id INT, p_user_id INT)
RETURNS DECIMAL(12,2)
READS SQL DATA
COMMENT 'Balance of a member in a group; never stored'
BEGIN
  DECLARE v_paid, v_owed, v_sent, v_received DECIMAL(12,2);

  -- total of the expenses the member paid = subtotals + taxes - discounts/credits
  SELECT COALESCE(SUM(e.subtotal_amount), 0) INTO v_paid
    FROM expense e
   WHERE e.group_id = p_group_id AND e.paid_by = p_user_id;

  SELECT v_paid + COALESCE(SUM(CASE WHEN a.adjustment_type = 'tax' THEN a.amount ELSE -a.amount END), 0)
    INTO v_paid
    FROM expense_adjustment a
    JOIN expense e ON e.expense_id = a.expense_id
   WHERE e.group_id = p_group_id AND e.paid_by = p_user_id;

  SELECT COALESCE(SUM(s.amount_owed), 0) INTO v_owed
    FROM expense_share s
    JOIN expense e ON e.expense_id = s.expense_id
   WHERE e.group_id = p_group_id AND s.user_id = p_user_id;

  SELECT COALESCE(SUM(amount), 0) INTO v_sent
    FROM settlement
   WHERE group_id = p_group_id AND payer_id = p_user_id AND status = 'completed';

  SELECT COALESCE(SUM(amount), 0) INTO v_received
    FROM settlement
   WHERE group_id = p_group_id AND receiver_id = p_user_id AND status = 'completed';

  RETURN v_paid - v_owed + v_sent - v_received;
END $$

DROP FUNCTION IF EXISTS fn_group_is_settled $$
CREATE FUNCTION fn_group_is_settled(p_group_id INT)
RETURNS BOOLEAN
READS SQL DATA
COMMENT 'TRUE when every member of the group has a zero balance'
BEGIN
  RETURN NOT EXISTS (SELECT 1 FROM group_member
                      WHERE group_id = p_group_id
                        AND fn_member_balance(group_id, user_id) <> 0);
END $$

DELIMITER ;

-- ---------------------------------------------------------------------
-- Views (read side for the application)
-- ---------------------------------------------------------------------

-- Derived /total_amount for every expense
CREATE OR REPLACE VIEW v_expense_total AS
SELECT e.expense_id,
       e.group_id,
       e.paid_by,
       e.subtotal_amount,
       COALESCE(SUM(CASE WHEN a.adjustment_type = 'tax' THEN a.amount ELSE 0 END), 0) AS tax_amount,
       COALESCE(SUM(CASE WHEN a.adjustment_type IN ('discount','credit') THEN a.amount ELSE 0 END), 0) AS reduction_amount,
       e.subtotal_amount
         + COALESCE(SUM(CASE WHEN a.adjustment_type = 'tax' THEN a.amount ELSE 0 END), 0)
         - COALESCE(SUM(CASE WHEN a.adjustment_type IN ('discount','credit') THEN a.amount ELSE 0 END), 0) AS total_amount
  FROM expense e
  LEFT JOIN expense_adjustment a ON a.expense_id = e.expense_id
 GROUP BY e.expense_id;

-- Expense list with names, for screens
CREATE OR REPLACE VIEW v_expense_detail AS
SELECT e.expense_id,
       e.group_id,
       g.group_name,
       e.description,
       c.category_name,
       e.split_method,
       e.expense_date,
       e.subtotal_amount,
       t.total_amount,
       e.paid_by,
       CONCAT(p.first_name, ' ', p.last_name) AS paid_by_name,
       e.created_by,
       CONCAT(r.first_name, ' ', r.last_name) AS recorded_by_name,
       e.date_created
  FROM expense e
  JOIN expense_group g    ON g.group_id = e.group_id
  JOIN expense_category c ON c.category_id = e.category_id
  JOIN app_user p         ON p.user_id = e.paid_by
  JOIN app_user r         ON r.user_id = e.created_by
  JOIN v_expense_total t  ON t.expense_id = e.expense_id;

-- Current balance of every member in every group
CREATE OR REPLACE VIEW v_group_balances AS
SELECT gm.group_id,
       gm.user_id,
       CONCAT(u.first_name, ' ', u.last_name) AS member_name,
       gm.role,
       fn_member_balance(gm.group_id, gm.user_id) AS balance
  FROM group_member gm
  JOIN app_user u ON u.user_id = gm.user_id;

-- Settlements with names, for the settle up screen
CREATE OR REPLACE VIEW v_settlement_detail AS
SELECT s.settlement_id,
       s.group_id,
       s.payer_id,
       CONCAT(p.first_name, ' ', p.last_name) AS payer_name,
       s.receiver_id,
       CONCAT(r.first_name, ' ', r.last_name) AS receiver_name,
       s.amount,
       s.status,
       s.date_created,
       s.date_completed
  FROM settlement s
  JOIN app_user p ON p.user_id = s.payer_id
  JOIN app_user r ON r.user_id = s.receiver_id;
