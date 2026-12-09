import { useState } from "react";
import { useNavigate, useOutletContext } from "react-router-dom";
import { api } from "../api.js";
import { useAuth } from "../auth.jsx";
import Balance from "../components/Balance.jsx";
import { GROUP_TYPES } from "./GroupsPage.jsx";

function GroupSettings({ group, onSaved }) {
  const navigate = useNavigate();
  const [name, setName] = useState(group.group_name);
  const [type, setType] = useState(group.group_type);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);

  async function save(e) {
    e.preventDefault();
    setError("");
    setSaved(false);
    try {
      await api.put(`/groups/${group.group_id}`, { group_name: name, group_type: type });
      await onSaved();
      setSaved(true);
    } catch (err) {
      setError(err.message);
    }
  }

  async function remove() {
    try {
      await api.del(`/groups/${group.group_id}`);
      navigate("/");
    } catch (err) {
      setError(err.message);
    }
  }

  return (
    <section className="panel stack">
      <h2>Group settings</h2>
      <form className="stack" onSubmit={save}>
        {error && <p className="error">{error}</p>}
        <div className="form-grid">
          <div className="field">
            <label htmlFor="settings_name">Name</label>
            <input id="settings_name" value={name} onChange={(e) => setName(e.target.value)} required />
          </div>
          <div className="field">
            <label htmlFor="settings_type">Type</label>
            <select id="settings_type" value={type} onChange={(e) => setType(e.target.value)}>
              {GROUP_TYPES.map((t) => (
                <option key={t.value} value={t.value}>
                  {t.label}
                </option>
              ))}
            </select>
          </div>
        </div>
        <div className="row">
          <button className="btn" type="submit">
            Save changes
          </button>
          {saved && <span className="small owed">Saved</span>}
        </div>
      </form>

      <div className="danger-zone stack">
        <p className="small">
          Deleting the group removes every expense and payment in it for all members. This can't be undone.
        </p>
        <div className="row">
          {confirmDelete ? (
            <>
              <button className="btn btn-danger" onClick={remove}>
                Yes, delete {group.group_name}
              </button>
              <button className="btn btn-quiet" onClick={() => setConfirmDelete(false)}>
                Keep group
              </button>
            </>
          ) : (
            <button className="btn btn-danger" onClick={() => setConfirmDelete(true)}>
              Delete group
            </button>
          )}
        </div>
      </div>
    </section>
  );
}

export default function MembersTab() {
  const { group, reloadGroup } = useOutletContext();
  const { user } = useAuth();
  const navigate = useNavigate();
  const [email, setEmail] = useState("");
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const isAdmin = group.role === "admin";

  async function run(action, success) {
    setError("");
    setMessage("");
    try {
      await action();
      await reloadGroup();
      if (success) setMessage(success);
    } catch (err) {
      setError(err.message);
    }
  }

  function addMember(e) {
    e.preventDefault();
    run(async () => {
      await api.post(`/groups/${group.group_id}/members`, { email });
      setEmail("");
    }, `Added ${email} to the group.`);
  }

  function removeMember(member) {
    run(() => api.del(`/groups/${group.group_id}/members/${member.user_id}`), `Removed ${member.member_name}.`);
  }

  function makeAdmin(member) {
    run(
      () => api.post(`/groups/${group.group_id}/admin`, { user_id: member.user_id }),
      `${member.member_name} is now the admin.`
    );
  }

  async function leave() {
    setError("");
    try {
      await api.post(`/groups/${group.group_id}/leave`);
      navigate("/");
    } catch (err) {
      setError(err.message);
    }
  }

  return (
    <div className="members">
      <section className="stack">
        <h2>Members</h2>
        {error && <p className="error">{error}</p>}
        {message && <p className="notice">{message}</p>}

        {isAdmin && (
          <form className="row" onSubmit={addMember}>
            <input
              type="email"
              aria-label="Email of the person to add"
              placeholder="Email of the person to add"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              className="grow"
              required
            />
            <button className="btn" type="submit">
              Add member
            </button>
          </form>
        )}

        <ul className="ledger">
          {group.members.map((m) => (
            <li key={m.user_id}>
              <div className="ledger-row">
                <span>
                  <span className="ledger-title">{m.user_id === user.user_id ? `${m.member_name} (you)` : m.member_name}</span>{" "}
                  {m.role === "admin" && <span className="tag">Admin</span>}
                  {isAdmin && m.role !== "admin" && (
                    <span className="row member-actions">
                      <button className="link-btn small" onClick={() => makeAdmin(m)}>
                        Make admin
                      </button>
                      <button className="link-btn small danger-link" onClick={() => removeMember(m)}>
                        Remove
                      </button>
                    </span>
                  )}
                </span>
                <Balance amount={m.balance} you={m.user_id === user.user_id} />
              </div>
            </li>
          ))}
        </ul>
        <p className="small muted">
          Members can only be removed or leave once their balance is settled. The admin has to hand over the role before
          leaving.
        </p>

        {!isAdmin && (
          <div className="row">
            <button className="btn btn-danger" onClick={leave}>
              Leave group
            </button>
          </div>
        )}
      </section>

      {isAdmin && <GroupSettings group={group} onSaved={reloadGroup} />}
    </div>
  );
}
