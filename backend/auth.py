from datetime import date
from functools import wraps

from flask import Blueprint, g, jsonify, request, session
from werkzeug.security import check_password_hash, generate_password_hash

from db import call, call_one, query

bp = Blueprint("auth", __name__, url_prefix="/api/auth")


def login_required(view):
    @wraps(view)
    def wrapper(*args, **kwargs):
        user_id = session.get("user_id")
        if user_id is None:
            return jsonify(error="Please log in."), 401
        g.user_id = user_id
        return view(*args, **kwargs)

    return wrapper


def body(*required):
    """Return the JSON body, checking that the required fields are present."""
    data = request.get_json(silent=True) or {}
    missing = [f for f in required if data.get(f) in (None, "")]
    if missing:
        raise ValueError(f"Missing field: {', '.join(missing)}")
    return data


def to_int(value, field):
    try:
        return int(value)
    except (TypeError, ValueError):
        raise ValueError(f"{field} must be a whole number.") from None


def to_amount(value, field):
    try:
        amount = round(float(value), 2)
    except (TypeError, ValueError):
        raise ValueError(f"{field} must be a number.") from None
    return amount


def to_date(value, field):
    """Accept an empty value or a YYYY-MM-DD date string."""
    if value in (None, ""):
        return None
    try:
        return date.fromisoformat(str(value)).isoformat()
    except ValueError:
        raise ValueError(f"{field} must be a date (YYYY-MM-DD).") from None


def _public_user(row):
    return {
        "user_id": row["user_id"],
        "first_name": row["first_name"],
        "last_name": row["last_name"],
        "email": row["email"],
    }


@bp.post("/register")
def register():
    data = body("first_name", "last_name", "email", "password")
    if len(data["password"]) < 8:
        return jsonify(error="Password must be at least 8 characters."), 400
    _, out = call(
        "sp_register_user",
        (
            data["first_name"].strip(),
            data["last_name"].strip(),
            data["email"].strip(),
            generate_password_hash(data["password"]),
            0,
        ),
    )
    session.clear()
    session["user_id"] = out[4]
    row = call_one("sp_get_login", (data["email"],))[0]
    return jsonify(_public_user(row)), 201


@bp.post("/login")
def login():
    data = body("email", "password")
    rows = call_one("sp_get_login", (data["email"],))
    if not rows or not check_password_hash(rows[0]["password_hash"], data["password"]):
        return jsonify(error="Email or password is incorrect."), 401
    session.clear()
    session["user_id"] = rows[0]["user_id"]
    return jsonify(_public_user(rows[0]))


@bp.post("/logout")
def logout():
    session.clear()
    return "", 204


@bp.get("/me")
@login_required
def me():
    rows = query(
        "SELECT user_id, first_name, last_name, email FROM app_user WHERE user_id = %s",
        (g.user_id,),
    )
    if not rows:
        session.clear()
        return jsonify(error="Please log in."), 401
    return jsonify(rows[0])


@bp.put("/me")
@login_required
def update_profile():
    data = body("first_name", "last_name", "email")
    call(
        "sp_update_profile",
        (g.user_id, data["first_name"].strip(), data["last_name"].strip(), data["email"].strip()),
    )
    return me()


@bp.put("/me/password")
@login_required
def update_password():
    data = body("current_password", "new_password")
    if len(data["new_password"]) < 8:
        return jsonify(error="New password must be at least 8 characters."), 400
    row = query("SELECT email FROM app_user WHERE user_id = %s", (g.user_id,))[0]
    login_row = call_one("sp_get_login", (row["email"],))[0]
    if not check_password_hash(login_row["password_hash"], data["current_password"]):
        return jsonify(error="Current password is incorrect."), 400
    call("sp_update_password", (g.user_id, generate_password_hash(data["new_password"])))
    return "", 204
