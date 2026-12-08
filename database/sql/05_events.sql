-- =====================================================================
-- Part 1: events
-- Requires the event scheduler (ON by default in MySQL 8):
--   SET GLOBAL event_scheduler = ON;
-- =====================================================================
USE expense_splitter;

DROP EVENT IF EXISTS ev_nightly_refresh_settlements;
CREATE EVENT ev_nightly_refresh_settlements
  ON SCHEDULE EVERY 1 DAY
  STARTS (CURRENT_DATE + INTERVAL 1 DAY + INTERVAL 3 HOUR)
  ON COMPLETION PRESERVE
  ENABLE
  COMMENT 'Safety net: every night at 03:00 rebuild pending settlements of every group from current balances'
  DO CALL sp_refresh_all_settlements();
