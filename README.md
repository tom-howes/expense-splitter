# Expense Splitter

A group expense-splitting app built with Python, MySQL, and React.

## Setup

### Requirements
- Python 3.11+
- MySQL Server 8.0+
- Node.js 18+

### Backend
```bash
python -m venv venv
source venv/bin/activate        # Windows: venv\Scripts\activate
pip install -r requirements.txt
cp .env.example .env            # then fill in your database credentials
```

### Database
```bash
mysql -u root -p < database/schema.sql
python database/seed.py
```

### Run
```bash
python backend/app.py
```

## Project Structure
```
backend/    Flask API
database/   Schema and seed data
frontend/   React app
```
