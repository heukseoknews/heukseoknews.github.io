/** 활동 점수(EXP)·등급: 설정, 레벨 계산, 서버 응답 해석, 서버 규칙의 참조 구현(테스트용).
 *  점수는 서버(supabase/migrations/0007_exp.sql)만 계산한다. 이 파일의 계산은 화면 표시용이고,
 *  EXP_CONFIG·EXP_KINDS 는 0007 의 시드값과 같아야 한다(tests/exp.test.ts 가 SQL 파일과 비교한다).
 *  EXP·레벨은 순위·★·섞은 점수·피드백·라벨과 무관하다. 어떤 점수 계산에도 쓰지 않는다(사양: docs/gamification.md). */

/** 레벨 설정(한 곳). base·step·streakEvery 는 서버 private.exp_settings 와 같은 값이어야 한다.
 *  tiers(티어 수)·steps(티어당 단계 수)는 화면의 이름 붙이기에만 쓴다. 서버는 둘의 곱(최고 레벨 40)만 쓴다 — 서버 시드의 ranks 8 × tiers 5 는
 *  1차 사양(직급 8×5)의 값이고 곱이 같아 그대로 둔다(docs/gamification.md 3장). */
export const EXP_CONFIG = { base: 8, step: 3, tiers: 10, steps: 4, streakEvery: 7 } as const;
export type ExpConfig = { base: number; step: number; tiers: number; steps: number; streakEvery: number };

/** 적립 종류별 점수·하루 한도. 서버 private.exp_kinds 와 같은 값(2·3단계는 여기에 종류만 더한다) */
export const EXP_KINDS: Record<string, { points: number; dailyCap: number; label: string }> = {
  checkin: { points: 10, dailyCap: 10, label: '출석' },
  streak_bonus: { points: 20, dailyCap: 20, label: '연속 출석 보너스' },
  click: { points: 1, dailyCap: 10, label: '기사 읽기' },      // 0008: 같은 기사 하루 1회, 내역은 하루 한 줄로 합쳐짐
  share: { points: 3, dailyCap: 9, label: '채팅 공유' },        // 0008: 기사를 붙인 채팅 글, 같은 기사 하루 1회
};
/** 활동 화면의 하루 한도 줄(서버 quota 키 순서) */
export const QUOTA_LABEL: Record<string, string> = { click: '오늘 클릭 점수', share: '오늘 공유 점수' };
export const QUOTA_ORDER = ['click', 'share'] as const;
export const kindLabel = (kind: string) => EXP_KINDS[kind]?.label ?? '활동';

/** 티어(낮은 순). 표시는 '골드 III' 처럼 티어 이름 + 로마 숫자 단계 */
export const TIERS = ['아이언', '브론즈', '실버', '골드', '플래티넘', '에메랄드', '다이아몬드', '마스터', '그랜드마스터', '챌린저'] as const;
/** 티어 안에서 첫 레벨이 맨 앞(IV), 마지막이 I. 단계 수가 4보다 크면 앞쪽은 숫자로 보인다 */
const ROMAN = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X'];

export const maxLevel = (c: ExpConfig = EXP_CONFIG) => c.tiers * c.steps;
/** 레벨 n → n+1 에 필요한 점수 */
export const needFor = (n: number, c: ExpConfig = EXP_CONFIG) => c.base + c.step * (n - 1);
/** 레벨 n 에 도달하는 누적 점수(Lv1 = 0) */
export const floorOf = (n: number, c: ExpConfig = EXP_CONFIG) => c.base * (n - 1) + (c.step * (n - 1) * (n - 2)) / 2;

export type LevelView = {
  level: number; tierIndex: number; tier: string; roman: string; label: string;
  floor: number; next: number | null;   // 이 레벨 시작 누적 점수 · 다음 레벨 시작 누적 점수(최고 레벨이면 null)
  progress: number;                      // 0~1(최고 레벨이면 1)
  max: boolean;
};

/** 레벨 → 티어·단계. 티어 이름이 TIERS 에 없는 티어 수(설정을 늘린 경우)면 '티어 N'. 단계는 티어 안에서 IV(첫 레벨)→I(마지막) */
export function tierOf(level: number, c: ExpConfig = EXP_CONFIG): { tierIndex: number; tier: string; roman: string; label: string } {
  const lv = Math.min(Math.max(Math.floor(level) || 1, 1), maxLevel(c));
  const tierIndex = Math.floor((lv - 1) / c.steps);
  const pos = (lv - 1) % c.steps;                       // 0 = 첫 레벨
  const roman = ROMAN[c.steps - 1 - pos] ?? String(c.steps - pos);
  const tier = TIERS[tierIndex] ?? `티어 ${tierIndex + 1}`;
  return { tierIndex, tier, roman, label: `${tier} ${roman}` };
}

/** 누적 점수 → 레벨 정보. 최고 레벨 이후에도 점수는 쌓이지만 레벨은 오르지 않는다 */
export function levelInfo(total: number, c: ExpConfig = EXP_CONFIG): LevelView {
  const t = Math.max(Math.floor(total) || 0, 0);
  const top = maxLevel(c);
  let lv = 1, floor = 0, need = c.base;
  while (lv < top && t >= floor + need) { floor += need; lv++; need = needFor(lv, c); }
  const max = lv >= top;
  const next = max ? null : floor + need;
  return { level: lv, ...tierOf(lv, c), floor, next, progress: max ? 1 : (t - floor) / (next! - floor), max };
}

// ───────── 한국 날짜와 출석 규칙의 참조 구현 ─────────
// 서버는 (시각 at time zone 'Asia/Seoul')::date 로 판단한다. 한국은 일광절약시간이 없어 UTC+9 고정으로 같은 결과.
const KST_MS = 9 * 3600_000;
const DAY_MS = 86_400_000;
export const kstDay = (at: Date | number | string): string => new Date(new Date(at).getTime() + KST_MS).toISOString().slice(0, 10);
const dayNum = (d: string) => Math.floor(Date.parse(d + 'T00:00:00Z') / DAY_MS);

/** 서버의 exp_totals 한 행(사용자 한 명)의 출석 관련 상태 */
export type CheckinState = { total: number; streak: number; lastCheckin: string | null };
export const EMPTY_CHECKIN: CheckinState = { total: 0, streak: 0, lastCheckin: null };

/** 출석 한 번(참조 구현). at 은 서버 시계다 — 클라이언트 시각은 어디에도 쓰이지 않는다(공개 함수에는 시각 인자가 없다) */
export function checkinAt(s: CheckinState, at: Date | number | string, c: ExpConfig = EXP_CONFIG): { state: CheckinState; already: boolean; granted: number; bonus: number } {
  const d = kstDay(at);
  if (s.lastCheckin !== null && s.lastCheckin >= d) return { state: s, already: true, granted: 0, bonus: 0 };
  const streak = s.lastCheckin !== null && dayNum(s.lastCheckin) === dayNum(d) - 1 ? s.streak + 1 : 1;
  const base = EXP_KINDS.checkin.points;
  const bonus = streak % c.streakEvery === 0 ? EXP_KINDS.streak_bonus.points : 0;
  return { state: { total: s.total + base + bonus, streak, lastCheckin: d }, already: false, granted: base + bonus, bonus };
}
/** 화면에 보일 연속일: 어제까지 이어지지 않았으면 0 */
export const shownStreak = (s: CheckinState, at: Date | number | string): number =>
  s.lastCheckin !== null && dayNum(s.lastCheckin) >= dayNum(kstDay(at)) - 1 ? s.streak : 0;
export const checkedToday = (s: CheckinState, at: Date | number | string): boolean => s.lastCheckin === kstDay(at);

// ───────── 서버 응답 해석(exp_me·exp_checkin·member_levels) ─────────
export type ExpEntry = { day: string; kind: string; points: number; at: string };
export type ExpMe = {
  total: number; level: number; floor: number; next: number | null; streak: number;
  checkedToday: boolean; today: string; recent: ExpEntry[];
  quota?: Record<string, { used: number; cap: number }>;   // 0008 이후 서버만 보냄: 없어도 화면은 그대로
  already?: boolean; granted?: number; bonus?: number;
};
const isInt = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v);
const isDay = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);

export function parseExpMe(data: unknown): ExpMe | null {
  if (!data || typeof data !== 'object') return null;
  const o = data as Record<string, unknown>;
  if (!isInt(o.total) || !isInt(o.level) || !isInt(o.floor) || !isInt(o.streak) || !isDay(o.today)) return null;
  if (!(o.next === null || isInt(o.next))) return null;
  const recent: ExpEntry[] = [];
  for (const r of Array.isArray(o.recent) ? o.recent : []) {
    const e = r as Record<string, unknown>;
    if (isDay(e?.day) && typeof e.kind === 'string' && isInt(e.points) && typeof e.at === 'string') recent.push({ day: e.day, kind: e.kind, points: e.points, at: e.at });
  }
  const out: ExpMe = { total: o.total, level: o.level, floor: o.floor, next: o.next as number | null, streak: o.streak, checkedToday: o.checked_today === true, today: o.today, recent };
  if (o.quota && typeof o.quota === 'object' && !Array.isArray(o.quota)) {
    const q: Record<string, { used: number; cap: number }> = {};
    for (const [k, v] of Object.entries(o.quota as Record<string, unknown>)) {
      const e = v as Record<string, unknown>;
      if (isInt(e?.used) && isInt(e?.cap) && e.cap > 0) q[k] = { used: e.used, cap: e.cap };
    }
    if (Object.keys(q).length) out.quota = q;
  }
  if (typeof o.already === 'boolean') out.already = o.already;
  if (isInt(o.granted)) out.granted = o.granted;
  if (isInt(o.bonus)) out.bonus = o.bonus;
  return out;
}

/** 공개 조회 응답 → 사용자 id → 레벨. 레벨 외의 필드(점수 등)가 섞여 와도 버린다 */
export function parseLevels(data: unknown): Map<string, number> {
  const m = new Map<string, number>();
  for (const r of Array.isArray(data) ? data : []) {
    const o = r as Record<string, unknown>;
    if (typeof o?.user_id === 'string' && isInt(o.level) && o.level >= 1 && o.level <= 1000) m.set(o.user_id, o.level);
  }
  return m;
}

/** 서버 오류 → 화면 분기. notReady: 0007 이 아직 적용되지 않음(함수 없음) */
export type ExpFail = 'notReady' | 'notAllowed' | 'signedOut' | 'network';
export function expFailOf(e: { status?: number; code?: string; message?: string }): ExpFail {
  const s = e.status ?? 0, code = e.code ?? '', msg = e.message ?? '';
  if (code === 'PGRST202' || code === '42883' || s === 404) return 'notReady';
  if (code === 'PT401' || s === 401 || msg.includes('not_signed_in')) return 'signedOut';
  if (code === 'PT403' || s === 403 || msg.includes('not_allowed')) return 'notAllowed';
  return 'network';
}
export class ExpError extends Error {
  kind: ExpFail;
  constructor(kind: ExpFail) { super(kind); this.kind = kind; }
}
export const EXP_NOT_READY = '활동 기록은 준비 중입니다.';
