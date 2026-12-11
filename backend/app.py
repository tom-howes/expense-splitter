import os
from datetime import date, datetime
from decimal import Decimal

import mysql.connector
from flask import Flask, jsonify
from flask.json.provider import DefaultJSONProvider

from auth import bp as auth_bp
from db import DatabaseError
from expenses import bp as expenses_bp
from groups import bp as groups_bp
from settlements import bp as settlements_bp



class JSONProvider(DefaultJSONProvider):
    """Send DECIMAL columns as numbers and dates as YYYY-MM-DD."""

    @staticmethod
    def default(o):
        if isinstance(o, Decimal):
            return float(o)
        if isinstance(o, (date, datetime)):
            return o.isoformat()
        return DefaultJSONProvider.default(o)


def create_app():
    app = Flask(__name__)
    app.json = JSONProvider(app)
    app.config["SECRET_KEY"] = os.getenv("SECRET_KEY", "dev-secret-change-me")
    app.config["SESSION_COOKIE_SAMESITE"] = "Lax"

    @app.errorhandler(DatabaseError)
    def handle_db_error(e):
        return jsonify(error=e.message), e.status

    @app.errorhandler(ValueError)
    def handle_bad_request(e):
        return jsonify(error=str(e)), 400

    @app.errorhandler(mysql.connector.Error)
    def handle_mysql_error(e):
        app.logger.exception(e)
        return jsonify(error="Database error. Please try again."), 500

    @app.errorhandler(RuntimeError)
    def handle_setup_error(e):
        app.logger.error(e)
        return jsonify(error=str(e)), 500

    @app.errorhandler(404)
    def not_found(e):
        return jsonify(error="Not found."), 404

    @app.route("/api/health")
    def health():
        return {"status": "ok"}

    app.register_blueprint(auth_bp)
    app.register_blueprint(groups_bp)
    app.register_blueprint(expenses_bp)
    app.register_blueprint(settlements_bp)

    return app


app = create_app()

if __name__ == "__main__":
    app.run(debug=os.getenv("FLASK_DEBUG") == "1", port=int(os.getenv("PORT", 5000)))
