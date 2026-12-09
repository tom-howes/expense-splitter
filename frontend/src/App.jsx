import { Route, Routes } from "react-router-dom";
import { AuthProvider } from "./auth.jsx";
import Layout from "./components/Layout.jsx";
import AuthPage from "./pages/AuthPage.jsx";

function Placeholder() {
  return <h1>Your groups</h1>;
}

export default function App() {
  return (
    <AuthProvider>
      <Routes>
        <Route path="/login" element={<AuthPage mode="login" />} />
        <Route path="/register" element={<AuthPage mode="register" />} />
        <Route element={<Layout />}>
          <Route path="/" element={<Placeholder />} />
        </Route>
      </Routes>
    </AuthProvider>
  );
}
