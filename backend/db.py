import os

import mysql.connector
from mysql.connector import pooling
from dotenv import load_dotenv

ENV_FILE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".env")
load_dotenv(ENV_FILE)

_pool = None


class DatabaseError(Exception):
    """A business rule error raised by a procedure (SQLSTATE 45000)."""

    def __init__(self, message, status=400):
        super().__init__(message)
        self.message = message
        self.status = status


def _get_pool():
    global _pool
    if _pool is None:
        if not os.getenv("DB_USER"):
            raise RuntimeError(
                f"No database login found. Copy .env.example to {ENV_FILE} "
                "and fill in DB_USER and DB_PASSWORD."
            )
        _pool = pooling.MySQLConnectionPool(
            pool_name="expense_splitter",
            pool_size=int(os.getenv("DB_POOL_SIZE", 5)),
            host=os.getenv("DB_HOST", "localhost"),
            port=int(os.getenv("DB_PORT", 3306)),
            user=os.getenv("DB_USER"),
            password=os.getenv("DB_PASSWORD"),
            database=os.getenv("DB_NAME", "expense_splitter"),
            autocommit=True,
        )
    return _pool


def get_connection():
    return _get_pool().get_connection()


def _rows(cursor):
    columns = [c[0] for c in cursor.description]
    return [dict(zip(columns, row)) for row in cursor.fetchall()]


def call(proc, args=()):
    """Call a stored procedure.

    Returns (result_sets, out_args): a list of result sets (each a list of
    dicts) and the argument tuple with any OUT parameters filled in.
    """
    conn = get_connection()
    cursor = conn.cursor()
    try:
        out_args = cursor.callproc(proc, args)
        result_sets = [_rows(r) for r in cursor.stored_results()]
        return result_sets, out_args
    except mysql.connector.Error as e:
        if e.sqlstate == "45000":
            raise DatabaseError(e.msg) from e
        raise
    finally:
        cursor.close()
        conn.close()


def call_one(proc, args=()):
    """Call a procedure and return its first result set."""
    result_sets, _ = call(proc, args)
    return result_sets[0] if result_sets else []


def query(sql, params=()):
    conn = get_connection()
    cursor = conn.cursor()
    try:
        cursor.execute(sql, params)
        return _rows(cursor)
    finally:
        cursor.close()
        conn.close()
