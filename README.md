# Expense Splitter

A group expense-splitting app built with Python (Flask), MySQL, and React.

Users create groups for trips, households and dinners, record who paid for what,
split each expense equally, by percentage or item by item (with tax, discounts and
credits shared fairly), and settle up with the smallest set of payments.

## Requirements

- Python 3.11+
- MySQL Server 8.0.16+
- Node.js 20.19+

## Setup

### 1. Database

Load the self-contained dump. It creates the `expense_splitter` database with its
tables, views, functions, procedures, triggers, event and seed data.

```bash
mysql -u root -p < database/HowesTCuellarD_expense_splitter_dump.sql
```

Or in MySQL Workbench: Server > Data Import > Import from Self-Contained File.

### 2. Backend

```bash
python -m venv venv
source venv/bin/activate        # Windows: venv\Scripts\activate
pip install -r requirements.txt
cp .env.example .env            # Windows: copy .env.example .env
```

Fill in your MySQL password (and any random string for `SECRET_KEY`) in `.env`, then run:

```bash
python backend/app.py
```

The API runs on http://localhost:5000.

### 3. Frontend

In a second terminal:

```bash
cd frontend
npm install
npm run dev
```

Open http://localhost:5173. The dev server forwards `/api` requests to Flask.

## Demo accounts

Every seeded account uses the password `Demo1234!`.

| Email | Admin of |
|---|---|
| thomas.howes@example.com | Lisbon Spring Break, Pickup Basketball League |
| david.cuellar@example.com | Mission Hill Apartment, Friendsgiving Dinner |

## Project structure

```
backend/
  app.py          Flask app, JSON encoding and error handling
  db.py           Connection pool and stored procedure helpers
  auth.py         Register, login, logout, profile and password
  groups.py       Groups and members
  expenses.py     Expenses and categories
  settlements.py  Balances, settle up and reports
database/
  sql/            Tables, views, functions, triggers, procedures, events
  seed/           Seed data generator and business rule tests
  PROCEDURES.md   Stored procedure reference used by the backend
frontend/
  src/pages/      Groups, group tabs (expenses, settle up, reports, members), profile
  src/components/ Expense form, expense details, modal, balance
```

## API

All routes are under `/api` and use a session cookie after login.

| Method | Route | Description |
|---|---|---|
| POST | `/auth/register`, `/auth/login`, `/auth/logout` | Account and session |
| GET, PUT | `/auth/me` | Current user, update profile |
| PUT | `/auth/me/password` | Change password |
| GET, POST | `/groups` | Your groups, create a group |
| GET, PUT, DELETE | `/groups/:id` | Group with members, rename, delete |
| POST | `/groups/:id/members` | Add a member by email |
| DELETE | `/groups/:id/members/:userId` | Remove a member |
| POST | `/groups/:id/leave` | Leave a group |
| POST | `/groups/:id/admin` | Hand the admin role to another member |
| GET | `/categories` | Expense categories |
| GET, POST | `/groups/:id/expenses` | List or add expenses |
| GET, PUT, DELETE | `/expenses/:id` | Expense details, edit, delete |
| GET | `/groups/:id/balances` | Balances and suggested payments |
| POST | `/groups/:id/settlements/regenerate` | Recalculate suggested payments |
| POST | `/settlements/:id/complete` | Receiver confirms a payment |
| GET | `/groups/:id/reports/categories?from=&to=` | Spending by category |
| GET | `/groups/:id/reports/members` | Paid vs. consumed per member |
| GET | `/groups/:id/reports/monthly` | Spending per month with running total |

Business rule errors from the stored procedures come back as `400` with an
`error` message that the frontend shows as is.
