-- =====================================================================
-- Part 1: triggers
-- Every business rule that must hold no matter which client writes the
-- data is enforced here with SIGNAL SQLSTATE '45000'.
-- Note: rows removed by ON DELETE CASCADE do not fire triggers in MySQL,
-- which is what lets "delete group" remove completed settlements and the
-- admin membership while direct deletes of those rows are blocked.
-- =====================================================================
USE expense_splitter;

DELIMITER $$

-- ---------- app_user ----------
DROP TRIGGER IF EXISTS trg_app_user_bi $$
CREATE TRIGGER trg_app_user_bi BEFORE INSERT ON app_user
FOR EACH ROW
BEGIN
  SET NEW.email = LOWER(TRIM(NEW.email));
  SET NEW.first_name = TRIM(NEW.first_name);
  SET NEW.last_name = TRIM(NEW.last_name);
END $$

DROP TRIGGER IF EXISTS trg_app_user_bu $$
CREATE TRIGGER trg_app_user_bu BEFORE UPDATE ON app_user
FOR EACH ROW
BEGIN
  SET NEW.email = LOWER(TRIM(NEW.email));
  SET NEW.first_name = TRIM(NEW.first_name);
  SET NEW.last_name = TRIM(NEW.last_name);
END $$

-- ---------- group_member: exactly one admin, zero balance to leave ----------
DROP TRIGGER IF EXISTS trg_group_member_bi $$
CREATE TRIGGER trg_group_member_bi BEFORE INSERT ON group_member
FOR EACH ROW
BEGIN
  IF NEW.role = 'admin' AND EXISTS (SELECT 1 FROM group_member
                                     WHERE group_id = NEW.group_id AND role = 'admin') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This group already has an admin.';
  END IF;
END $$

DROP TRIGGER IF EXISTS trg_group_member_bu $$
CREATE TRIGGER trg_group_member_bu BEFORE UPDATE ON group_member
FOR EACH ROW
BEGIN
  IF NEW.group_id <> OLD.group_id OR NEW.user_id <> OLD.user_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A membership cannot be moved to another group or user.';
  END IF;
  IF NEW.role = 'admin' AND OLD.role <> 'admin'
     AND EXISTS (SELECT 1 FROM group_member
                  WHERE group_id = NEW.group_id AND role = 'admin' AND user_id <> NEW.user_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This group already has an admin. Use the admin transfer instead.';
  END IF;
END $$

DROP TRIGGER IF EXISTS trg_group_member_bd $$
CREATE TRIGGER trg_group_member_bd BEFORE DELETE ON group_member
FOR EACH ROW
BEGIN
  IF OLD.role = 'admin' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The admin cannot leave or be removed. Transfer the admin role first.';
  END IF;
  IF fn_member_balance(OLD.group_id, OLD.user_id) <> 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A member cannot leave or be removed until their balance is zero.';
  END IF;
END $$

-- ---------- expense: payer and recorder are members, no future dates ----------
DROP TRIGGER IF EXISTS trg_expense_bi $$
CREATE TRIGGER trg_expense_bi BEFORE INSERT ON expense
FOR EACH ROW
BEGIN
  IF NOT fn_is_member(NEW.group_id, NEW.paid_by) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The payer must be a member of the group.';
  END IF;
  IF NOT fn_is_member(NEW.group_id, NEW.created_by) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only members of the group can record expenses.';
  END IF;
  IF NEW.expense_date > CURRENT_DATE THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The expense date cannot be in the future.';
  END IF;
  SET NEW.description = TRIM(NEW.description);
END $$

DROP TRIGGER IF EXISTS trg_expense_bu $$
CREATE TRIGGER trg_expense_bu BEFORE UPDATE ON expense
FOR EACH ROW
BEGIN
  IF NEW.group_id <> OLD.group_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An expense cannot be moved to another group.';
  END IF;
  IF NEW.paid_by <> OLD.paid_by AND NOT fn_is_member(NEW.group_id, NEW.paid_by) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The payer must be a member of the group.';
  END IF;
  IF NEW.expense_date <> OLD.expense_date AND NEW.expense_date > CURRENT_DATE THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The expense date cannot be in the future.';
  END IF;
  SET NEW.description = TRIM(NEW.description);
END $$

-- ---------- expense_item: only itemized expenses have items ----------
DROP TRIGGER IF EXISTS trg_expense_item_bi $$
CREATE TRIGGER trg_expense_item_bi BEFORE INSERT ON expense_item
FOR EACH ROW
BEGIN
  IF (SELECT split_method FROM expense WHERE expense_id = NEW.expense_id) <> 'itemized' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only itemized expenses can have items.';
  END IF;
END $$

-- ---------- item_assignment: assignee must be a member ----------
DROP TRIGGER IF EXISTS trg_item_assignment_bi $$
CREATE TRIGGER trg_item_assignment_bi BEFORE INSERT ON item_assignment
FOR EACH ROW
BEGIN
  IF NOT fn_is_member((SELECT e.group_id FROM expense_item i
                         JOIN expense e ON e.expense_id = i.expense_id
                        WHERE i.item_id = NEW.item_id), NEW.user_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Items can only be assigned to members of the group.';
  END IF;
END $$

-- ---------- expense_share: participant must be a member ----------
DROP TRIGGER IF EXISTS trg_expense_share_bi $$
CREATE TRIGGER trg_expense_share_bi BEFORE INSERT ON expense_share
FOR EACH ROW
BEGIN
  IF NOT fn_is_member((SELECT group_id FROM expense WHERE expense_id = NEW.expense_id), NEW.user_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Every participant must be a member of the group.';
  END IF;
END $$

-- ---------- settlement: different members, created pending, completed is final ----------
DROP TRIGGER IF EXISTS trg_settlement_bi $$
CREATE TRIGGER trg_settlement_bi BEFORE INSERT ON settlement
FOR EACH ROW
BEGIN
  IF NEW.payer_id = NEW.receiver_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The payer and the receiver of a settlement must be different people.';
  END IF;
  IF NOT fn_is_member(NEW.group_id, NEW.payer_id) OR NOT fn_is_member(NEW.group_id, NEW.receiver_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The payer and the receiver must be members of the group.';
  END IF;
  IF NEW.status <> 'pending' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Settlements are created as pending and confirmed by the receiver.';
  END IF;
END $$

DROP TRIGGER IF EXISTS trg_settlement_bu $$
CREATE TRIGGER trg_settlement_bu BEFORE UPDATE ON settlement
FOR EACH ROW
BEGIN
  IF OLD.status = 'completed' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A completed settlement cannot be changed.';
  END IF;
  IF NEW.payer_id = NEW.receiver_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The payer and the receiver of a settlement must be different people.';
  END IF;
END $$

DROP TRIGGER IF EXISTS trg_settlement_bd $$
CREATE TRIGGER trg_settlement_bd BEFORE DELETE ON settlement
FOR EACH ROW
BEGIN
  IF OLD.status = 'completed' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A completed settlement cannot be deleted.';
  END IF;
END $$

DELIMITER ;
