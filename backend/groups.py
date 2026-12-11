from flask import Blueprint, g, jsonify

from auth import body, login_required, to_int
from db import call, call_one, query

bp = Blueprint("groups", __name__, url_prefix="/api/groups")

GROUP_TYPES = ("trip", "household", "dinner", "other")


def _group_type(data):
    group_type = data.get("group_type") or "other"
    if group_type not in GROUP_TYPES:
        raise ValueError("Group type must be trip, household, dinner or other.")
    return group_type


def _find_group(group_id):
    groups = call_one("sp_get_user_groups", (g.user_id,))
    for group in groups:
        if group["group_id"] == group_id:
            return group
    return None


@bp.get("")
@login_required
def list_groups():
    return jsonify(call_one("sp_get_user_groups", (g.user_id,)))


@bp.post("")
@login_required
def create_group():
    data = body("group_name")
    _, out = call("sp_create_group", (g.user_id, data["group_name"].strip(), _group_type(data), 0))
    return jsonify(_find_group(out[3])), 201


@bp.get("/<int:group_id>")
@login_required
def get_group(group_id):
    group = _find_group(group_id)
    if group is None:
        return jsonify(error="You are not a member of this group."), 404
    group["members"] = query(
        "SELECT user_id, member_name, role, balance FROM v_group_balances "
        "WHERE group_id = %s ORDER BY role = 'admin' DESC, member_name",
        (group_id,),
    )
    return jsonify(group)


@bp.put("/<int:group_id>")
@login_required
def update_group(group_id):
    data = body("group_name")
    call("sp_update_group", (g.user_id, group_id, data["group_name"].strip(), _group_type(data)))
    return get_group(group_id)


@bp.delete("/<int:group_id>")
@login_required
def delete_group(group_id):
    call("sp_delete_group", (g.user_id, group_id))
    return "", 204


@bp.post("/<int:group_id>/members")
@login_required
def add_member(group_id):
    data = body("email")
    call("sp_add_member", (g.user_id, group_id, data["email"].strip(), 0))
    return get_group(group_id), 201


@bp.delete("/<int:group_id>/members/<int:user_id>")
@login_required
def remove_member(group_id, user_id):
    call("sp_remove_member", (g.user_id, group_id, user_id))
    return "", 204


@bp.post("/<int:group_id>/leave")
@login_required
def leave_group(group_id):
    call("sp_leave_group", (g.user_id, group_id))
    return "", 204


@bp.post("/<int:group_id>/admin")
@login_required
def transfer_admin(group_id):
    data = body("user_id")
    call("sp_transfer_admin", (g.user_id, group_id, to_int(data["user_id"], "Member")))
    return get_group(group_id)
