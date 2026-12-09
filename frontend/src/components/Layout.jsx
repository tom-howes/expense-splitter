import { Link, NavLink, Navigate, Outlet } from "react-router-dom";
import { useAuth } from "../auth.jsx";

export default function Layout() {
  const { user, loading, logout } = useAuth();

  if (loading) return <p className="page muted">Loading…</p>;
  if (!user) return <Navigate to="/login" replace />;

  return (
    <>
      <header className="topbar">
        <div className="topbar-inner">
          <Link to="/" className="brand">
            Expense Splitter
          </Link>
          <nav>
            <NavLink to="/" end>
              Groups
            </NavLink>
            <NavLink to="/profile">{user.first_name}</NavLink>
            <button className="btn btn-quiet btn-sm" onClick={logout}>
              Log out
            </button>
          </nav>
        </div>
      </header>
      <main className="page">
        <Outlet />
      </main>
    </>
  );
}
