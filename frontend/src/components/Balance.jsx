import { formatMoney } from "../api.js";

export function balanceLabel(amount, you = true) {
  const n = Number(amount) || 0;
  if (Math.abs(n) < 0.005) return "Settled up";
  if (n > 0) return you ? "You're owed" : "Is owed";
  return you ? "You owe" : "Owes";
}

export default function Balance({ amount, you = true }) {
  const n = Number(amount) || 0;
  const tone = Math.abs(n) < 0.005 ? "muted" : n > 0 ? "owed" : "owe";
  return (
    <span className={`balance ${tone}`}>
      <span className="balance-label small">{balanceLabel(n, you)}</span>
      {Math.abs(n) >= 0.005 && <span className="balance-amount num">{formatMoney(Math.abs(n))}</span>}
    </span>
  );
}
