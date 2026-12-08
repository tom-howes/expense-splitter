# expense_splitter: database API for the Flask app (Part 2)

Everything the app needs is a stored procedure or a view, so Flask needs no
hand-written INSERT/UPDATE/DELETE. Every public procedure takes `p_actor_id`
(the logged-in user) first and checks permissions itself.

## Calling from Python (mysql-connector-python)

```python
import json, mysql.connector
conn = mysql.connector.connect(host="localhost", user="root", password="...",
                               database="expense_splitter", autocommit=True)
cur = conn.cursor(dictionary=True)

# OUT parameters: pass a placeholder (0); callproc returns the args with OUT filled in
args = cur.callproc("sp_create_group", (user_id, "Lisbon Trip", "trip", 0))
new_group_id = args[3]

# result sets
cur.callproc("sp_get_user_groups", (user_id,))
groups = [r.fetchall() for r in cur.stored_results()][0]
```

## Error handling

Every business-rule error is `SQLSTATE 45000` with a message written for the end user.
Write procedures roll back completely on any error, so nothing is half saved.

```python
try:
    cur.callproc("sp_add_expense", (...))
except mysql.connector.Error as e:
    if e.sqlstate == "45000":
        return {"error": e.msg}, 400      # show e.msg in React as is
    return {"error": "Database error"}, 500
```

## Passwords

Hash in Flask, never in SQL: `werkzeug.security.generate_password_hash(pw)` before
`sp_register_user`; at login call `sp_get_login(email)` and check with
`check_password_hash(row["password_hash"], pw)`.
Seed accounts all use the password `Demo1234!`
(`david.cuellar@example.com`, `thomas.howes@example.com`).

## Procedures

| Procedure | Who | Notes |
|---|---|---|
| `sp_register_user(first, last, email, password_hash, OUT user_id)` | anyone | email is lower-cased; duplicate email rejected |
| `sp_get_login(email)` | anyone | 1 row: user_id, names, email, password_hash (0 rows = unknown email) |
| `sp_update_profile(actor, first, last, email)` | self | |
| `sp_update_password(actor, password_hash)` | self | |
| `sp_create_group(actor, name, type, OUT group_id)` | any user | type: trip, household, dinner, other; creator becomes admin |
| `sp_update_group(actor, group, name, type)` | admin | rename or change type |
| `sp_delete_group(actor, group)` | admin | deletes everything in the group |
| `sp_add_member(actor, group, email, OUT user_id)` | admin | user must already have an account |
| `sp_remove_member(actor, group, user)` | admin | balance must be zero; admin can't be removed |
| `sp_leave_group(actor, group)` | member | balance must be zero; admin must transfer first |
| `sp_transfer_admin(actor, group, new_admin)` | admin | new admin must be a member |
| `sp_add_expense(actor, group, category, paid_by, description, subtotal, split_method, expense_date, participants_json, items_json, adjustments_json, OUT expense_id)` | member | date NULL = today; see JSON below |
| `sp_update_expense(actor, expense, category, paid_by, description, subtotal, split_method, expense_date, participants_json, items_json, adjustments_json)` | recorder or admin | replaces split, items, adjustments |
| `sp_delete_expense(actor, expense)` | recorder or admin | |
| `sp_set_item_assignment(actor, item, user_ids_json)` | recorder or admin | e.g. `[3, 7]`; shares recalculated |
| `sp_complete_settlement(actor, settlement, date_paid)` | receiver | date NULL = today |
| `sp_regenerate_settlements(actor, group)` | member | optional "recalculate" button |
| `sp_get_user_groups(actor)` | self | groups with role, member_count, my_balance |
| `sp_get_group_expenses(actor, group)` | member | rows of v_expense_detail + can_edit |
| `sp_get_expense(actor, expense)` | member | 4 result sets: expense, shares, items, adjustments |
| `sp_get_group_balances(actor, group)` | member | 2 result sets: balances, pending settlements |
| `sp_report_spending_by_category(actor, group, from, to)` | member | dates may be NULL |
| `sp_report_member_contribution(actor, group)` | member | paid vs consumed, % of group total |
| `sp_report_monthly_spending(actor, group)` | member | per month with running total |

Categories (fixed list): `SELECT category_id, category_name FROM expense_category ORDER BY category_name`.
Members of a group for pickers: `SELECT user_id, member_name, role FROM v_group_balances WHERE group_id = %s`.

## JSON parameters of the expense procedures

```jsonc
// participants (equal): who shares the cost
[{"user_id": 1}, {"user_id": 2}, {"user_id": 3}]
// participants (percentage): must add up to 100
[{"user_id": 1, "percent": 60}, {"user_id": 2, "percent": 40}]
// participants: ignored for itemized (derived from items) -> pass "[]" or None

// items (itemized only): prices must add up to the subtotal
[{"name": "Burger", "price": 12.50, "user_ids": [1]},
 {"name": "Nachos", "price": 9.00,  "user_ids": [1, 2, 3]}]

// adjustments (optional, any method)
[{"type": "tax", "amount": 3.20, "allocation": "proportional", "description": "Sales tax"},
 {"type": "credit", "amount": 5.00, "allocation": "equal", "description": "Gift card"}]
// type: tax | discount | credit; allocation: proportional (default) | equal
```

Pass them with `json.dumps(...)`.

## Views

`v_expense_total` (derived /total_amount), `v_expense_detail`, `v_group_balances`, `v_settlement_detail`.

## Not for the app

`sp_calculate_shares`, `sp_generate_settlements`, `sp_write_expense_details`,
`sp_check_expense_editable` and `sp_refresh_all_settlements` are internal helpers
called by the procedures above and by the nightly event `ev_nightly_refresh_settlements`.
