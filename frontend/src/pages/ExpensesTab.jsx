import { useCallback, useEffect, useMemo, useState } from "react";
import { useOutletContext } from "react-router-dom";
import { api, formatDate, formatMoney } from "../api.js";
import { useAuth } from "../auth.jsx";
import ExpenseDetail from "../components/ExpenseDetail.jsx";
import ExpenseForm from "../components/ExpenseForm.jsx";
import Modal from "../components/Modal.jsx";

function monthLabel(dateString) {
  const [y, m] = dateString.split("-").map(Number);
  return new Date(y, m - 1, 1).toLocaleDateString("en-US", { month: "long", year: "numeric" });
}

export default function ExpensesTab() {
  const { group, reloadGroup } = useOutletContext();
  const { user } = useAuth();
  const [expenses, setExpenses] = useState(null);
  const [error, setError] = useState("");
  const [search, setSearch] = useState("");
  const [category, setCategory] = useState("");
  const [viewing, setViewing] = useState(null);
  const [editing, setEditing] = useState(null);

  const load = useCallback(() => {
    return api
      .get(`/groups/${group.group_id}/expenses`)
      .then(setExpenses)
      .catch((err) => setError(err.message));
  }, [group.group_id]);

  useEffect(() => {
    load();
  }, [load]);

  function changed() {
    setViewing(null);
    setEditing(null);
    load();
    reloadGroup();
  }

  const categories = useMemo(
    () => [...new Set((expenses || []).map((e) => e.category_name))].sort(),
    [expenses]
  );

  const months = useMemo(() => {
    const q = search.trim().toLowerCase();
    const filtered = (expenses || []).filter(
      (e) =>
        (!category || e.category_name === category) &&
        (!q || e.description.toLowerCase().includes(q) || e.paid_by_name.toLowerCase().includes(q))
    );
    const byMonth = [];
    for (const e of filtered) {
      const key = e.expense_date.slice(0, 7);
      let bucket = byMonth[byMonth.length - 1];
      if (!bucket || bucket.key !== key) {
        bucket = { key, label: monthLabel(e.expense_date), total: 0, rows: [] };
        byMonth.push(bucket);
      }
      bucket.rows.push(e);
      bucket.total += e.total_amount;
    }
    return byMonth;
  }, [expenses, search, category]);

  if (error) return <p className="error">{error}</p>;
  if (!expenses) return <p className="muted">Loading expenses…</p>;

  return (
    <div className="stack">
      <div className="spread">
        <div className="row filters">
          <input
            type="search"
            placeholder="Search expenses or payers"
            aria-label="Search expenses"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
          <select aria-label="Category" value={category} onChange={(e) => setCategory(e.target.value)}>
            <option value="">All categories</option>
            {categories.map((c) => (
              <option key={c}>{c}</option>
            ))}
          </select>
        </div>
        <button className="btn" onClick={() => setEditing("new")}>
          Add expense
        </button>
      </div>

      {expenses.length === 0 ? (
        <div className="empty">
          <p>No expenses yet.</p>
          <p className="small">Add the first one to start tracking who owes what.</p>
        </div>
      ) : months.length === 0 ? (
        <div className="empty">No expenses match your search.</div>
      ) : (
        months.map((m) => (
          <section key={m.key} className="month">
            <div className="spread month-head">
              <h3>{m.label}</h3>
              <span className="small muted num">{formatMoney(m.total)}</span>
            </div>
            <ul className="ledger">
              {m.rows.map((e) => (
                <li key={e.expense_id}>
                  <button className="ledger-row" onClick={() => setViewing(e.expense_id)}>
                    <span>
                      <span className="ledger-title">{e.description}</span>
                      <span className="small muted ledger-meta">
                        {formatDate(e.expense_date)}, {e.category_name}, paid by{" "}
                        {e.paid_by === user.user_id ? "you" : e.paid_by_name}
                      </span>
                    </span>
                    <span className="ledger-amount">{formatMoney(e.total_amount)}</span>
                  </button>
                </li>
              ))}
            </ul>
          </section>
        ))
      )}

      {viewing && (
        <Modal title="Expense" onClose={() => setViewing(null)}>
          <ExpenseDetail
            expenseId={viewing}
            onEdit={(data) => {
              setViewing(null);
              setEditing(data);
            }}
            onDeleted={changed}
          />
        </Modal>
      )}

      {editing && (
        <Modal title={editing === "new" ? "Add expense" : "Edit expense"} onClose={() => setEditing(null)}>
          <ExpenseForm
            group={group}
            existing={editing === "new" ? null : editing}
            onSaved={changed}
            onCancel={() => setEditing(null)}
          />
        </Modal>
      )}
    </div>
  );
}
