import { useCallback, useEffect, useState } from "react";
import { useOutletContext } from "react-router-dom";
import { api, formatMoney } from "../api.js";
import { useAuth } from "../auth.jsx";
import Balance from "../components/Balance.jsx";

export default function SettleTab() {
  const { group, reloadGroup } = useOutletContext();
  const { user } = useAuth();
  const [data, setData] = useState(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(null);

  const load = useCallback(() => {
    return api
      .get(`/groups/${group.group_id}/balances`)
      .then(setData)
      .catch((err) => setError(err.message));
  }, [group.group_id]);

  useEffect(() => {
    load();
  }, [load]);

  async function complete(settlement) {
    setBusy(settlement.settlement_id);
    setError("");
    try {
      await api.post(`/settlements/${settlement.settlement_id}/complete`);
      await Promise.all([load(), reloadGroup()]);
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(null);
    }
  }

  async function recalculate() {
    setBusy("all");
    setError("");
    try {
      setData(await api.post(`/groups/${group.group_id}/settlements/regenerate`));
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(null);
    }
  }

  if (!data) return error ? <p className="error">{error}</p> : <p className="muted">Loading balances…</p>;

  const { balances, settlements } = data;
  const name = (id, fallback) => (id === user.user_id ? "You" : fallback);

  return (
    <div className="settle">
      <section className="stack">
        <div className="spread">
          <h2>Suggested payments</h2>
          <button className="btn btn-quiet btn-sm" onClick={recalculate} disabled={busy === "all"}>
            Recalculate
          </button>
        </div>
        {error && <p className="error">{error}</p>}
        {settlements.length === 0 ? (
          <div className="empty">Everyone is settled up. There's nothing to pay.</div>
        ) : (
          <>
            <p className="small muted">
              {settlements.length} {settlements.length === 1 ? "payment settles" : "payments settle"} every balance in
              this group. The person receiving the money marks it as received.
            </p>
            <ul className="ledger">
              {settlements.map((s) => {
                return (
                  <li key={s.settlement_id}>
                    <div className="ledger-row payment">
                      <span>
                        <strong>{name(s.payer_id, s.payer_name)}</strong>
                        <span className="muted"> {s.payer_id === user.user_id ? "pay" : "pays"} </span>
                        <strong>{s.receiver_id === user.user_id ? "you" : s.receiver_name}</strong>
                        {s.payer_id === user.user_id && (
                          <span className="small muted ledger-meta">
                            {s.receiver_name.split(" ")[0]} will mark it as received once you've paid.
                          </span>
                        )}
                      </span>
                      <span className="row">
                        <span className="ledger-amount">{formatMoney(s.amount)}</span>
                        {s.receiver_id === user.user_id && (
                          <button
                            className="btn btn-settle btn-sm"
                            onClick={() => complete(s)}
                            disabled={busy === s.settlement_id}
                          >
                            Mark as received
                          </button>
                        )}
                      </span>
                    </div>
                  </li>
                );
              })}
            </ul>
          </>
        )}
      </section>

      <section className="stack">
        <h2>Balances</h2>
        <table className="report-table">
          <tbody>
            {balances.map((b) => (
              <tr key={b.user_id}>
                <td>
                  {b.user_id === user.user_id ? "You" : b.member_name}
                  {b.role === "admin" && <span className="tag">Admin</span>}
                </td>
                <td className="right">
                  <Balance amount={b.balance} you={b.user_id === user.user_id} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
    </div>
  );
}
