"""
Business-rule tests for the HowesTCuellarD expense splitter.
Each test tries something the rules forbid and checks that MySQL refuses it
with the expected message, or does something allowed and checks the result.
Run on a freshly seeded database; it changes data, so reload afterwards.

    python test_business_rules.py --user root --password <pw>
"""
import argparse
import json

import mysql.connector

ap = argparse.ArgumentParser()
ap.add_argument("--host", default="localhost")
ap.add_argument("--user", default="root")
ap.add_argument("--password", default="")
a = ap.parse_args()
conn = mysql.connector.connect(host=a.host, user=a.user, password=a.password,
                               database="expense_splitter", autocommit=True)
cur = conn.cursor()
passed = failed = 0


def q(sql, params=()):
    cur.execute(sql, params)
    return cur.fetchall() if cur.with_rows else None


def call(proc, args):
    return cur.callproc(proc, args)


def expect_error(label, fn, contains):
    global passed, failed
    try:
        fn()
    except mysql.connector.Error as e:
        if contains.lower() in e.msg.lower():
            passed += 1
            print(f"PASS  {label}: {e.msg}")
            return
        failed += 1
        print(f"FAIL  {label}: wrong error: {e.msg}")
        return
    failed += 1
    print(f"FAIL  {label}: no error raised")


def expect_true(label, cond, detail=""):
    global passed, failed
    if cond:
        passed += 1
        print(f"PASS  {label} {detail}")
    else:
        failed += 1
        print(f"FAIL  {label} {detail}")


P = lambda *ids: json.dumps([{"user_id": i} for i in ids])

# Fixtures from the seed data
david = q("SELECT user_id FROM app_user WHERE email = 'david.cuellar@example.com'")[0][0]
thomas = q("SELECT user_id FROM app_user WHERE email = 'thomas.howes@example.com'")[0][0]
g = q("SELECT group_id FROM expense_group WHERE group_name = 'Mission Hill Apartment'")[0][0]
members = [r[0] for r in q("SELECT user_id FROM group_member WHERE group_id = %s ORDER BY user_id", (g,))]
other = [m for m in members if m not in (david, thomas)][0]
outsider = q("SELECT MIN(user_id) FROM app_user WHERE user_id NOT IN "
             "(SELECT user_id FROM group_member WHERE group_id = %s)", (g,))[0][0]
outsider_email = q("SELECT email FROM app_user WHERE user_id = %s", (outsider,))[0][0]

print("--- users")
expect_error("duplicate email", lambda: call("sp_register_user", ("X", "Y", "DAVID.CUELLAR@example.com ", "h", 0)), "already exists")
expect_error("invalid email", lambda: call("sp_register_user", ("X", "Y", "not-an-email", "h", 0)), "valid email")
expect_error("blank name", lambda: call("sp_register_user", (" ", "Y", "new@example.com", "h", 0)), "name are required")
expect_error("CHECK on direct insert", lambda: q("INSERT INTO app_user (first_name,last_name,email,password_hash) VALUES ('A','B','bad','h')"), "ck_app_user_email")

print("--- membership")
expect_error("non-admin adds member", lambda: call("sp_add_member", (thomas, g, outsider_email, 0)), "Only the group admin")
expect_error("add existing member", lambda: call("sp_add_member", (david, g, "thomas.howes@example.com", 0)), "already a member")
expect_error("add unknown email", lambda: call("sp_add_member", (david, g, "nobody@example.com", 0)), "No account")
expect_error("remove the admin", lambda: call("sp_remove_member", (david, g, david)), "admin cannot leave")
nonzero = [m for m in members if q("SELECT fn_member_balance(%s,%s)", (g, m))[0][0] != 0 and m != david][0]
expect_error("remove member with balance", lambda: call("sp_remove_member", (david, g, nonzero)), "balance is zero")
expect_error("admin leaves", lambda: call("sp_leave_group", (david, g)), "Transfer the admin role")
expect_error("second admin (direct insert)", lambda: q("UPDATE group_member SET role='admin' WHERE group_id=%s AND user_id=%s", (g, thomas)), "already has an admin")
call("sp_transfer_admin", (david, g, thomas))
expect_true("admin transfer", q("SELECT user_id FROM group_member WHERE group_id=%s AND role='admin'", (g,)) == [(thomas,)])
call("sp_transfer_admin", (thomas, g, david))
expect_true("transfer back", q("SELECT user_id FROM group_member WHERE group_id=%s AND role='admin'", (g,)) == [(david,)])

print("--- expenses")
n_before = q("SELECT COUNT(*) FROM expense")[0][0]
expect_error("non-member records expense", lambda: call("sp_add_expense", (outsider, g, 1, outsider, "Pizza", 20, "equal", None, P(outsider), None, None, 0)), "not a member")
expect_error("payer not in group", lambda: call("sp_add_expense", (david, g, 1, outsider, "Pizza", 20, "equal", None, P(david), None, None, 0)), "payer must be a member")
expect_error("participant not in group", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 20, "equal", None, P(david, outsider), None, None, 0)), "participant must be a member")
expect_error("percentages != 100", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 20, "percentage", None,
             json.dumps([{"user_id": david, "percent": 50}, {"user_id": thomas, "percent": 40}]), None, None, 0)), "add up to 100")
expect_error("item prices != subtotal", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 20, "itemized", None, None,
             json.dumps([{"name": "Slice", "price": 15, "user_ids": [david]}]), None, 0)), "add up to the subtotal")
expect_error("unassigned item", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 20, "itemized", None, None,
             json.dumps([{"name": "Slice", "price": 20, "user_ids": []}]), None, 0)), "assigned to at least one")
expect_error("total <= 0", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 20, "equal", None, P(david, thomas), None,
             json.dumps([{"type": "discount", "amount": 25}]), 0)), "greater than zero")
expect_error("bad adjustment type", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 20, "equal", None, P(david), None,
             json.dumps([{"type": "tip", "amount": 3}]), 0)), "Each adjustment")
expect_error("future date", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 20, "equal", "2099-01-01", P(david), None, None, 0)), "future")
expect_error("duplicate participant", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 20, "equal", None, P(david, david), None, None, 0)), "more than once")
expect_error("subtotal 0", lambda: call("sp_add_expense", (david, g, 1, david, "Pizza", 0, "equal", None, P(david), None, None, 0)), "greater than zero")
expect_true("failed adds left nothing behind (rollback)", q("SELECT COUNT(*) FROM expense")[0][0] == n_before)

res = call("sp_add_expense", (other, g, 1, other, "Test dinner", 100, "equal", None, P(david, thomas, other),
            None, json.dumps([{"type": "tax", "amount": 6.25}]), 0))
eid = res[11]
shares = q("SELECT user_id, amount_owed FROM expense_share WHERE expense_id=%s ORDER BY user_id", (eid,))
expect_true("equal split with leftover cents", sum(s[1] for s in shares) == 106.25 and shares[0][1] >= shares[-1][1], str(shares))
expect_error("member edits someone else's expense", lambda: call("sp_update_expense", (thomas, eid, 1, other, "Edit", 50, "equal", None, P(thomas), None, None)), "Only the member who recorded")
call("sp_update_expense", (david, eid, 1, other, "Admin edit", 50, "equal", None, P(thomas, other), None, None))
expect_true("admin can edit any expense", q("SELECT description, subtotal_amount FROM expense WHERE expense_id=%s", (eid,))[0] == ("Admin edit", 50))
expect_error("items on equal expense (trigger)", lambda: q("INSERT INTO expense_item (expense_id,item_name,price) VALUES (%s,'x',1)", (eid,)), "Only itemized")
expect_error("move expense to another group", lambda: q("UPDATE expense SET group_id = group_id + 1 WHERE expense_id=%s", (eid,)), "cannot be moved")
call("sp_delete_expense", (other, eid))
expect_true("recorder deletes expense (cascade)", q("SELECT COUNT(*) FROM expense_share WHERE expense_id=%s", (eid,))[0][0] == 0)

print("--- itemized sync (TA comment)")
res = call("sp_add_expense", (david, g, 2, david, "Groceries test", 30, "itemized", None, None,
            json.dumps([{"name": "Milk", "price": 10, "user_ids": [david]}, {"name": "Cheese", "price": 20, "user_ids": [thomas]}]),
            json.dumps([{"type": "credit", "amount": 3, "description": "Gift card"}]), 0))
eid = res[11]
item = q("SELECT item_id FROM expense_item WHERE expense_id=%s AND item_name='Cheese'", (eid,))[0][0]
call("sp_set_item_assignment", (david, item, json.dumps([thomas, other])))
shares = dict(q("SELECT user_id, amount_owed FROM expense_share WHERE expense_id=%s", (eid,)))
expect_true("reassigning an item recalculates shares", len(shares) == 3 and sum(shares.values()) == 27, str(shares))

print("--- settlements")
sid, payer, receiver = q("SELECT settlement_id, payer_id, receiver_id FROM settlement WHERE group_id=%s AND status='pending' LIMIT 1", (g,))[0]
expect_error("payer confirms (not receiver)", lambda: call("sp_complete_settlement", (payer, sid, None)), "Only the person receiving")
expect_error("payer = receiver (trigger)", lambda: q("INSERT INTO settlement (group_id,payer_id,receiver_id,amount) VALUES (%s,%s,%s,5)", (g, david, david)), "different people")
call("sp_complete_settlement", (receiver, sid, None))
expect_true("receiver confirms", q("SELECT status FROM settlement WHERE settlement_id=%s", (sid,))[0][0] == "completed")
expect_error("confirm twice", lambda: call("sp_complete_settlement", (receiver, sid, None)), "already confirmed")
expect_error("edit completed settlement", lambda: q("UPDATE settlement SET amount = 1 WHERE settlement_id=%s", (sid,)), "cannot be changed")
expect_error("delete completed settlement", lambda: q("DELETE FROM settlement WHERE settlement_id=%s", (sid,)), "cannot be deleted")
pending = q("SELECT payer_id, receiver_id, amount FROM settlement WHERE status='pending' ORDER BY group_id, settlement_id")
call("sp_refresh_all_settlements", ())
expect_true("nightly refresh is stable", pending == q("SELECT payer_id, receiver_id, amount FROM settlement WHERE status='pending' ORDER BY group_id, settlement_id"))

print("--- foreign keys")
expect_error("delete category in use", lambda: q("DELETE FROM expense_category WHERE category_id = 1"), "foreign key constraint fails")
expect_error("delete user with history", lambda: q("DELETE FROM app_user WHERE user_id = %s", (david,)), "foreign key constraint fails")

print("--- leave and delete group")
res = call("sp_create_group", (david, "Temp group", "dinner", 0)); tg = res[3]
call("sp_add_member", (david, tg, "thomas.howes@example.com", 0))
call("sp_add_expense", (david, tg, 1, david, "Tacos", 40, "equal", None, P(david, thomas), None, None, 0))
expect_error("leave with balance", lambda: call("sp_leave_group", (thomas, tg)), "balance is zero")
s2 = q("SELECT settlement_id FROM settlement WHERE group_id=%s", (tg,))[0][0]
call("sp_complete_settlement", (david, s2, None))
expect_true("group settled", q("SELECT fn_group_is_settled(%s)", (tg,))[0][0] == 1)
call("sp_leave_group", (thomas, tg))
expect_true("member leaves at zero balance", not q("SELECT 1 FROM group_member WHERE group_id=%s AND user_id=%s", (tg, thomas)))
expect_error("non-admin deletes group", lambda: call("sp_delete_group", (thomas, g)), "Only the group admin")
call("sp_delete_group", (david, tg))
left = q("SELECT (SELECT COUNT(*) FROM settlement WHERE group_id=%s), (SELECT COUNT(*) FROM expense WHERE group_id=%s)", (tg, tg))[0]
expect_true("group delete cascades, incl. completed settlement", left == (0, 0))

print("--- reports")
for proc in ("sp_report_spending_by_category", "sp_report_member_contribution", "sp_report_monthly_spending"):
    args = (david, g, None, None) if proc.endswith("category") else (david, g)
    cur.callproc(proc, args)
    rows = [r.fetchall() for r in cur.stored_results()][0]
    expect_true(proc, len(rows) > 0, f"({len(rows)} rows)")
expect_error("report for non-member", lambda: call("sp_report_monthly_spending", (outsider, g)), "not a member")

print(f"\n{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
