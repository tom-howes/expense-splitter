from flask import Blueprint, g, jsonify, request

from auth import login_required, to_date
from db import call, call_one

bp = Blueprint("settlements", __name__, url_prefix="/api")


@bp.get("/groups/<int:group_id>/balances")
@login_required
def balances(group_id):
    balance_rows, pending = call("sp_get_group_balances", (g.user_id, group_id))[0]
    return jsonify(balances=balance_rows, settlements=pending)


@bp.post("/groups/<int:group_id>/settlements/regenerate")
@login_required
def regenerate(group_id):
    call("sp_regenerate_settlements", (g.user_id, group_id))
    return balances(group_id)


@bp.post("/settlements/<int:settlement_id>/complete")
@login_required
def complete(settlement_id):
    data = request.get_json(silent=True) or {}
    call("sp_complete_settlement", (g.user_id, settlement_id, to_date(data.get("date_paid"), "Date paid")))
    return "", 204


@bp.get("/groups/<int:group_id>/reports/categories")
@login_required
def spending_by_category(group_id):
    date_from = to_date(request.args.get("from"), "From date")
    date_to = to_date(request.args.get("to"), "To date")
    return jsonify(call_one("sp_report_spending_by_category", (g.user_id, group_id, date_from, date_to)))


@bp.get("/groups/<int:group_id>/reports/members")
@login_required
def member_contribution(group_id):
    return jsonify(call_one("sp_report_member_contribution", (g.user_id, group_id)))


@bp.get("/groups/<int:group_id>/reports/monthly")
@login_required
def monthly_spending(group_id):
    return jsonify(call_one("sp_report_monthly_spending", (g.user_id, group_id)))
