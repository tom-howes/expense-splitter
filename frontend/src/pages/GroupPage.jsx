import { useCallback, useEffect, useState } from "react";
import { Link, NavLink, Outlet, useParams } from "react-router-dom";
import { api, formatMoney } from "../api.js";
import { balanceLabel } from "../components/Balance.jsx";
import { GROUP_TYPES } from "./GroupsPage.jsx";

export default function GroupPage() {
  const { groupId } = useParams();
  const [group, setGroup] = useState(null);
  const [error, setError] = useState("");

  const reload = useCallback(() => {
    return api
      .get(`/groups/${groupId}`)
      .then(setGroup)
      .catch((err) => setError(err.message));
  }, [groupId]);

  useEffect(() => {
    setGroup(null);
    setError("");
    reload();
  }, [reload]);

  if (error)
    return (
      <div className="stack">
        <p className="error">{error}</p>
        <Link to="/">Back to your groups</Link>
      </div>
    );
  if (!group) return <p className="muted">Loading group…</p>;

  const balance = group.my_balance;
  const tone = Math.abs(balance) < 0.005 ? "muted" : balance > 0 ? "owed" : "owe";
  const typeLabel = GROUP_TYPES.find((t) => t.value === group.group_type)?.label;

  return (
    <div className="stack">
      <Link to="/" className="small muted back-link">
        Your groups
      </Link>
      <div className="group-head">
        <div>
          <h1>{group.group_name}</h1>
          <p className="muted">
            {typeLabel}, {group.member_count} {group.member_count === 1 ? "member" : "members"}
            {group.role === "admin" && ", you're the admin"}
          </p>
        </div>
        <div className={`group-balance ${tone}`}>
          <p className="small">{balanceLabel(balance)}</p>
          {tone !== "muted" && <p className="group-balance-amount num">{formatMoney(Math.abs(balance))}</p>}
        </div>
      </div>

      <nav className="tabs">
        <NavLink to="" end>
          Expenses
        </NavLink>
        <NavLink to="settle">Settle up</NavLink>
        <NavLink to="reports">Reports</NavLink>
        <NavLink to="members">Members</NavLink>
      </nav>

      <Outlet context={{ group, reloadGroup: reload }} />
    </div>
  );
}
