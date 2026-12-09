import { useState } from "react";
import { api } from "../api.js";
import { useAuth } from "../auth.jsx";

function ProfileForm() {
  const { user, setUser } = useAuth();
  const [fields, setFields] = useState({
    first_name: user.first_name,
    last_name: user.last_name,
    email: user.email,
  });
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);

  const update = (e) => setFields({ ...fields, [e.target.name]: e.target.value });

  async function submit(e) {
    e.preventDefault();
    setError("");
    setSaved(false);
    try {
      setUser(await api.put("/auth/me", fields));
      setSaved(true);
    } catch (err) {
      setError(err.message);
    }
  }

  return (
    <form className="panel stack" onSubmit={submit}>
      <h2>Your details</h2>
      {error && <p className="error">{error}</p>}
      <div className="form-grid">
        <div className="field">
          <label htmlFor="p_first">First name</label>
          <input id="p_first" name="first_name" value={fields.first_name} onChange={update} required />
        </div>
        <div className="field">
          <label htmlFor="p_last">Last name</label>
          <input id="p_last" name="last_name" value={fields.last_name} onChange={update} required />
        </div>
        <div className="field span-2">
          <label htmlFor="p_email">Email</label>
          <input id="p_email" name="email" type="email" value={fields.email} onChange={update} required />
        </div>
      </div>
      <div className="row">
        <button className="btn" type="submit">
          Save changes
        </button>
        {saved && <span className="small owed">Saved</span>}
      </div>
    </form>
  );
}

function PasswordForm() {
  const [fields, setFields] = useState({ current_password: "", new_password: "", confirm: "" });
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);

  const update = (e) => setFields({ ...fields, [e.target.name]: e.target.value });

  async function submit(e) {
    e.preventDefault();
    setError("");
    setSaved(false);
    if (fields.new_password !== fields.confirm) {
      setError("The new passwords don't match.");
      return;
    }
    try {
      await api.put("/auth/me/password", {
        current_password: fields.current_password,
        new_password: fields.new_password,
      });
      setFields({ current_password: "", new_password: "", confirm: "" });
      setSaved(true);
    } catch (err) {
      setError(err.message);
    }
  }

  return (
    <form className="panel stack" onSubmit={submit}>
      <h2>Change password</h2>
      {error && <p className="error">{error}</p>}
      <div className="field">
        <label htmlFor="current_password">Current password</label>
        <input
          id="current_password"
          name="current_password"
          type="password"
          autoComplete="current-password"
          value={fields.current_password}
          onChange={update}
          required
        />
      </div>
      <div className="form-grid">
        <div className="field">
          <label htmlFor="new_password">New password</label>
          <input
            id="new_password"
            name="new_password"
            type="password"
            autoComplete="new-password"
            minLength={8}
            value={fields.new_password}
            onChange={update}
            required
          />
        </div>
        <div className="field">
          <label htmlFor="confirm">Repeat new password</label>
          <input
            id="confirm"
            name="confirm"
            type="password"
            autoComplete="new-password"
            value={fields.confirm}
            onChange={update}
            required
          />
        </div>
      </div>
      <div className="row">
        <button className="btn" type="submit">
          Change password
        </button>
        {saved && <span className="small owed">Password changed</span>}
      </div>
    </form>
  );
}

export default function ProfilePage() {
  return (
    <div className="stack profile">
      <h1>Your profile</h1>
      <ProfileForm />
      <PasswordForm />
    </div>
  );
}
