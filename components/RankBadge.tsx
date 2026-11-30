import { tierOf } from '../lib/exp';

/** 티어 로고 10종. 직접 그린 펜촉 하나가 바탕이고, 티어가 오를수록 색과 장식이 더해진다(누적):
 *  브론즈 왼쪽 잉크 방울 · 실버 오른쪽 방울 · 골드 테두리 · 플래티넘 점선 테두리 · 에메랄드 별 · 다이아몬드 월계 · 마스터 별 대신 관 ·
 *  그랜드마스터 바깥 점선 테두리 · 챌린저 하늘색 광택(반짝임과 펜촉 윤곽선).
 *  색만으로 구분하지 않는다: aria-label·툴팁에 '골드 III' 같은 이름이 있고, 옆에 로마 숫자 단계가 보인다. */
// [채움, 윤곽] — 아이언 어두운 회색 · 브론즈 구리 · 실버 은 · 골드 금 · 플래티넘 청록 · 에메랄드 초록 · 다이아몬드 하늘 · 마스터 보라 · 그랜드마스터 빨강 · 챌린저 금
const COLORS: [string, string][] = [
  ['#5b6169', '#3d4147'], ['#b96b3a', '#8a4a22'], ['#b7c0cb', '#7d8794'], ['#e0aa1e', '#a97a0c'], ['#22a39b', '#13706a'],
  ['#2f9d58', '#1d6b3a'], ['#5cc0ee', '#2f89b4'], ['#8352cb', '#59309b'], ['#d63a3d', '#9c2022'], ['#e0aa1e', '#a97a0c'],
];
const SKY = '#7fd6ff';

export default function RankBadge({ level, size = 18, showTier = true }: { level: number; size?: number; showTier?: boolean }) {
  const t = tierOf(level);
  const i = t.tierIndex;
  const [c, edge] = COLORS[i] ?? COLORS[0];
  return <span className="rankBadge" role="img" aria-label={t.label} title={t.label}>
    <svg width={size} height={size} viewBox="0 0 32 32" aria-hidden="true" focusable="false">
      {i >= 8 && <circle cx="16" cy="16.5" r="15.4" fill="none" stroke={c} strokeWidth="0.7" strokeDasharray="1 2" />}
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
      <path d="M16 5.2 21.2 12.4C21.2 17 19 21.2 16 26.6 13 21.2 10.8 17 10.8 12.4Z" fill={c} stroke={edge} strokeWidth="0.8" strokeLinejoin="round" />
      <path d="M16 13.4V26" stroke="var(--surface, #fff)" strokeWidth="0.9" strokeLinecap="round" />
      <circle cx="16" cy="12.9" r="1.4" fill="var(--surface, #fff)" />
      <path d="M12.6 9.6h6.8" stroke="var(--surface, #fff)" strokeWidth="0.6" opacity="0.55" />
      {i >= 5 && i < 7 && <path d="m16 1.6.9 1.9 2 .3-1.5 1.4.4 2L16 6.2l-1.8.9.4-2-1.5-1.4 2-.3Z" fill={c} />}
      {i >= 7 && <path d="M11.2 5.6 12.2 1.8l2.2 2.2 1.6-2.8 1.6 2.8 2.2-2.2 1 3.8Z" fill={c} />}
      {i >= 1 && <circle cx="6.2" cy="27.4" r="1.7" fill={c} />}
      {i >= 2 && <circle cx="25.8" cy="27.4" r="1.7" fill={c} />}
      {i >= 9 && <>
        <path d="M13 11.2C12.2 14.2 13 17.4 14.4 20" fill="none" stroke={SKY} strokeWidth="1.2" strokeLinecap="round" />
        <path d="m25.6 4.4.7 1.9 1.9.7-1.9.7-.7 1.9-.7-1.9-1.9-.7 1.9-.7Z" fill={SKY} />
      </>}
    </svg>
    {showTier && <span className="rankTier" aria-hidden="true">{t.roman}</span>}
  </span>;
}
