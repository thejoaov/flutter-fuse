/** The folded pennant of Fuse. */
export function Mark({ className }: { className?: string }) {
  return (
    <svg viewBox="250 105 560 815" className={className} aria-hidden="true">
      <path d="M346 402H756L346 895Z" fill="#fff" stroke="#cdc5fb" strokeWidth="24" />
      <path d="M514 402H656L346 774.5V601Z" fill="#d5ccff" />
      <path d="M273 129H787L273 738Z" fill="#7b64f7" />
    </svg>
  );
}

/** The mark with the name, in the color of the text around it. */
export function Logo() {
  return (
    <svg viewBox="26 12 362 96" className="h-7 w-auto" role="img" aria-label="Fuse">
      <g transform="translate(0,6) scale(0.105)">
        <path d="M346 402H756L346 895Z" fill="#fff" stroke="#cdc5fb" strokeWidth="24" />
        <path d="M514 402H656L346 774.5V601Z" fill="#d5ccff" />
        <path d="M273 129H787L273 738Z" fill="#7b64f7" />
      </g>
      <g transform="translate(116,18)" fill="currentColor">
        <path d="M0 0H54L43.5 12.5H14V33.5H43.5L33 46H14V82H0Z" />
        <path d="M64 34 77.5 23V54C77.5 65.5 83.5 71 92 71C101.5 71 108 64.5 108 52.5V34L121.5 23V82H109V73.5C104.5 79.8 97.2 83.8 87.8 83.8C72.8 83.8 64 74 64 57.2Z" />
        <path d="M163.5 21.4C177.2 21.4 186.2 26.2 190.4 33L177 40.5C174.5 35.8 170 33.2 163.3 33.2C157.2 33.2 152.8 35.8 152.8 39.8C152.8 43.4 155.9 45.4 162.5 46.8L171 48.6C184 51.3 190.8 56.6 190.8 66.2C190.8 77.3 180.4 83.8 164.8 83.8C149.2 83.8 139.6 78.2 135 70L148.5 62.6C151.4 68.5 156.6 72 164.8 72C172.2 72 177 69.5 177 65.4C177 61.6 173.8 59.7 167 58.3L158.5 56.5C146.2 53.9 139.3 48.4 139.3 39.4C139.3 28.6 149 21.4 163.5 21.4Z" />
        <path d="M234.5 21.4C252.8 21.4 265 34 265 52.8V57H217.5C218.8 66.5 225.5 72 236.2 72C244 72 250 69.2 253.8 64.5L264.2 68.2L255.2 77C249.6 81.4 243 83.8 235.4 83.8C216.4 83.8 203.8 71.4 203.8 52.6C203.8 34 216.2 21.4 234.5 21.4ZM217.8 46.5H251.2C250.2 38 243.8 32.8 234.6 32.8C225.5 32.8 219.2 38 217.8 46.5Z" />
      </g>
    </svg>
  );
}
