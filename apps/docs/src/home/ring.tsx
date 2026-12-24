/** The widget of the example app: how many days in a row, out of 30. */
export function Ring({ days, goal = 30 }: { days: number; goal?: number }) {
  const length = 2 * Math.PI * 41;
  return (
    <span className="home-ring">
      <svg viewBox="0 0 100 100" aria-hidden="true">
        <circle cx="50" cy="50" r="41" fill="none" stroke="#f26b21" strokeOpacity="0.2" strokeWidth="9" />
        <circle
          cx="50"
          cy="50"
          r="41"
          fill="none"
          stroke="#f26b21"
          strokeWidth="9"
          strokeLinecap="round"
          strokeDasharray={length}
          strokeDashoffset={length * (1 - days / goal)}
          transform="rotate(-90 50 50)"
        />
      </svg>
      <b>{days}</b>
    </span>
  );
}
