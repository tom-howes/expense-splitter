import { useEffect, useState } from "react";
import { api, formatDate, formatMoney } from "../api.js";

const SPLIT_LABELS = {
  equal: "Split equally",
  percentage: "Split by percentage",
  itemized: "Split by item",
};

const ADJUSTMENT_LABELS = { tax: "Tax", discount: "Discount", credit: "Credit" };

export default function ExpenseDetail({ expenseId, onEdit, onDeleted }) {
  const [data, setData] = useState(null);
  const [error, setError] = useState("");
  const [confirming, setConfirming] = useState(false);

  useEffect(() => {
    api.get(`/expenses/${expenseId}`).then(setData).catch((err) => setError(err.message));
  }, [expenseId]);

  async function remove() {
    try {
      await api.del(`/expenses/${expenseId}`);
      onDeleted();
    } catch (err) {
      setError(err.message);
      setConfirming(false);
    }
  }

  if (error && !data) return <p className="error">{error}</p>;
  if (!data) return <p className="muted">Loading…</p>;

  const { expense, shares, items, adjustments } = data;

  return (
    <div className="stack">
      {error && <p className="error">{error}</p>}
      <div className="receipt-detail">
        <div className="spread">
          <div>
            <h3>{expense.description}</h3>
            <p className="small muted">
              {formatDate(expense.expense_date)}, {expense.category_name}
            </p>
          </div>
          <p className="receipt-detail-total num">{formatMoney(expense.total_amount)}</p>
        </div>

        <p className="small">
          Paid by <strong>{expense.paid_by_name}</strong>. {SPLIT_LABELS[expense.split_method]}.
        </p>

        {items.length > 0 && (
          <table className="lines">
            <caption>Items</caption>
            <tbody>
              {items.map((item) => (
                <tr key={item.item_id}>
                  <td>{item.item_name}</td>
                  <td className="muted">{item.assigned_to}</td>
                  <td className="num right">{formatMoney(item.price)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}

        <table className="lines">
          <tbody>
            <tr>
              <td>Subtotal</td>
              <td />
              <td className="num right">{formatMoney(expense.subtotal_amount)}</td>
            </tr>
            {adjustments.map((a) => (
              <tr key={a.adjustment_id} className="muted">
                <td>
                  {ADJUSTMENT_LABELS[a.adjustment_type]}
                  {a.description ? `: ${a.description}` : ""}
                </td>
                <td className="small">{a.allocation_method === "equal" ? "split equally" : "split by share"}</td>
                <td className="num right">
                  {a.adjustment_type === "tax" ? "" : "−"}
                  {formatMoney(a.amount)}
                </td>
              </tr>
            ))}
            <tr className="lines-total">
              <td>Total</td>
              <td />
              <td className="num right">{formatMoney(expense.total_amount)}</td>
            </tr>
          </tbody>
        </table>

        <table className="lines">
          <caption>Who owes what</caption>
          <tbody>
            {shares.map((s) => (
              <tr key={s.user_id}>
                <td>{s.member_name}</td>
                <td className="muted small">{s.share_percent != null ? `${s.share_percent}%` : ""}</td>
                <td className="num right">{formatMoney(s.amount_owed)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <p className="small muted">Recorded by {expense.recorded_by_name}</p>

      {expense.can_edit && (
        <div className="row">
          <button className="btn" onClick={() => onEdit(data)}>
            Edit expense
          </button>
          {confirming ? (
            <>
              <button className="btn btn-danger" onClick={remove}>
                Yes, delete it
              </button>
              <button className="btn btn-quiet" onClick={() => setConfirming(false)}>
                Keep it
              </button>
            </>
          ) : (
            <button className="btn btn-danger" onClick={() => setConfirming(true)}>
              Delete
            </button>
          )}
        </div>
      )}
    </div>
  );
}
