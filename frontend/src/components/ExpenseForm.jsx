import { useEffect, useState } from "react";
import { api, formatMoney } from "../api.js";
import { useAuth } from "../auth.jsx";

const METHODS = [
  { value: "equal", label: "Equally" },
  { value: "percentage", label: "By percentage" },
  { value: "itemized", label: "By item" },
];

const ADJUSTMENT_TYPES = [
  { value: "tax", label: "Tax" },
  { value: "discount", label: "Discount" },
  { value: "credit", label: "Credit" },
];

function today() {
  const d = new Date();
  const pad = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

const round2 = (n) => Math.round(n * 100) / 100;

function evenPercents(ids) {
  if (ids.length === 0) return {};
  const base = Math.floor(10000 / ids.length) / 100;
  const result = {};
  ids.forEach((id, i) => {
    result[id] = i === 0 ? round2(100 - base * (ids.length - 1)) : base;
  });
  return result;
}

function initialState(members, userId, existing) {
  const memberIds = members.map((m) => m.user_id);
  if (!existing) {
    return {
      description: "",
      subtotal: "",
      category_id: "",
      paid_by: userId,
      expense_date: today(),
      split_method: "equal",
      equal: memberIds,
      percents: evenPercents(memberIds),
      items: [{ name: "", price: "", user_ids: [] }],
      adjustments: [],
    };
  }
  const { expense, shares, items, adjustments } = existing;
  const shareIds = shares.map((s) => s.user_id);
  const percents = {};
  shares.forEach((s) => {
    if (s.share_percent != null) percents[s.user_id] = Number(s.share_percent);
  });
  return {
    description: expense.description,
    subtotal: String(expense.subtotal_amount),
    category_id: expense.category_id,
    paid_by: expense.paid_by,
    expense_date: expense.expense_date,
    split_method: expense.split_method,
    equal: expense.split_method === "equal" ? shareIds : memberIds,
    percents: expense.split_method === "percentage" ? percents : evenPercents(memberIds),
    items: items.length
      ? items.map((i) => ({ name: i.item_name, price: String(i.price), user_ids: i.user_ids }))
      : [{ name: "", price: "", user_ids: [] }],
    adjustments: adjustments.map((a) => ({
      type: a.adjustment_type,
      amount: String(a.amount),
      allocation: a.allocation_method,
      description: a.description || "",
    })),
  };
}

export default function ExpenseForm({ group, existing, onSaved, onCancel }) {
  const { user } = useAuth();
  const members = group.members;
  const [form, setForm] = useState(() => initialState(members, user.user_id, existing));
  const [categories, setCategories] = useState([]);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    api.get("/categories").then((rows) => {
      setCategories(rows);
      setForm((f) => (f.category_id ? f : { ...f, category_id: rows.find((c) => c.category_name === "Other")?.category_id ?? rows[0]?.category_id }));
    });
  }, []);

  const set = (field, value) => setForm((f) => ({ ...f, [field]: value }));

  const itemTotal = round2(form.items.reduce((sum, i) => sum + (Number(i.price) || 0), 0));
  const subtotal = form.split_method === "itemized" ? itemTotal : Number(form.subtotal) || 0;
  const adjustmentTotal = form.adjustments.reduce(
    (sum, a) => sum + (a.type === "tax" ? 1 : -1) * (Number(a.amount) || 0),
    0
  );
  const total = round2(subtotal + adjustmentTotal);
  const percentTotal = round2(
    Object.entries(form.percents).reduce((sum, [, p]) => sum + (Number(p) || 0), 0)
  );

  function toggleEqual(id) {
    set("equal", form.equal.includes(id) ? form.equal.filter((x) => x !== id) : [...form.equal, id]);
  }

  function setPercent(id, value) {
    set("percents", { ...form.percents, [id]: value });
  }

  function updateItem(index, changes) {
    set("items", form.items.map((item, i) => (i === index ? { ...item, ...changes } : item)));
  }

  function toggleItemUser(index, id) {
    const item = form.items[index];
    updateItem(index, {
      user_ids: item.user_ids.includes(id) ? item.user_ids.filter((x) => x !== id) : [...item.user_ids, id],
    });
  }

  function updateAdjustment(index, changes) {
    set("adjustments", form.adjustments.map((a, i) => (i === index ? { ...a, ...changes } : a)));
  }

  function validate() {
    if (!form.description.trim()) return "Add a description.";
    if (subtotal <= 0) return "Enter an amount greater than zero.";
    if (form.split_method === "equal" && form.equal.length === 0) return "Choose at least one person to split with.";
    if (form.split_method === "percentage" && Math.abs(percentTotal - 100) > 0.001)
      return `Percentages add up to ${percentTotal}%. They need to add up to 100%.`;
    if (form.split_method === "itemized") {
      for (const item of form.items) {
        if (!item.name.trim() || !(Number(item.price) > 0)) return "Every item needs a name and a price.";
        if (item.user_ids.length === 0) return `Choose who had "${item.name}".`;
      }
    }
    for (const a of form.adjustments) {
      if (!(Number(a.amount) > 0)) return "Every tax, discount or credit needs an amount.";
    }
    return "";
  }

  async function submit(e) {
    e.preventDefault();
    const problem = validate();
    if (problem) {
      setError(problem);
      return;
    }

    let participants = [];
    if (form.split_method === "equal") participants = form.equal.map((id) => ({ user_id: id }));
    if (form.split_method === "percentage")
      participants = Object.entries(form.percents)
        .filter(([, p]) => Number(p) > 0)
        .map(([id, p]) => ({ user_id: Number(id), percent: Number(p) }));

    const payload = {
      description: form.description.trim(),
      subtotal,
      category_id: Number(form.category_id),
      paid_by: Number(form.paid_by),
      expense_date: form.expense_date,
      split_method: form.split_method,
      participants,
      items:
        form.split_method === "itemized"
          ? form.items.map((i) => ({ name: i.name.trim(), price: Number(i.price), user_ids: i.user_ids }))
          : [],
      adjustments: form.adjustments.map((a) => ({
        type: a.type,
        amount: Number(a.amount),
        allocation: a.allocation,
        description: a.description.trim() || null,
      })),
    };

    setBusy(true);
    setError("");
    try {
      const saved = existing
        ? await api.put(`/expenses/${existing.expense.expense_id}`, payload)
        : await api.post(`/groups/${group.group_id}/expenses`, payload);
      onSaved(saved);
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <form className="stack expense-form" onSubmit={submit} noValidate>
      <div className="form-grid">
        <div className="field span-2">
          <label htmlFor="description">Description</label>
          <input
            id="description"
            value={form.description}
            onChange={(e) => set("description", e.target.value)}
            placeholder="Groceries, dinner, Airbnb…"
            autoFocus
          />
        </div>
        <div className="field">
          <label htmlFor="subtotal">Amount before tax</label>
          {form.split_method === "itemized" ? (
            <input id="subtotal" value={formatMoney(itemTotal)} disabled />
          ) : (
            <input
              id="subtotal"
              type="number"
              inputMode="decimal"
              min="0.01"
              step="0.01"
              value={form.subtotal}
              onChange={(e) => set("subtotal", e.target.value)}
              placeholder="0.00"
            />
          )}
        </div>
        <div className="field">
          <label htmlFor="expense_date">Date</label>
          <input id="expense_date" type="date" value={form.expense_date} onChange={(e) => set("expense_date", e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="paid_by">Paid by</label>
          <select id="paid_by" value={form.paid_by} onChange={(e) => set("paid_by", Number(e.target.value))}>
            {members.map((m) => (
              <option key={m.user_id} value={m.user_id}>
                {m.user_id === user.user_id ? "You" : m.member_name}
              </option>
            ))}
          </select>
        </div>
        <div className="field">
          <label htmlFor="category">Category</label>
          <select id="category" value={form.category_id} onChange={(e) => set("category_id", Number(e.target.value))}>
            {categories.map((c) => (
              <option key={c.category_id} value={c.category_id}>
                {c.category_name}
              </option>
            ))}
          </select>
        </div>
      </div>

      <fieldset className="split">
        <legend>Split</legend>
        <div className="segmented" role="radiogroup">
          {METHODS.map((m) => (
            <label key={m.value} className={form.split_method === m.value ? "on" : ""}>
              <input
                type="radio"
                name="split_method"
                checked={form.split_method === m.value}
                onChange={() => set("split_method", m.value)}
              />
              {m.label}
            </label>
          ))}
        </div>

        {form.split_method === "equal" && (
          <ul className="pick-list">
            {members.map((m) => (
              <li key={m.user_id}>
                <label>
                  <input type="checkbox" checked={form.equal.includes(m.user_id)} onChange={() => toggleEqual(m.user_id)} />
                  <span>{m.member_name}</span>
                  <span className="muted num">
                    {form.equal.includes(m.user_id) && form.equal.length > 0 ? formatMoney(total / form.equal.length) : ""}
                  </span>
                </label>
              </li>
            ))}
          </ul>
        )}

        {form.split_method === "percentage" && (
          <>
            <ul className="pick-list">
              {members.map((m) => (
                <li key={m.user_id}>
                  <label htmlFor={`pct-${m.user_id}`}>
                    <span>{m.member_name}</span>
                  </label>
                  <span className="pct-input">
                    <input
                      id={`pct-${m.user_id}`}
                      type="number"
                      min="0"
                      max="100"
                      step="0.01"
                      value={form.percents[m.user_id] ?? ""}
                      onChange={(e) => setPercent(m.user_id, e.target.value)}
                      placeholder="0"
                    />
                    %
                  </span>
                </li>
              ))}
            </ul>
            <div className="spread small">
              <span className={Math.abs(percentTotal - 100) > 0.001 ? "owe" : "owed"}>Total {percentTotal}% of 100%</span>
              <button type="button" className="link-btn" onClick={() => set("percents", evenPercents(members.map((m) => m.user_id)))}>
                Split evenly
              </button>
            </div>
          </>
        )}

        {form.split_method === "itemized" && (
          <div className="stack items">
            {form.items.map((item, index) => (
              <div className="item-row" key={index}>
                <div className="row">
                  <input
                    aria-label="Item name"
                    placeholder="Item"
                    value={item.name}
                    onChange={(e) => updateItem(index, { name: e.target.value })}
                    className="grow"
                  />
                  <input
                    aria-label="Item price"
                    type="number"
                    min="0.01"
                    step="0.01"
                    placeholder="0.00"
                    value={item.price}
                    onChange={(e) => updateItem(index, { price: e.target.value })}
                    className="price"
                  />
                  {form.items.length > 1 && (
                    <button
                      type="button"
                      className="close-btn"
                      aria-label="Remove item"
                      onClick={() => set("items", form.items.filter((_, i) => i !== index))}
                    >
                      ×
                    </button>
                  )}
                </div>
                <div className="chips" aria-label="Who had this">
                  {members.map((m) => (
                    <button
                      type="button"
                      key={m.user_id}
                      className={`chip ${item.user_ids.includes(m.user_id) ? "on" : ""}`}
                      aria-pressed={item.user_ids.includes(m.user_id)}
                      onClick={() => toggleItemUser(index, m.user_id)}
                    >
                      {m.member_name.split(" ")[0]}
                    </button>
                  ))}
                </div>
              </div>
            ))}
            <button
              type="button"
              className="btn btn-quiet btn-sm"
              onClick={() => set("items", [...form.items, { name: "", price: "", user_ids: [] }])}
            >
              Add item
            </button>
          </div>
        )}
      </fieldset>

      <fieldset className="split">
        <legend>Tax, discounts and credits</legend>
        {form.adjustments.map((a, index) => (
          <div className="adjustment-row" key={index}>
            <select aria-label="Type" value={a.type} onChange={(e) => updateAdjustment(index, { type: e.target.value })}>
              {ADJUSTMENT_TYPES.map((t) => (
                <option key={t.value} value={t.value}>
                  {t.label}
                </option>
              ))}
            </select>
            <input
              aria-label="Amount"
              type="number"
              min="0.01"
              step="0.01"
              placeholder="0.00"
              value={a.amount}
              onChange={(e) => updateAdjustment(index, { amount: e.target.value })}
              className="price"
            />
            <select
              aria-label="How to share it"
              value={a.allocation}
              onChange={(e) => updateAdjustment(index, { allocation: e.target.value })}
            >
              <option value="proportional">Split by share</option>
              <option value="equal">Split equally</option>
            </select>
            <input
              aria-label="Note"
              placeholder="Note (optional)"
              value={a.description}
              onChange={(e) => updateAdjustment(index, { description: e.target.value })}
              className="grow"
            />
            <button
              type="button"
              className="close-btn"
              aria-label="Remove"
              onClick={() => set("adjustments", form.adjustments.filter((_, i) => i !== index))}
            >
              ×
            </button>
          </div>
        ))}
        <div className="row">
          <button
            type="button"
            className="btn btn-quiet btn-sm"
            onClick={() =>
              set("adjustments", [...form.adjustments, { type: "tax", amount: "", allocation: "proportional", description: "" }])
            }
          >
            Add tax, discount or credit
          </button>
        </div>
      </fieldset>

      <div className="form-total spread">
        <span>Total</span>
        <span className="num">{formatMoney(total)}</span>
      </div>

      {error && <p className="error">{error}</p>}

      <div className="row">
        <button className="btn" type="submit" disabled={busy}>
          {existing ? "Save changes" : "Add expense"}
        </button>
        <button className="btn btn-quiet" type="button" onClick={onCancel}>
          Cancel
        </button>
      </div>
    </form>
  );
}
