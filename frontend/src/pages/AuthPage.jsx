import { useState } from "react";
import { Link, Navigate, useNavigate } from "react-router-dom";
import { useAuth } from "../auth.jsx";

export default function AuthPage({ mode }) {
  const { user, login, register } = useAuth();
  const navigate = useNavigate();
  const [fields, setFields] = useState({ first_name: "", last_name: "", email: "", password: "" });
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const isLogin = mode === "login";

  if (user) return <Navigate to="/" replace />;

  function update(e) {
    setFields({ ...fields, [e.target.name]: e.target.value });
  }

  async function submit(e) {
    e.preventDefault();
    setError("");
    setBusy(true);
    try {
      if (isLogin) await login(fields.email, fields.password);
      else await register(fields);
      navigate("/");
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="auth">
      <div className="auth-head">
        <h1>Expense Splitter</h1>
        <p className="muted">Track shared costs and settle up in as few payments as possible.</p>
      </div>
      <form className="panel stack" onSubmit={submit}>
        <h2>{isLogin ? "Log in" : "Create an account"}</h2>
        {error && <p className="error">{error}</p>}
        {!isLogin && (
          <div className="form-grid">
            <div className="field">
              <label htmlFor="first_name">First name</label>
              <input id="first_name" name="first_name" value={fields.first_name} onChange={update} required />
            </div>
            <div className="field">
              <label htmlFor="last_name">Last name</label>
              <input id="last_name" name="last_name" value={fields.last_name} onChange={update} required />
            </div>
          </div>
        )}
        <div className="field">
          <label htmlFor="email">Email</label>
          <input id="email" name="email" type="email" autoComplete="email" value={fields.email} onChange={update} required />
        </div>
        <div className="field">
          <label htmlFor="password">Password</label>
          <input
            id="password"
            name="password"
            type="password"
            autoComplete={isLogin ? "current-password" : "new-password"}
            minLength={isLogin ? undefined : 8}
            value={fields.password}
            onChange={update}
            required
          />
        </div>
        <button className="btn" type="submit" disabled={busy}>
          {isLogin ? "Log in" : "Create account"}
        </button>
        <p className="small muted">
          {isLogin ? (
            <>
              New here? <Link to="/register">Create an account</Link>
            </>
          ) : (
            <>
              Already have an account? <Link to="/login">Log in</Link>
            </>
          )}
        </p>
      </form>
    </div>
  );
}
