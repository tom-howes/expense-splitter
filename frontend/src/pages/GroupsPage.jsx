import { useEffect, useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { api, formatMoney } from "../api.js";
import Balance from "../components/Balance.jsx";
import Modal from "../components/Modal.jsx";

export const GROUP_TYPES = [
  { value: "trip", label: "Trip" },
  { value: "household", label: "Household" },
  { value: "dinner", label: "Dinner" },
  { value: "other", label: "Other" },
];

function CreateGroupForm({ onCreated }) {
  const [name, setName] = useState("");
  const [type, setType] = useState("trip");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      onCreated(await api.post("/groups", { group_name: name, group_type: type }));
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  }

  return (
    <form className="stack" onSubmit={submit}>
      {error && <p className="error">{error}</p>}
      <div className="field">
        <label htmlFor="group_name">Group name</label>
        <input id="group_name" value={name} onChange={(e) => setName(e.target.value)} placeholder="Lisbon spring break" required autoFocus />
      </div>
      <div className="field">
        <span className="label">Type</span>
        <div className="segmented" role="radiogroup">
          {GROUP_TYPES.map((t) => (
            <label key={t.value} className={type === t.value ? "on" : ""}>
              <input type="radio" name="group_type" value={t.value} checked={type === t.value} onChange={() => setType(t.value)} />
              {t.label}
            </label>
          ))}
        </div>
      </div>
      <p className="small muted">You'll be the group's admin and can add members by email.</p>
      <div className="row">
        <button className="btn" type="submit" disabled={busy}>
          Create group
        </button>
      </div>
    </form>
  );
}

export default function GroupsPage() {
  const [groups, setGroups] = useState(null);
  const [error, setError] = useState("");
  const [creating, setCreating] = useState(false);
  const navigate = useNavigate();

  useEffect(() => {
    api.get("/groups").then(setGroups).catch((err) => setError(err.message));
  }, []);

  if (error) return <p className="error">{error}</p>;
  if (!groups) return <p className="muted">Loading groups…</p>;

  const owed = groups.reduce((sum, g) => sum + Math.max(g.my_balance, 0), 0);
  const owe = groups.reduce((sum, g) => sum + Math.max(-g.my_balance, 0), 0);

  return (
    <div className="stack">
      <div className="spread">
        <h1>Your groups</h1>
        <button className="btn" onClick={() => setCreating(true)}>
          New group
        </button>
      </div>

      <div className="totals">
        <div>
          <p className="small muted">You're owed</p>
          <p className={`totals-amount num ${owed > 0 ? "owed" : "muted"}`}>{formatMoney(owed)}</p>
        </div>
        <div>
          <p className="small muted">You owe</p>
          <p className={`totals-amount num ${owe > 0 ? "owe" : "muted"}`}>{formatMoney(owe)}</p>
        </div>
      </div>

      {groups.length === 0 ? (
        <div className="empty">
          <p>You're not in any groups yet.</p>
          <p className="small">Create one for a trip, your household or a dinner, or ask a friend to add you by email.</p>
        </div>
      ) : (
        <ul className="ledger">
          {groups.map((g) => (
            <li key={g.group_id}>
              <Link className="ledger-row" to={`/groups/${g.group_id}`}>
                <span>
                  <span className="ledger-title">{g.group_name}</span>{" "}
                  {g.role === "admin" && <span className="tag">Admin</span>}
                  <span className="small muted ledger-meta">
                    {GROUP_TYPES.find((t) => t.value === g.group_type)?.label}, {g.member_count}{" "}
                    {g.member_count === 1 ? "member" : "members"}
                  </span>
                </span>
                <Balance amount={g.my_balance} />
              </Link>
            </li>
          ))}
        </ul>
      )}

      {creating && (
        <Modal title="New group" onClose={() => setCreating(false)}>
          <CreateGroupForm onCreated={(g) => navigate(`/groups/${g.group_id}`)} />
        </Modal>
      )}
    </div>
  );
}
