import { Navigate, Route, Routes } from "react-router-dom";
import { AuthProvider } from "./auth.jsx";
import Layout from "./components/Layout.jsx";
import AuthPage from "./pages/AuthPage.jsx";
import ExpensesTab from "./pages/ExpensesTab.jsx";
import GroupPage from "./pages/GroupPage.jsx";
import GroupsPage from "./pages/GroupsPage.jsx";
import MembersTab from "./pages/MembersTab.jsx";
import ProfilePage from "./pages/ProfilePage.jsx";
import ReportsTab from "./pages/ReportsTab.jsx";
import SettleTab from "./pages/SettleTab.jsx";

export default function App() {
  return (
    <AuthProvider>
      <Routes>
        <Route path="/login" element={<AuthPage mode="login" />} />
        <Route path="/register" element={<AuthPage mode="register" />} />
        <Route element={<Layout />}>
          <Route path="/" element={<GroupsPage />} />
          <Route path="/profile" element={<ProfilePage />} />
          <Route path="/groups/:groupId" element={<GroupPage />}>
            <Route index element={<ExpensesTab />} />
            <Route path="settle" element={<SettleTab />} />
            <Route path="reports" element={<ReportsTab />} />
            <Route path="members" element={<MembersTab />} />
          </Route>
        </Route>
        <Route path="*" element={<Navigate to="/" replace />} />
      </Routes>
    </AuthProvider>
  );
}
