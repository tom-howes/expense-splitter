"""
Synthetic seed data for the HowesTCuellarD expense splitter (CS 5200).

Every row is created through the database's own stored procedures
(sp_register_user, sp_create_group, sp_add_member, sp_add_expense,
sp_complete_settlement, sp_transfer_admin, sp_leave_group), so all shares,
totals, balances and settlements obey the business rules by construction.

Usage:
    pip install mysql-connector-python werkzeug
    python generate_seed_data.py --user root --password <pw> [--host localhost]

Run it on an empty schema (after loading the schema scripts). It is
deterministic: the same seed gives the same data.
"""
import argparse
import json
import random
from datetime import date, timedelta
from decimal import Decimal, ROUND_HALF_UP

import mysql.connector
from werkzeug.security import generate_password_hash

DEMO_PASSWORD = "Demo1234!"          # every seeded account uses this password
TODAY = date(2026, 12, 7)            # last simulated day (data stays in the past)
rng = random.Random(5200)

FIRST = ["Ava", "Liam", "Sofia", "Noah", "Mia", "Lucas", "Emma", "Mateo", "Olivia", "Ethan",
         "Isabella", "Diego", "Amara", "Kenji", "Priya", "Omar", "Chloe", "Daniel", "Nora", "Samuel",
         "Valentina", "Jonah", "Leila", "Marcus", "Hana", "Gabriel", "Zoe", "Arjun", "Elena", "Theo",
         "Camila", "Ryan", "Aisha", "Felix", "Grace", "Tomas", "Maya", "Isaac", "Lucia", "Owen"]
LAST = ["Garcia", "Nguyen", "Patel", "Smith", "Kim", "Martinez", "Johnson", "Chen", "Rossi", "Okafor",
        "Silva", "Brown", "Tanaka", "Lopez", "Muller", "Haddad", "Novak", "Reyes", "Walsh", "Singh",
        "Cohen", "Moreno", "Park", "Dubois", "Adeyemi", "Kowalski", "Rivera", "Ahmed", "Fischer", "Costa"]

CATEGORY = {"Food": 1, "Groceries": 2, "Rent": 3, "Utilities": 4, "Travel": 5,
            "Transportation": 6, "Entertainment": 7, "Shopping": 8, "Health": 9, "Other": 10}

# (category, description choices, min, max, taxed?)
HOUSEHOLD_SPEND = [
    ("Groceries", ["Trader Joe's run", "Whole Foods", "Costco haul", "Star Market", "H Mart groceries"], 25, 220, False),
    ("Utilities", ["Electric bill", "Gas bill", "Internet", "Water bill"], 40, 180, False),
    ("Food", ["Pizza night", "Thai takeout", "Brunch", "Sushi delivery", "Tacos"], 20, 140, True),
    ("Shopping", ["Cleaning supplies", "Paper towels and soap", "Kitchen stuff", "IKEA trip"], 15, 160, True),
    ("Entertainment", ["Streaming subscription", "Movie night", "Board game", "Concert tickets"], 12, 180, True),
    ("Other", ["Plumber", "Furniture fix", "Laundry card"], 30, 200, False),
]
TRIP_SPEND = [
    ("Travel", ["Airbnb", "Hotel night", "Hostel", "Car rental"], 120, 900, False),
    ("Transportation", ["Uber", "Train tickets", "Gas", "Ferry", "Parking"], 10, 160, False),
    ("Food", ["Dinner", "Lunch", "Breakfast", "Street food", "Seafood dinner"], 18, 260, True),
    ("Entertainment", ["Museum tickets", "Boat tour", "Bar tab", "Show tickets", "Surf lesson"], 20, 240, True),
    ("Groceries", ["Supermarket snacks", "Groceries for the house"], 15, 120, False),
    ("Shopping", ["Souvenirs", "Sunscreen and supplies"], 10, 90, True),
]
DINNER_SPEND = [
    ("Food", ["Dinner bill", "Drinks round", "Dessert", "Appetizers"], 30, 400, True),
    ("Transportation", ["Uber home"], 12, 45, False),
]
OTHER_SPEND = [
    ("Food", ["Team lunch", "Coffee run", "Post-game pizza", "Bagels"], 15, 160, True),
    ("Entertainment", ["League fees", "Field rental", "Tickets", "Bowling"], 40, 300, False),
    ("Shopping", ["Equipment", "Jerseys", "Supplies"], 20, 250, True),
    ("Health", ["First aid kit", "Sports drinks"], 10, 60, True),
]
ITEM_NAMES = {
    "Food": ["Burger", "Pasta", "Salad", "Steak", "Ramen", "Pad thai", "Fries", "Wings", "Cocktail",
             "Beer", "Wine glass", "Dessert", "Shared appetizer", "Soda", "Coffee"],
    "Groceries": ["Eggs", "Milk", "Chicken", "Rice", "Fruit", "Snacks", "Coffee beans", "Cheese",
                  "Vegetables", "Bread", "Cereal", "Juice", "Frozen pizza"],
    "Shopping": ["Shampoo", "Socks", "Charger", "Notebook", "Phone case", "Towels", "Sunglasses"],
    "Entertainment": ["Ticket", "Popcorn", "Drinks", "Merch"],
    "Health": ["Bandages", "Vitamins", "Ibuprofen", "Gatorade"],
}

GROUPS = [
    # name, type, size, start, end, expenses, spend profile
    ("Mission Hill Apartment", "household", 4, date(2025, 1, 5), TODAY, 520, HOUSEHOLD_SPEND),
    ("Fenway Roommates", "household", 5, date(2025, 3, 1), TODAY, 480, HOUSEHOLD_SPEND),
    ("Allston House", "household", 6, date(2025, 6, 1), TODAY, 430, HOUSEHOLD_SPEND),
    ("Back Bay Studio Share", "household", 3, date(2025, 9, 1), TODAY, 300, HOUSEHOLD_SPEND),
    ("Lisbon Spring Break", "trip", 6, date(2026, 3, 7), date(2026, 3, 15), 70, TRIP_SPEND),
    ("Medellin Trip", "trip", 5, date(2025, 12, 18), date(2026, 1, 2), 95, TRIP_SPEND),
    ("Montreal Weekend", "trip", 4, date(2026, 2, 13), date(2026, 2, 16), 35, TRIP_SPEND),
    ("Tokyo 2025", "trip", 7, date(2025, 10, 4), date(2025, 10, 18), 120, TRIP_SPEND),
    ("Cape Cod Summer House", "trip", 8, date(2026, 7, 10), date(2026, 7, 20), 90, TRIP_SPEND),
    ("NYC Thanksgiving", "trip", 4, date(2026, 11, 25), date(2026, 11, 30), 40, TRIP_SPEND),
    ("Friendsgiving Dinner", "dinner", 6, date(2026, 11, 21), date(2026, 11, 22), 6, DINNER_SPEND),
    ("Birthday Dinner for Mia", "dinner", 8, date(2026, 5, 9), date(2026, 5, 9), 4, DINNER_SPEND),
    ("Team Dinner Downtown", "dinner", 5, date(2026, 10, 2), date(2026, 10, 2), 3, DINNER_SPEND),
    ("Pickup Basketball League", "other", 8, date(2025, 4, 1), TODAY, 260, OTHER_SPEND),
    ("Office Lunch Club", "other", 6, date(2025, 8, 4), TODAY, 300, OTHER_SPEND),
    ("Book Club", "other", 5, date(2025, 2, 10), TODAY, 140, OTHER_SPEND),
]


def money(x) -> Decimal:
    return Decimal(str(x)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


class Seeder:
    def __init__(self, conn):
        self.conn = conn
        self.cur = conn.cursor()
        self.stats = {"expenses": 0, "rejected": 0, "settlements_completed": 0}

    def call(self, proc, args):
        return self.cur.callproc(proc, args)

    def sql(self, statement, params=()):
        self.cur.execute(statement, params)
        return self.cur.fetchall() if self.cur.with_rows else None

    # ---------------------------------------------------------------- users
    def create_users(self, n=90):
        pw_hash = generate_password_hash(DEMO_PASSWORD)  # hashed once, shared by every demo account
        users, seen = [], set()
        while len(users) < n:
            f, l = rng.choice(FIRST), rng.choice(LAST)
            email = f"{f}.{l}@example.com".lower()
            if email in seen:
                continue
            seen.add(email)
            res = self.call("sp_register_user", (f, l, email, pw_hash, 0))
            users.append({"id": res[4], "first": f, "email": email})
        # the two group members as demo logins
        for f, l in (("Thomas", "Howes"), ("David", "Cuellar")):
            email = f"{f}.{l}@example.com".lower()
            res = self.call("sp_register_user", (f, l, email, pw_hash, 0))
            users.append({"id": res[4], "first": f, "email": email})
        return users

    # ---------------------------------------------------------- one expense
    def build_split(self, members, category, subtotal):
        """Choose a split method and build the JSON payloads."""
        roll = rng.random()
        if category == "Rent":
            method = "percentage"
        elif category in ITEM_NAMES and roll < 0.25 and len(members) >= 2:
            method = "itemized"
        elif roll < 0.40:
            method = "percentage"
        else:
            method = "equal"

        participants, items = [], []
        if method == "equal":
            k = len(members) if rng.random() < 0.65 else rng.randint(2, max(2, len(members)))
            chosen = rng.sample(members, min(k, len(members)))
            participants = [{"user_id": u} for u in chosen]
        elif method == "percentage":
            k = len(members) if category == "Rent" else rng.randint(2, len(members))
            chosen = rng.sample(members, k)
            weights = [rng.randint(1, 5) for _ in chosen]
            pcts = [int(100 * w / sum(weights)) for w in weights]
            pcts[0] += 100 - sum(pcts)
            participants = [{"user_id": u, "percent": p} for u, p in zip(chosen, pcts)]
        else:
            n_items = rng.randint(2, 7)
            cents = int(subtotal * 100)
            cuts = sorted(rng.sample(range(1, cents), n_items - 1)) if cents > n_items else []
            prices = [b - a for a, b in zip([0] + cuts, cuts + [cents])]
            prices = [p for p in prices if p > 0]
            for p in prices:
                k = 1 if rng.random() < 0.6 else rng.randint(2, len(members))
                items.append({"name": rng.choice(ITEM_NAMES[category]),
                              "price": float(money(p / 100)),
                              "user_ids": rng.sample(members, k)})
            subtotal = money(sum(prices) / 100)
        return method, subtotal, participants, items

    def build_adjustments(self, category, subtotal, taxed, method):
        adj = []
        if taxed and rng.random() < 0.85:
            adj.append({"type": "tax", "amount": float(money(subtotal * Decimal("0.0625"))),
                        "allocation": "proportional", "description": "MA sales tax 6.25%"})
        r = rng.random()
        if r < 0.08:
            adj.append({"type": "discount", "amount": float(money(subtotal * Decimal(rng.choice(["0.10", "0.15", "0.20"])))),
                        "allocation": "proportional", "description": rng.choice(["Coupon", "Student discount", "Happy hour"])})
        elif r < 0.13:
            amount = min(Decimal(rng.choice([5, 10, 15, 20, 25])), money(subtotal * Decimal("0.5")))
            adj.append({"type": "credit", "amount": float(amount),
                        "allocation": "proportional" if method == "itemized" else rng.choice(["proportional", "equal"]),
                        "description": rng.choice(["Gift card", "Store credit", "Rewards points"])})
        return adj

    def add_expense(self, group_id, members, spend, day, monthly_rent=None):
        if monthly_rent:
            category, desc, subtotal, taxed = "Rent", "Monthly rent", monthly_rent, False
        else:
            category, descs, lo, hi, taxed = rng.choice(spend)
            desc = rng.choice(descs)
            subtotal = money(rng.uniform(lo, hi))
        method, subtotal, participants, items = self.build_split(members, category, subtotal)
        adjustments = self.build_adjustments(category, subtotal, taxed, method)
        payer = rng.choice(members)
        recorder = payer if rng.random() < 0.8 else rng.choice(members)
        try:
            res = self.call("sp_add_expense", (
                recorder, group_id, CATEGORY[category], payer, desc, subtotal, method, day,
                json.dumps(participants), json.dumps(items), json.dumps(adjustments), 0))
            self.stats["expenses"] += 1
            return res[11]
        except mysql.connector.Error as err:
            # business-rule rejections (e.g. an equal credit larger than a share) are skipped
            self.stats["rejected"] += 1
            if err.sqlstate != "45000":
                raise
            return None

    # ------------------------------------------------------------ settle up
    def settle_some(self, group_id, day, fraction):
        pending = self.sql("SELECT settlement_id, receiver_id FROM settlement "
                           "WHERE group_id = %s AND status = 'pending'", (group_id,))
        for sid, receiver in pending:
            if rng.random() < fraction:
                created = day - timedelta(days=rng.randint(1, 6))
                # pending rows are editable; back-date when the suggestion was made
                self.sql("UPDATE settlement SET date_created = %s WHERE settlement_id = %s", (created, sid))
                self.call("sp_complete_settlement", (receiver, sid, day))
                self.stats["settlements_completed"] += 1

    # --------------------------------------------------------------- groups
    def run_group(self, spec, members, events):
        name, gtype, size, start, end, n_exp, spend = spec
        members = list(members)
        admin = members[0]["id"]
        res = self.call("sp_create_group", (admin, name, gtype, 0))
        gid = res[3]
        late_joiner = None
        if gtype == "household" and size >= 4:
            late_joiner = members.pop()  # joins halfway through
        for m in members[1:]:
            self.call("sp_add_member", (admin, gid, m["email"], 0))
        member_ids = [m["id"] for m in members]
        join_dates = {m: start for m in member_ids}

        span = (end - start).days
        days = sorted(start + timedelta(days=rng.randint(0, max(span, 0))) for _ in range(n_exp))
        rent = money(rng.choice([2400, 2800, 3200, 3600, 4200])) if gtype == "household" else None
        rent_months = set()
        checkpoint = max(8, n_exp // 12)
        halfway = days[len(days) // 2] if days else start
        transferred = moved_out = False

        for i, day in enumerate(days):
            if late_joiner and day >= halfway and late_joiner["id"] not in member_ids:
                self.call("sp_add_member", (admin, gid, late_joiner["email"], 0))
                member_ids.append(late_joiner["id"])
                join_dates[late_joiner["id"]] = day
            if gtype == "household" and (day.year, day.month) not in rent_months:
                rent_months.add((day.year, day.month))
                self.add_expense(gid, member_ids, spend, day.replace(day=1) if day.day > 1 else day, rent)
            self.add_expense(gid, member_ids, spend, day)

            if (i + 1) % checkpoint == 0:
                self.settle_some(gid, day, fraction=0.7)

            # story events, once per group where they fit
            if not transferred and name == "Fenway Roommates" and day >= halfway:
                new_admin = member_ids[1]
                self.call("sp_transfer_admin", (admin, gid, new_admin))
                events.append(f"{name}: admin role transferred on {day}")
                admin = new_admin
                transferred = True
            if not moved_out and name == "Allston House" and i > len(days) * 0.75:
                self.settle_some(gid, day, fraction=1.0)  # everyone settles before the move out
                leaver = next(u for u in member_ids if u != admin)
                self.call("sp_leave_group", (leaver, gid))
                member_ids.remove(leaver)
                events.append(f"{name}: member {leaver} settled up and moved out on {day}")
                moved_out = True

        if gtype == "dinner":
            self.settle_some(gid, end + timedelta(days=2), fraction=1.0)  # dinners get fully settled
        elif gtype == "trip" and end < TODAY - timedelta(days=30):
            self.settle_some(gid, min(end + timedelta(days=10), TODAY), fraction=0.85)
        else:
            self.settle_some(gid, TODAY, fraction=0.3)

        # back-date creation and join dates to match the simulated history
        group_created = start - timedelta(days=rng.randint(0, 5))
        self.sql("UPDATE expense_group SET date_created = %s WHERE group_id = %s", (group_created, gid))
        self.sql("UPDATE expense SET date_created = expense_date WHERE group_id = %s", (gid,))
        for uid, d in join_dates.items():
            if uid in member_ids:
                self.sql("UPDATE group_member SET date_joined = %s WHERE group_id = %s AND user_id = %s",
                         (max(group_created, d), gid, uid))
        return gid

    def backdate_users(self):
        self.sql("""UPDATE app_user u
                       JOIN (SELECT gm.user_id, MIN(gm.date_joined) AS first_join
                               FROM group_member gm GROUP BY gm.user_id) f ON f.user_id = u.user_id
                        SET u.date_created = f.first_join - INTERVAL (u.user_id % 20) DAY""")
        self.sql("""UPDATE app_user SET date_created = '2024-12-01' - INTERVAL (user_id % 30) DAY
                     WHERE user_id NOT IN (SELECT user_id FROM group_member)""")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="localhost")
    ap.add_argument("--port", type=int, default=3306)
    ap.add_argument("--user", default="root")
    ap.add_argument("--password", default="")
    ap.add_argument("--database", default="expense_splitter")
    a = ap.parse_args()

    conn = mysql.connector.connect(host=a.host, port=a.port, user=a.user, password=a.password,
                                   database=a.database, autocommit=True)
    s = Seeder(conn)
    if s.sql("SELECT COUNT(*) FROM app_user")[0][0] > 0:
        raise SystemExit("The schema already has data. Reload the schema scripts first.")

    users = s.create_users()
    thomas, david = users[-2], users[-1]
    others = users[:-2]
    # the two demo accounts belong to a few groups (first in the list = admin)
    demo_groups = {"Mission Hill Apartment": [david, thomas],
                   "Lisbon Spring Break": [thomas, david],
                   "Friendsgiving Dinner": [david],
                   "Pickup Basketball League": [thomas]}
    events = []
    for spec in GROUPS:
        fixed = demo_groups.get(spec[0], [])
        members = fixed + rng.sample(others, spec[2] - len(fixed))
        s.run_group(spec, members, events)

    s.backdate_users()
    totals = s.sql("""SELECT (SELECT COUNT(*) FROM app_user), (SELECT COUNT(*) FROM expense_group),
                             (SELECT COUNT(*) FROM group_member), (SELECT COUNT(*) FROM expense),
                             (SELECT COUNT(*) FROM expense_item), (SELECT COUNT(*) FROM item_assignment),
                             (SELECT COUNT(*) FROM expense_adjustment), (SELECT COUNT(*) FROM expense_share),
                             (SELECT COUNT(*) FROM settlement WHERE status = 'pending'),
                             (SELECT COUNT(*) FROM settlement WHERE status = 'completed')""")[0]
    labels = ["users", "groups", "memberships", "expenses", "items", "item assignments",
              "adjustments", "shares", "pending settlements", "completed settlements"]
    for l, v in zip(labels, totals):
        print(f"{l:>22}: {v}")
    print(f"{'rejected by rules':>22}: {s.stats['rejected']}")
    for e in events:
        print("event:", e)
    print(f"Demo logins: thomas.howes@example.com / david.cuellar@example.com, password {DEMO_PASSWORD}")


if __name__ == "__main__":
    main()
