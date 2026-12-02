import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { CLICK_ID_RE, type ClickDeps, createClickReporter } from '../lib/expClick.ts';
import { QUOTA_LABEL, QUOTA_ORDER, kindLabel, parseExpMe } from '../lib/exp.ts';

const read = (p: string) => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const flush = () => new Promise(r => setTimeout(r, 5));

// ---------- 클릭 전송: 기사 id 하나뿐·같은 탭 같은 기사는 한 번·실패는 조용히 ----------
type Call = { url: string; init: RequestInit };
function rig(over: Partial<ClickDeps> = {}) {
  const calls: Call[] = [];
  let day = '2030-01-01';
  const deps: ClickDeps = {
    enabled: () => true, token: () => 'tok-1', refresh: async () => 'tok-2',
    fetch: async (url, init) => { calls.push({ url, init }); return { ok: true }; },
    url: 'https://x.example.co', key: 'sb_publishable_test', today: () => day, ...over,
  };
  return { click: createClickReporter(deps), calls, setDay: (d: string) => { day = d; } };
}

{
  const { click, calls } = rig();
  const ret = click('art-1');
  assert.equal(ret, undefined, '바로 돌아온다(링크 이동을 기다리게 하지 않음)');
  await flush();
  assert.equal(calls.length, 1);
  const { url, init } = calls[0];
  assert.equal(url, 'https://x.example.co/rest/v1/rpc/exp_click');
  assert.equal(init.method, 'POST'); assert.equal(init.keepalive, true); assert.equal(init.credentials, 'omit');
  const h = init.headers as Record<string, string>;
  assert.equal(h.apikey, 'sb_publishable_test'); assert.equal(h.Authorization, 'Bearer tok-1');
  assert.deepEqual(JSON.parse(String(init.body)), { p_article_id: 'art-1' }, '점수·날짜·시각은 보내지 않는다(기사 id 하나)');
  // 같은 탭에서 같은 기사는 다시 보내지 않는다
  click('art-1'); click('art-1'); await flush();
  assert.equal(calls.length, 1);
  click('art-2'); await flush();
  assert.equal(calls.length, 2);
}
{ // 날짜가 바뀌면(탭을 열어 둔 채 자정이 지나면) 같은 기사도 다시 보낸다(점수는 서버가 정한다)
  const { click, calls, setDay } = rig();
  click('art-1'); await flush(); setDay('2030-01-02'); click('art-1'); await flush();
  assert.equal(calls.length, 2);
}
{ // 잘못된 id·로그인 아님 → 보내지 않는다
  const a = rig(); for (const bad of ['', '../x', 'a b', 'x'.repeat(65), 'a/b', '한글']) a.click(bad as string); await flush(); assert.equal(a.calls.length, 0);
  const b = rig({ enabled: () => false }); b.click('art-1'); await flush(); assert.equal(b.calls.length, 0);
  assert.ok(CLICK_ID_RE.test('a1.b:c_d-9') && CLICK_ID_RE.test('x'.repeat(64)));
}
{ // 토큰: 저장된 것이 없으면 갱신을 시도하고(링크는 기다리지 않음), 갱신도 안 되면 조용히 포기
  const r = rig({ token: () => null, refresh: async () => 'fresh' }); r.click('art-1'); await flush();
  assert.equal((r.calls[0].init.headers as Record<string, string>).Authorization, 'Bearer fresh');
  const n = rig({ token: () => null, refresh: async () => null }); n.click('art-1'); await flush(); assert.equal(n.calls.length, 0);
  let release: (v: string) => void = () => {};
  const slow = rig({ token: () => null, refresh: () => new Promise<string>(r => { release = r; }) });
  const t0 = Date.now(); slow.click('art-1'); assert.ok(Date.now() - t0 < 20, '갱신이 오래 걸려도 클릭 핸들러는 즉시 돌아온다'); release('late'); await flush(); assert.equal(slow.calls.length, 1);
}
{ // 실패는 삼키고(던지지 않음) 다음 클릭에서 다시 시도한다
  let fail = true; const calls: string[] = [];
  const f = rig({ fetch: async (_u, init) => { calls.push(String(init.body)); if (fail) throw new Error('offline'); return { ok: true }; } });
  assert.doesNotThrow(() => f.click('art-1')); await flush();
  fail = false; f.click('art-1'); await flush();
  assert.equal(calls.length, 2, '실패한 전송은 같은 탭에서 다시 시도할 수 있다');
  const st = rig({ fetch: async () => ({ ok: false }) }); assert.doesNotThrow(() => st.click('art-1')); await flush();
  const boom = rig({ enabled: () => { throw new Error('x'); } }); assert.doesNotThrow(() => boom.click('art-1'));
}

// ---------- 링크마다 연결돼 있고, 이동을 막지 않는다 ----------
const card = read('components/ArticleCard.tsx'), me = read('app/me/page.tsx'), chat = read('components/ChatRoom.tsx');
assert.equal((card.match(/reportClick\(a\.id\)/g) ?? []).length, 2, '카드 제목: 클릭·가운데 버튼');
assert.equal((card.match(/reportClick\(o\.id\)/g) ?? []).length, 2, '같은 사건 묶음 목록: 클릭·가운데 버튼');
assert.equal((me.match(/reportClick\(b\.id\)/g) ?? []).length, 2, '내 북마크');
assert.equal((chat.match(/reportClick\(a\.id\)/g) ?? []).length, 2, '채팅 기사 칩');
for (const src of [card, me, chat, read('lib/expClick.ts')]) assert.ok(!/preventDefault|stopPropagation/.test(src.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '')) || src === chat, '링크 이동을 막지 않음');
assert.ok(!/preventDefault/.test(read('lib/expClick.ts').replace(/\/\*[\s\S]*?\*\//g, '')), 'expClick 에는 preventDefault 가 없다');
// 라벨링(원문 보기)·일정 링크는 점수 없음
assert.ok(!read('components/LabelTool.tsx').includes('reportClick') && !read('app/calendar/page.tsx').includes('reportClick'));
// 점수·날짜를 보내지 않는다: 요청 본문에 기사 id 외 값이 없다
assert.ok(/JSON\.stringify\(\{ p_article_id: id \}\)/.test(read('lib/expClick.ts')));

// ---------- 활동 화면: quota 가 있으면 한도 줄, 없어도 깨지지 않는다 ----------
const base = { total: 5, level: 1, floor: 0, next: 8, streak: 1, checked_today: true, today: '2030-01-01', recent: [] };
const withQ = parseExpMe({ ...base, quota: { click: { used: 10, cap: 10 }, share: { used: 3, cap: 9 }, bad: { used: 'x' }, zero: { used: 1, cap: 0 } } });
assert.deepEqual(withQ!.quota, { click: { used: 10, cap: 10 }, share: { used: 3, cap: 9 } });
assert.equal(parseExpMe(base)!.quota, undefined);                       // 0008 적용 전 서버: quota 키 없음
assert.equal(parseExpMe({ ...base, quota: 'x' })!.quota, undefined);
assert.equal(parseExpMe({ ...base, quota: [] })!.quota, undefined);
assert.equal(QUOTA_LABEL.click, '오늘 클릭 점수'); assert.deepEqual([...QUOTA_ORDER], ['click', 'share']);
assert.equal(kindLabel('click'), '기사 읽기'); assert.equal(kindLabel('share'), '채팅 공유'); assert.equal(kindLabel('checkin'), '출석');
const panel = read('components/ActivityPanel.tsx');
assert.ok(panel.includes('me.quota &&') && panel.includes('QUOTA_LABEL[k]} {q.used}/{q.cap}'), '한도 줄: 오늘 클릭 점수 10/10');

// ---------- SQL 정적 검사(0008) ----------
const sql4 = read('supabase/migrations/0004_chat_reads.sql'), sql3 = read('supabase/migrations/0003_chat.sql'), sql7 = read('supabase/migrations/0007_exp.sql'), sql8 = read('supabase/migrations/0008_exp_click_share.sql');
const pre = read('supabase/checks/0008_precheck.sql'), chk = read('supabase/checks/0008_exp_click_share_check.sql');
const fn = (src: string, sig: string) => { const i = src.indexOf(sig); assert.ok(i >= 0, sig); const a = src.indexOf('$$', i) + 2; const b = src.indexOf('$$', a); return src.slice(a, b); };
const md5 = (t: string) => createHash('md5').update(t.replace(/\r\n/g, '\n')).digest('hex');   // CRLF → LF 정규화 뒤 비교
const CS = 'create or replace function public.chat_send(', EG = 'create or replace function private.exp_grant(', ES = 'create or replace function private.exp_state(';
// 점검·검증 SQL 에 박힌 md5 는 저장소 파일 본문에서 계산한 값과 같다(마이그레이션을 고치면 이 테스트가 깨져 SQL 을 다시 만들게 한다)
assert.ok(pre.includes(md5(fn(sql4, CS))), 'precheck: chat_send 0004 md5');
assert.ok(pre.includes(md5(fn(sql7, EG))) && pre.includes(md5(fn(sql7, ES))), 'precheck: exp_grant·exp_state 0007 md5');
assert.ok(pre.includes(md5(fn(sql8, CS))) && pre.includes(md5(fn(sql8, EG))) && pre.includes(md5(fn(sql8, ES))), 'precheck: 0008 md5');
assert.ok(chk.includes(md5(fn(sql8, CS))), 'check: chat_send 0008 md5');
assert.equal(md5('a\r\nb'), md5('a\nb'), 'CRLF 정규화');
assert.ok(pre.includes("replace(prosrc, chr(13), '')") && chk.includes('chr(13)'), 'SQL 쪽 비교도 줄바꿈을 정규화');
// chat_send: 0004 본문 그대로 + 공유 적립 블록 하나(그 밖의 줄은 한 줄도 다르지 않다)
const b4 = fn(sql4, CS).split('\n'), b8 = fn(sql8, CS).split('\n');
const added = b8.filter(l => !b4.includes(l));
assert.deepEqual(b4.filter(l => !b8.includes(l)), [], '0004 의 줄이 하나도 빠지지 않음');
assert.ok(added.every(l => /exp_grant_ref|if a is not null then|begin$|exception when others then|null;|end if;|공유 점수/.test(l.trim()) || l.trim() === '' || /^\s*end;$/.test(l)), `추가된 줄은 공유 블록뿐: ${added.join(' | ')}`);
assert.equal(b8.length - b4.length, 8);
assert.match(fn(sql8, CS), /perform private\.exp_grant_ref\(uid, 'share', a ->> 'id', now\(\)\);\s*exception when others then\s*null;/, '점수 오류는 삼킨다');
const body8 = sql8.split('commit;')[0].replace(/^\s*--.*$/gm, '');
assert.ok(!/drop function/i.test(body8), '함수는 drop 후 재생성하지 않는다(create or replace 만)');
assert.deepEqual(body8.match(/drop table[^;]*;/gi), ['drop table public.exp_refs;'], 'drop table 은 Realtime 발행에서 빼는 한 줄뿐');
assert.match(sql8, /create or replace function public\.chat_send\(p_body text, p_article jsonb default null\) returns jsonb\s+language plpgsql security definer set search_path = '' as \$\$/);
assert.match(sql8, /revoke all on function public\.chat_send\(text, jsonb\) from public, anon, authenticated;\s*grant execute on function public\.chat_send\(text, jsonb\) to authenticated;/);
assert.match(sql8, /alter table private\.exp_kinds add column if not exists ledger_merge boolean not null default false;/, '열 추가는 멱등');
// 기사 id 형식: chat_send(chat_article_ok)·exp_grant_ref·exp_refs 가 모두 같다 — 다르면 채팅은 되는데 점수만 조용히 안 들어간다
const ID_RE = '^[A-Za-z0-9_.:-]{1,64}$';
assert.ok(sql3.includes(`(a ->> 'id') !~ '${ID_RE}'`), 'chat_article_ok 의 id 형식');
assert.ok(sql8.includes(`p_ref !~ '${ID_RE}'`) && sql8.includes(`article_id ~ '${ID_RE}'`), 'exp_grant_ref·exp_refs 의 id 형식');
assert.equal(CLICK_ID_RE.source, new RegExp(ID_RE).source, '클라이언트 검사도 같다');
assert.ok(!/chat_article_ok/.test(fn(sql4, 'create or replace function public.chat_send(').replace(/private\.chat_article_ok\(a\)/, '')), '0004 chat_send 는 chat_article_ok 만 쓴다');
// 3일 정리·하루 한도·권한
assert.match(sql8, /delete from public\.exp_refs r where r\.user_id = p_uid and r\.day < d - 2;/);
assert.match(sql8, /revoke all on table public\.exp_refs from public, anon, authenticated, service_role;\s*grant select on table public\.exp_refs to authenticated;/, 'service_role 권한 없음');
assert.ok(!/grant[^;]*public\.exp_refs[^;]*(service_role|anon)/i.test(sql8.replace(/revoke all on table public\.exp_refs[^;]*;/, '')));
assert.match(sql8, /grant execute on function public\.exp_click\(text\) to authenticated;/);
assert.ok(!/grant execute[^;]*private\./i.test(sql8), 'private 함수에 실행 권한 없음');
const definers = (sql8.match(/security definer/g) ?? []).length;
assert.equal((sql8.match(/security definer set search_path = ''/g) ?? []).length, definers, '모든 security definer 는 search_path 고정');
assert.equal(definers, 6);   // exp_grant·exp_grant_ref·exp_click_at·exp_state·exp_click·chat_send
assert.ok(!/\bexecute\s+(format|')/i.test(sql8.replace(/grant execute|revoke execute/gi, '')), '동적 SQL 없음');
assert.ok(sql8.includes("'click', 1, 10, true") && sql8.includes("'share', 3, 9, false"));
// 관리자 내보내기는 exp_refs 를 읽지 않는다(종류·날짜별 합계 exp_daily 만)
const adminExp = read('scripts/admin/exp.mjs');
assert.ok(!adminExp.includes('exp_refs') && adminExp.includes("'exp_daily'"), '내보내기는 exp_refs 를 읽지 않음');
assert.ok(!/article_id|article/.test(adminExp.replace(/\/\/.*$/gm, '')), '내보내기에 기사 id 가 없다');
// EXP 는 순위·점수 계산과 분리
for (const f of ['lib/rank.ts', 'lib/stars.ts', 'lib/llmScore.ts', 'lib/label.ts', 'lib/feedback.ts']) assert.ok(!/expClick|from '\.\/exp/.test(read(f)), `${f} 는 EXP 를 쓰지 않음`);

console.log('exp-click.test.ts 통과');
