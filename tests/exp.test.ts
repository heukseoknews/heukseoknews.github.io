import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  EMPTY_CHECKIN, EXP_CONFIG, EXP_KINDS, TIERS, type CheckinState, checkedToday, checkinAt, expFailOf, floorOf, kstDay, levelInfo, maxLevel, needFor,
  parseExpMe, parseLevels, shownStreak, tierOf,
} from '../lib/exp.ts';
import { ME_ACTIVITY, ME_MENU, meMenu } from '../lib/me.ts';
import { LOGIN_NOTE } from '../lib/feedback.ts';

// ---------- 레벨: 설정과 경계값 ----------
assert.equal(maxLevel(), 40);
assert.equal(TIERS.length, EXP_CONFIG.tiers);
assert.equal(EXP_CONFIG.tiers * EXP_CONFIG.steps, 40);
assert.deepEqual([...TIERS], ['아이언', '브론즈', '실버', '골드', '플래티넘', '에메랄드', '다이아몬드', '마스터', '그랜드마스터', '챌린저']);
assert.equal(needFor(1), 8);       // 1 → 2
assert.equal(needFor(2), 11);
assert.equal(needFor(39), 8 + 3 * 38);
// 티어 시작 레벨의 누적 점수(사양): 브론즈 50 · 실버 148 · 골드 294 · 플래티넘 488 · 에메랄드 730 · 다이아몬드 1,020 · 마스터 1,358 · 그랜드마스터 1,744 · 챌린저 2,178 · 최고 2,535
const STARTS: [number, number][] = [[1, 0], [5, 50], [9, 148], [13, 294], [17, 488], [21, 730], [25, 1020], [29, 1358], [33, 1744], [37, 2178], [40, 2535]];
for (const [lv, pts] of STARTS) {
  assert.equal(floorOf(lv), pts, `floorOf(${lv})`);
  assert.equal(levelInfo(pts).level, lv, `${pts}점 → Lv${lv}`);
  if (pts > 0) assert.equal(levelInfo(pts - 1).level, lv - 1, `${pts - 1}점 → Lv${lv - 1}`);
}
// 누적 = 필요 점수의 합
let acc = 0; for (let n = 1; n < 40; n++) { assert.equal(floorOf(n), acc); acc += needFor(n); } assert.equal(floorOf(40), acc);
assert.equal(levelInfo(0).level, 1); assert.equal(levelInfo(7).level, 1); assert.equal(levelInfo(8).level, 2);
// 최고 레벨 이후: 점수가 쌓여도 레벨 그대로, 다음 단계 없음, 진행 막대 가득
const top = levelInfo(1_000_000);
assert.equal(top.level, 40); assert.equal(top.next, null); assert.equal(top.progress, 1); assert.equal(top.max, true); assert.equal(top.label, '챌린저 I');
// 진행률
assert.equal(levelInfo(0).progress, 0); assert.equal(levelInfo(4).progress, 0.5); assert.deepEqual([levelInfo(8).floor, levelInfo(8).next], [8, 19]);
// 음수·소수·NaN 은 0점
assert.equal(levelInfo(-5).level, 1); assert.equal(levelInfo(NaN).level, 1);

// ---------- 티어·단계 표시(로마 숫자 IV → I) ----------
const L = (lv: number) => tierOf(lv).label;
assert.equal(L(1), '아이언 IV'); assert.equal(L(2), '아이언 III'); assert.equal(L(3), '아이언 II'); assert.equal(L(4), '아이언 I');
assert.equal(L(5), '브론즈 IV'); assert.equal(L(8), '브론즈 I'); assert.equal(L(9), '실버 IV');
assert.equal(L(16), '골드 I'); assert.equal(L(36), '그랜드마스터 I'); assert.equal(L(37), '챌린저 IV'); assert.equal(L(40), '챌린저 I');
assert.equal(L(41), '챌린저 I'); assert.equal(L(0), '아이언 IV');                        // 범위 밖은 끝으로
assert.deepEqual([tierOf(8).tierIndex, tierOf(8).roman, tierOf(9).tierIndex, tierOf(9).roman], [1, 'I', 2, 'IV']);   // I 다음은 다음 티어의 IV
// 레벨 1~40 전부: 티어는 4레벨마다 바뀌고 단계는 IV, III, II, I 순서
const romans = ['IV', 'III', 'II', 'I'];
for (let lv = 1; lv <= 40; lv++) { const t = tierOf(lv); assert.equal(t.tierIndex, Math.floor((lv - 1) / 4)); assert.equal(t.roman, romans[(lv - 1) % 4]); assert.equal(t.tier, TIERS[t.tierIndex]); }

// ---------- 설정 한 곳으로 바꿀 수 있다 ----------
const small = { base: 10, step: 0, tiers: 2, steps: 2, streakEvery: 3 };
assert.equal(maxLevel(small), 4);
assert.equal(levelInfo(29, small).level, 3); assert.equal(levelInfo(30, small).level, 4); assert.equal(levelInfo(999, small).level, 4);
assert.equal(tierOf(3, small).label, '브론즈 II');   // 단계 수 2: 첫 레벨 II, 마지막 I

// ---------- 서버 설정(SQL 시드)과 이 파일의 설정이 같다 ----------
const sql = readFileSync(new URL('../supabase/migrations/0007_exp.sql', import.meta.url), 'utf8');
const seed = (key: string) => Number(new RegExp(`\\('${key}', (\\d+)\\)`).exec(sql)?.[1]);
assert.equal(seed('level_base'), EXP_CONFIG.base); assert.equal(seed('level_step'), EXP_CONFIG.step);
// 서버는 ranks × tiers(= 최고 레벨)만 쓴다. 화면의 티어 수 × 단계 수와 곱이 같아야 한다(서버 시드 8×5 는 예전 직급 값, 곱 40)
assert.equal(seed('ranks') * seed('tiers'), maxLevel()); assert.equal(seed('streak_every'), EXP_CONFIG.streakEvery);
assert.ok(/maxlv int := private\.exp_setting\('ranks'\) \* private\.exp_setting\('tiers'\)/.test(sql), '서버에서 ranks·tiers 는 최고 레벨 계산에만 쓰임');
assert.equal((sql.match(/exp_setting\('(ranks|tiers)'\)/g) ?? []).length, 2);
for (const kind of ['checkin', 'streak_bonus']) {   // 0007 의 종류
  const k = EXP_KINDS[kind];
  const m = new RegExp(`\\('${kind}', (\\d+), (\\d+)\\)`).exec(sql);
  assert.ok(m, `${kind} 시드`); assert.deepEqual([Number(m![1]), Number(m![2])], [k.points, k.dailyCap], kind);
}
const sql8 = readFileSync(new URL('../supabase/migrations/0008_exp_click_share.sql', import.meta.url), 'utf8');
for (const kind of ['click', 'share']) {   // 0008 의 종류
  const k = EXP_KINDS[kind];
  const m = new RegExp(`\\('${kind}', (\\d+), (\\d+), (true|false)\\)`).exec(sql8);
  assert.ok(m, `${kind} 시드(0008)`); assert.deepEqual([Number(m![1]), Number(m![2])], [k.points, k.dailyCap], kind);
}
assert.deepEqual(Object.keys(EXP_KINDS).sort(), ['checkin', 'click', 'share', 'streak_bonus']);

// ---------- SQL 구조(정적 검사) ----------
assert.ok(sql.includes("at time zone 'Asia/Seoul'"), '한국 날짜로 판단');
const definers = (sql.match(/security definer/g) ?? []).length;
assert.equal((sql.match(/security definer set search_path = ''/g) ?? []).length, definers, '모든 security definer 는 search_path 고정');
assert.equal(definers, 6);   // exp_grant·exp_state·exp_checkin_at·exp_checkin·exp_me·member_levels
assert.ok(!/\bexecute\s+['"a-z]/i.test(sql.replace(/execute format\([^;]*;/g, '').replace(/execute function/g, '').replace(/grant execute|revoke execute/g, '')), '입력을 이어 붙이는 동적 SQL 없음');
assert.match(sql, /create or replace function public\.exp_checkin\(\) returns jsonb/, '공개 출석 함수는 인자 없음');
assert.match(sql, /private\.exp_checkin_at\(uid, now\(\)\)/, '서버 now() 로만 부름');
assert.ok(!/grant (select, )?(insert|update|delete)[^;]*(exp_totals|exp_daily|exp_ledger)[^;]*to authenticated/i.test(sql), '사용자는 표에 쓸 수 없음');
assert.match(sql, /grant select on table public\.exp_totals, public\.exp_daily, public\.exp_ledger to authenticated/);
assert.match(sql, /grant execute on function public\.exp_checkin\(\), public\.exp_me\(\), public\.member_levels\(uuid\[\]\) to authenticated/);
assert.ok(!/grant execute[^;]*private\./i.test(sql), 'private 함수는 아무에게도 실행 권한 없음');
assert.match(sql, /returns table \(user_id uuid, level int\)/, '공개 조회는 (user_id, level) 만');
assert.ok(!/exp_totals[^;]*to anon/i.test(sql));
assert.equal((sql.match(/enable row level security/g) ?? []).length, 5);   // 설정 2 + 사용자 3
assert.ok(!/select \* from public\.exp_(totals|daily|ledger) where user_id <>/.test(sql));
// 0007 은 EXP 를 순위·점수에 쓰지 않는다: 화면의 점수·순위 코드가 exp 를 가져오지 않는다
for (const f of ['../lib/rank.ts', '../lib/stars.ts', '../lib/llmScore.ts', '../lib/feedback.ts', '../lib/label.ts']) {
  assert.ok(!/from '\.\/exp|expBackend|levelInfo/.test(readFileSync(new URL(f, import.meta.url), 'utf8')), `${f} 는 EXP 를 쓰지 않음`);
}

// ---------- 한국 날짜 경계(23:59 / 00:00) ----------
assert.equal(kstDay('2030-01-01T14:59:59Z'), '2030-01-01');   // 한국 23:59:59
assert.equal(kstDay('2030-01-01T15:00:00Z'), '2030-01-02');   // 한국 00:00:00
assert.equal(kstDay('2030-01-01T23:59:00+09:00'), '2030-01-01');
assert.equal(kstDay('2030-01-02T00:00:00+09:00'), '2030-01-02');
assert.equal(kstDay('2030-12-31T15:00:00Z'), '2031-01-01');   // 해 넘김
assert.equal(kstDay('2028-02-28T15:00:00Z'), '2028-02-29');   // 윤일
assert.equal(kstDay('2028-02-29T15:00:00Z'), '2028-03-01');

// ---------- 출석: 하루 1회·초기화·연속·보너스·끊김 ----------
const at = (day: number, hhmm = '12:00') => `${new Date(Date.UTC(2030, 0, 1 + day)).toISOString().slice(0, 10)}T${hhmm}:00+09:00`;
let s: CheckinState = EMPTY_CHECKIN;
let r = checkinAt(s, at(0, '23:59')); s = r.state;
assert.deepEqual([r.already, r.granted, s.streak, s.total], [false, 10, 1, 10]);
r = checkinAt(s, at(0, '23:59')); assert.deepEqual([r.already, r.granted, r.state.total], [true, 0, 10]);          // 같은 날 두 번째
r = checkinAt(s, '2030-01-01T14:59:59Z'); assert.equal(r.already, true);                                          // UTC 로도 같은 날
r = checkinAt(s, at(1, '00:00')); s = r.state;                                                                    // 한국 자정 → 새 날
assert.deepEqual([r.already, r.granted, s.streak, s.total], [false, 10, 2, 20]);
assert.equal(checkedToday(s, at(1, '23:59')), true); assert.equal(checkedToday(s, at(2, '00:00')), false);
assert.equal(shownStreak(s, at(2, '23:59')), 2); assert.equal(shownStreak(s, at(3, '00:00')), 0);                  // 하루 빠지면 0
// 7일째 +20, 그날 합계 +30
for (let d = 2; d <= 5; d++) { r = checkinAt(s, at(d)); s = r.state; assert.deepEqual([r.granted, r.bonus, s.streak], [10, 0, d + 1]); }
r = checkinAt(s, at(6)); s = r.state;
assert.deepEqual([s.streak, r.granted, r.bonus, s.total], [7, 30, 20, 90]);
r = checkinAt(s, at(7)); s = r.state; assert.deepEqual([s.streak, r.granted], [8, 10]);
// 끊김: 하루(8일차)를 빠지면 연속 1 부터
r = checkinAt(s, at(9)); s = r.state; assert.deepEqual([s.streak, r.granted, r.bonus], [1, 10, 0]);
// 14일째에도 +30, 21일째에도 +30
for (let d = 10; d <= 21; d++) { r = checkinAt(s, at(d)); s = r.state; assert.equal(r.granted, s.streak % 7 === 0 ? 30 : 10, `연속 ${s.streak}`); }
assert.equal(s.streak, 13);
r = checkinAt(s, at(22)); s = r.state; assert.deepEqual([s.streak, r.granted], [14, 30]);
assert.equal(s.total, 110 + 13 * 10 + 2 * 20);
// 시계가 뒤로 가도(서버 시계 이상) 점수가 늘지 않는다
r = checkinAt(s, at(5)); assert.deepEqual([r.already, r.granted, r.state], [true, 0, s]);
// 클라이언트 시각 조작 무효: 공개 함수에는 시각·점수 인자가 없고, 화면 코드는 서버 함수에 값을 보내지 않는다
const be = readFileSync(new URL('../lib/expBackend.ts', import.meta.url), 'utf8');
assert.ok(/rpc\(fn\)/.test(be) && !/rpc\([^)]*,/.test(be), 'exp_me·exp_checkin 은 인자 없이 부른다');
assert.ok(!/Date\.now|new Date/.test(be), '백엔드는 클라이언트 시각을 쓰지 않는다');
const panel = readFileSync(new URL('../components/ActivityPanel.tsx', import.meta.url), 'utf8');
assert.ok(!/Date\.now|new Date|localStorage/.test(panel), '활동 화면은 클라이언트 시각·저장소를 쓰지 않는다');

// ---------- 서버 응답 해석 ----------
const me = parseExpMe({ total: 90, level: 9, floor: 59, next: 70, streak: 7, checked_today: true, today: '2030-01-07', already: false, granted: 30, bonus: 20,
  recent: [{ day: '2030-01-07', kind: 'streak_bonus', points: 20, at: '2030-01-07T03:00:00Z' }, { day: 'x', kind: 'checkin', points: 10, at: 'z' }, 7] });
assert.ok(me); assert.deepEqual([me!.total, me!.checkedToday, me!.granted, me!.bonus, me!.recent.length], [90, true, 30, 20, 1]);   // 모양이 틀린 내역은 버림
assert.equal(parseExpMe({ total: '90' }), null); assert.equal(parseExpMe(null), null);
assert.equal(parseExpMe({ total: 0, level: 1, floor: 0, next: null, streak: 0, today: '2030-01-01' })!.next, null);
// 공개 조회: 레벨 외 필드(점수 등)가 섞여 와도 결과에는 레벨만
const lv = parseLevels([{ user_id: 'u1', level: 12, total: 999, streak: 5 }, { user_id: 'u2', level: 0 }, { user_id: 7, level: 3 }, { level: 4 }, null]);
assert.deepEqual([...lv.entries()], [['u1', 12]]);
assert.deepEqual(parseLevels('x'), new Map());
// 오류 분류
assert.equal(expFailOf({ status: 404, code: 'PGRST202' }), 'notReady'); assert.equal(expFailOf({ code: '42883' }), 'notReady');
assert.equal(expFailOf({ status: 403, message: 'not_allowed' }), 'notAllowed'); assert.equal(expFailOf({ code: 'PT401' }), 'signedOut');
assert.equal(expFailOf({ status: 500 }), 'network');

// ---------- 메뉴·로그인 문구 ----------
assert.deepEqual(ME_MENU.map(m => m.href), ['/me/', '/me/data/']);                       // 로그인 꺼진 빌드의 마이페이지는 그대로
assert.deepEqual(meMenu(false).map(m => m.href), ['/me/', '/me/data/']);
assert.deepEqual(meMenu(true).map(m => m.href), ['/me/', '/me/data/', '/me/activity/', '/me/account/']);
assert.equal(ME_ACTIVITY.label, '활동');
assert.ok(LOGIN_NOTE.includes('활동 점수도 계정에 저장돼요') && LOGIN_NOTE.endsWith('읽은 기사 기록은 중복 적립 방지를 위해 며칠만 보관돼요'));

console.log('exp.test.ts 통과');
