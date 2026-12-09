import { useEffect, useState } from "react";
import { useOutletContext } from "react-router-dom";
import {
  Bar,
  BarChart,
  CartesianGrid,
  Legend,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from "recharts";
import { api, formatMoney } from "../api.js";

const INK = "#334155";
const PAID = "#18785a";
const CONSUMED = "#a7b0ba";
const GRID = "#e4e7e1";
const AXIS = { fontSize: 12, fill: "#5e6875" };

const compactMoney = (v) =>
  v >= 1000 ? `$${(v / 1000).toFixed(v >= 10000 ? 0 : 1)}k` : `$${Math.round(v)}`;

function monthName(key) {
  const [y, m] = key.split("-").map(Number);
  return new Date(y, m - 1, 1).toLocaleDateString("en-US", { month: "short", year: "2-digit" });
}

function ChartTooltip({ active, payload, label, labelFormatter }) {
  if (!active || !payload?.length) return null;
  return (
    <div className="chart-tip">
      <p className="chart-tip-label">{labelFormatter ? labelFormatter(label) : label}</p>
      {payload.map((p) => (
        <p key={p.dataKey} className="num">
          <span className="swatch" style={{ background: p.color }} />
          {p.name}: {formatMoney(p.value)}
        </p>
      ))}
    </div>
  );
}

function MonthTooltip({ active, payload, label }) {
  if (!active || !payload?.length) return null;
  const row = payload[0].payload;
  return (
    <div className="chart-tip">
      <p className="chart-tip-label">{monthName(label)}</p>
      <p className="num">Spent: {formatMoney(row.total_spent)}</p>
      <p className="num muted">
        {row.expense_count} {row.expense_count === 1 ? "expense" : "expenses"}, {formatMoney(row.running_total)} so far
      </p>
    </div>
  );
}

function CategoryReport({ groupId }) {
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [rows, setRows] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    const params = new URLSearchParams();
    if (from) params.set("from", from);
    if (to) params.set("to", to);
    api
      .get(`/groups/${groupId}/reports/categories?${params}`)
      .then((r) => {
        setRows(r);
        setError("");
      })
      .catch((err) => setError(err.message));
  }, [groupId, from, to]);

  return (
    <section className="panel stack report">
      <div className="spread">
        <h2>Spending by category</h2>
        <div className="row small">
          <label className="row">
            From <input type="date" value={from} onChange={(e) => setFrom(e.target.value)} />
          </label>
          <label className="row">
            To <input type="date" value={to} onChange={(e) => setTo(e.target.value)} />
          </label>
          {(from || to) && (
            <button
              className="link-btn"
              onClick={() => {
                setFrom("");
                setTo("");
              }}
            >
              Clear dates
            </button>
          )}
        </div>
      </div>
      {error && <p className="error">{error}</p>}
      {rows && rows.length === 0 && <div className="empty">No expenses in this date range.</div>}
      {rows && rows.length > 0 && (
        <div className="report-body">
          <ResponsiveContainer width="100%" height={Math.max(160, rows.length * 38)}>
            <BarChart data={rows} layout="vertical" margin={{ left: 8, right: 24 }}>
              <CartesianGrid horizontal={false} stroke={GRID} />
              <XAxis type="number" tickFormatter={compactMoney} tick={AXIS} axisLine={false} tickLine={false} />
              <YAxis type="category" dataKey="category_name" width={110} tick={AXIS} axisLine={false} tickLine={false} />
              <Tooltip content={<ChartTooltip />} cursor={{ fill: "#f0f2ee" }} />
              <Bar dataKey="total_spent" name="Spent" fill={INK} radius={[0, 3, 3, 0]} barSize={20} />
            </BarChart>
          </ResponsiveContainer>
          <table className="report-table">
            <thead>
              <tr>
                <th>Category</th>
                <th className="right">Expenses</th>
                <th className="right">Spent</th>
                <th className="right">Share</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.category_name}>
                  <td>{r.category_name}</td>
                  <td className="right num">{r.expense_count}</td>
                  <td className="right num">{formatMoney(r.total_spent)}</td>
                  <td className="right num">{r.percent_of_total}%</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

function MonthlyReport({ groupId }) {
  const [rows, setRows] = useState(null);

  useEffect(() => {
    api.get(`/groups/${groupId}/reports/monthly`).then(setRows);
  }, [groupId]);

  if (!rows) return null;

  return (
    <section className="panel stack report">
      <h2>Spending by month</h2>
      {rows.length === 0 ? (
        <div className="empty">No expenses yet.</div>
      ) : (
        <ResponsiveContainer width="100%" height={280}>
          <BarChart data={rows} margin={{ left: 8, right: 8, top: 8 }}>
            <CartesianGrid vertical={false} stroke={GRID} />
            <XAxis dataKey="month" tickFormatter={monthName} tick={AXIS} axisLine={false} tickLine={false} />
            <YAxis tickFormatter={compactMoney} tick={AXIS} axisLine={false} tickLine={false} width={56} />
            <Tooltip content={<MonthTooltip />} cursor={{ fill: "#f0f2ee" }} />
            <Bar dataKey="total_spent" name="Spent that month" fill={INK} radius={[3, 3, 0, 0]} maxBarSize={48} />
          </BarChart>
        </ResponsiveContainer>
      )}
    </section>
  );
}

function MemberReport({ groupId }) {
  const [rows, setRows] = useState(null);

  useEffect(() => {
    api.get(`/groups/${groupId}/reports/members`).then(setRows);
  }, [groupId]);

  if (!rows) return null;

  const data = rows.map((r) => ({ ...r, first_name: r.member_name.split(" ")[0] }));

  return (
    <section className="panel stack report">
      <div>
        <h2>Who paid and who used it</h2>
        <p className="small muted">
          Paid is what each person put on their card. Consumed is their share of the group's expenses.
        </p>
      </div>
      <ResponsiveContainer width="100%" height={280}>
        <BarChart data={data} margin={{ left: 8, right: 8, top: 8 }}>
          <CartesianGrid vertical={false} stroke={GRID} />
          <XAxis dataKey="first_name" tick={AXIS} axisLine={false} tickLine={false} interval={0} />
          <YAxis tickFormatter={compactMoney} tick={AXIS} axisLine={false} tickLine={false} width={56} />
          <Tooltip content={<ChartTooltip />} cursor={{ fill: "#f0f2ee" }} />
          <Legend iconType="circle" itemSorter={null} wrapperStyle={{ fontSize: 13 }} />
          <Bar dataKey="total_paid" name="Paid" fill={PAID} radius={[3, 3, 0, 0]} maxBarSize={32} />
          <Bar dataKey="total_consumed" name="Consumed" fill={CONSUMED} radius={[3, 3, 0, 0]} maxBarSize={32} />
        </BarChart>
      </ResponsiveContainer>
      <table className="report-table">
        <thead>
          <tr>
            <th>Member</th>
            <th className="right">Paid</th>
            <th className="right">% of total</th>
            <th className="right">Consumed</th>
            <th className="right">% of total</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((r) => (
            <tr key={r.user_id}>
              <td>{r.member_name}</td>
              <td className="right num">{formatMoney(r.total_paid)}</td>
              <td className="right num muted">{r.percent_of_total_paid ?? 0}%</td>
              <td className="right num">{formatMoney(r.total_consumed)}</td>
              <td className="right num muted">{r.percent_of_total_consumed ?? 0}%</td>
            </tr>
          ))}
        </tbody>
      </table>
    </section>
  );
}

export default function ReportsTab() {
  const { group } = useOutletContext();
  return (
    <div className="stack">
      <MemberReport groupId={group.group_id} />
      <CategoryReport groupId={group.group_id} />
      <MonthlyReport groupId={group.group_id} />
    </div>
  );
}
