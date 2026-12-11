import json

from flask import Blueprint, g, jsonify

from auth import body, login_required, to_amount, to_date, to_int
from db import call, call_one, query

bp = Blueprint("expenses", __name__, url_prefix="/api")

SPLIT_METHODS = ("equal", "percentage", "itemized")


def _expense_args(data):
    """Turn the request body into the shared arguments of add/update expense."""
    split_method = data["split_method"]
    if split_method not in SPLIT_METHODS:
        raise ValueError("Split method must be equal, percentage or itemized.")
    participants = data.get("participants") or []
    if split_method == "itemized":
        participants = []
    items = data.get("items") or []
    adjustments = data.get("adjustments") or []
    for item in items:
        item["price"] = to_amount(item.get("price"), "Item price")
    for adjustment in adjustments:
        adjustment["amount"] = to_amount(adjustment.get("amount"), "Tax, discount or credit amount")
    return (
        to_int(data["category_id"], "Category"),
        to_int(data["paid_by"], "Paid by"),
        str(data["description"]).strip(),
        to_amount(data["subtotal"], "Amount"),
        split_method,
        to_date(data.get("expense_date"), "Date"),
        json.dumps(participants),
        json.dumps(items),
        json.dumps(adjustments),
    )


REQUIRED = ("category_id", "paid_by", "description", "subtotal", "split_method")


@bp.get("/categories")
@login_required
def categories():
    return jsonify(query("SELECT category_id, category_name FROM expense_category ORDER BY category_name"))


@bp.get("/groups/<int:group_id>/expenses")
@login_required
def list_expenses(group_id):
    rows = call_one("sp_get_group_expenses", (g.user_id, group_id))
    for row in rows:
        row["can_edit"] = bool(row["can_edit"])
    return jsonify(rows)


@bp.post("/groups/<int:group_id>/expenses")
@login_required
def add_expense(group_id):
    data = body(*REQUIRED)
    args = (g.user_id, group_id) + _expense_args(data) + (0,)
    _, out = call("sp_add_expense", args)
    return get_expense(out[-1]), 201


@bp.get("/expenses/<int:expense_id>")
@login_required
def get_expense(expense_id):
    expense, shares, items, adjustments = call("sp_get_expense", (g.user_id, expense_id))[0]
    expense = expense[0]
    extra = query(
        "SELECT category_id, (created_by = %s OR fn_is_admin(group_id, %s)) AS can_edit "
        "FROM expense WHERE expense_id = %s",
        (g.user_id, g.user_id, expense_id),
    )[0]
    expense["category_id"] = extra["category_id"]
    expense["can_edit"] = bool(extra["can_edit"])
    for item in items:
        item["user_ids"] = [int(u) for u in str(item["user_ids"]).split(",") if u]
    return jsonify(expense=expense, shares=shares, items=items, adjustments=adjustments)


@bp.put("/expenses/<int:expense_id>")
@login_required
def update_expense(expense_id):
    data = body(*REQUIRED)
    call("sp_update_expense", (g.user_id, expense_id) + _expense_args(data))
    return get_expense(expense_id)


@bp.delete("/expenses/<int:expense_id>")
@login_required
def delete_expense(expense_id):
    call("sp_delete_expense", (g.user_id, expense_id))
    return "", 204
