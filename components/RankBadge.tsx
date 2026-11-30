import { rankOf } from '../lib/exp';

/** 직급 로고 8종. 직접 그린 펜촉 하나가 바탕이고, 직급이 오를수록 색과 장식(잉크 방울 → 테두리 → 별 → 월계 → 관)이 더해진다.
 *  장식은 누적이다: 1급 이상 왼쪽 방울, 2급 오른쪽 방울, 3급 테두리, 4급 점선 테두리, 5급 별, 6급 월계, 7급 별 대신 관. 단계(1~5)는 옆 숫자로 보인다. */
const COLORS = ['#8b95a1', '#a8703d', '#5b86a8', '#2f9a8c', '#3b73c9', '#7d55c0', '#c0453a', '#c99710'];

export default function RankBadge({ level, size = 18, showTier = true }: { level: number; size?: number; showTier?: boolean }) {
  const r = rankOf(level);
  const c = COLORS[r.rankIndex] ?? COLORS[0];
  const i = r.rankIndex;
  return <span className="rankBadge" role="img" aria-label={r.label} title={r.label}>
    <svg width={size} height={size} viewBox="0 0 32 32" aria-hidden="true" focusable="false">
      {i >= 3 && <circle cx="16" cy="16.5" r="14.2" fill="none" stroke={c} strokeWidth="1.4" />}
      {i >= 4 && <circle cx="16" cy="16.5" r="11.9" fill="none" stroke={c} strokeWidth="0.9" strokeDasharray="1.6 2.2" />}
      {i >= 6 && <g fill="none" stroke={c} strokeWidth="1.6" strokeLinecap="round">
        <path d="M5.2 22.5C2.6 18.4 2.8 12.6 6 8.6" /><path d="M26.8 22.5c2.6-4.1 2.4-9.9-.8-13.9" />
      </g>}
      {i >= 6 && <g fill={c}>
        <ellipse cx="4.6" cy="17.6" rx="1.5" ry="0.8" transform="rotate(-35 4.6 17.6)" /><ellipse cx="27.4" cy="17.6" rx="1.5" ry="0.8" transform="rotate(35 27.4 17.6)" />
        <ellipse cx="6" cy="12.6" rx="1.5" ry="0.8" transform="rotate(-60 6 12.6)" /><ellipse cx="26" cy="12.6" rx="1.5" ry="0.8" transform="rotate(60 26 12.6)" />
      </g>}
      {/* 펜촉: 어깨에서 끝으로 모이는 윤곽, 가운데 틈과 둥근 구멍 */}
      <path d="M16 5.2 21.2 12.4C21.2 17 19 21.2 16 26.6 13 21.2 10.8 17 10.8 12.4Z" fill={c} />
      <path d="M16 13.4V26" stroke="var(--surface, #fff)" strokeWidth="0.9" strokeLinecap="round" />
      <circle cx="16" cy="12.9" r="1.4" fill="var(--surface, #fff)" />
      <path d="M12.6 9.6h6.8" stroke="var(--surface, #fff)" strokeWidth="0.6" opacity="0.55" />
      {i === 5 && <path d="m16 1.6.9 1.9 2 .3-1.5 1.4.4 2L16 6.2l-1.8.9.4-2-1.5-1.4 2-.3Z" fill={c} />}
      {i >= 7 && <path d="M11.2 5.6 12.2 1.8l2.2 2.2 1.6-2.8 1.6 2.8 2.2-2.2 1 3.8Z" fill={c} />}
      {i >= 1 && <circle cx="6.2" cy="27.4" r="1.7" fill={c} />}
      {i >= 2 && <circle cx="25.8" cy="27.4" r="1.7" fill={c} />}
    </svg>
    {showTier && <span className="rankTier" aria-hidden="true">{r.tier}</span>}
  </span>;
}
