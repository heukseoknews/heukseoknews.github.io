#!/usr/bin/env node
// 활동 점수(EXP) 통계·가명 내보내기(관리자 맥에서만, 읽기만). 사양·주의: docs/gamification.md.
//
//   node scripts/admin/exp.mjs stats                    사용자 수, 점수 구간별 사람 수, 오늘까지 적립 합계
//   node scripts/admin/exp.mjs export [--out <폴더>]    사용자별 {user: "u1", total, streak, last_checkin} 와 하루 합산 {user, day, kind, points, n}
//
// 설정은 users.mjs 와 같다: 프로젝트 URL = SUPABASE_URL(또는 --url), 비밀 키 = ~/.heukseok/supabase.env.
// 내보내기 기본 폴더 = ~/.heukseok/exp-export/(저장소 밖, 저장소 안은 거절). 사용자는 실행마다 u1, u2 … 로 바꾸고
// 아이디·표시 이름·user_id 는 파일과 화면 어디에도 쓰지 않는다. 내보낸 파일은 저장소·채팅·공개 이슈에 올리지 않는다.
import { chmodSync, mkdirSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { DEFAULT_DIR, insideRepo, loadSecretKey, makeApi, makeOut, makeRedactor, resolveUrl } from './lib.mjs';

export const DEFAULT_OUT = join(DEFAULT_DIR, 'exp-export');
const PAGE = 1000;
const USAGE = '사용법: node scripts/admin/exp.mjs <stats|export> [--out <폴더>] [--url <프로젝트 URL>]';

export function parseArgs(argv) {
  const a = { cmd: argv[0], out: DEFAULT_OUT, url: null };
  for (let i = 1; i < argv.length; i++) {
    const x = argv[i];
    if (x === '--out') a.out = argv[++i];
    else if (x === '--url') a.url = argv[++i];
    else throw new Error(`모르는 옵션: ${x}`);
  }
  return a;
}

async function pages(api, table, cols, order) {
  const rows = [];
  for (let off = 0; off < 10_000_000; off += PAGE) {
    const page = (await api.select(table, `select=${cols}&order=${order}&limit=${PAGE}&offset=${off}`)) || [];
    rows.push(...page);
    if (page.length < PAGE) break;
  }
  return rows;
}
export const fetchTotals = api => pages(api, 'exp_totals', 'user_id,total,streak,last_checkin', 'total.desc,user_id.asc');
export const fetchDaily = api => pages(api, 'exp_daily', 'user_id,day,kind,points,n', 'day.asc,user_id.asc,kind.asc');

/** 통계: 사용자 수·적립 합계·점수 구간(0 / 1~99 / 100~499 / 500 이상) */
export function stats(totals) {
  const bands = { '0점': 0, '1~99점': 0, '100~499점': 0, '500점 이상': 0 };
  let sum = 0;
  for (const r of totals) {
    sum += r.total;
    bands[r.total === 0 ? '0점' : r.total < 100 ? '1~99점' : r.total < 500 ? '100~499점' : '500점 이상']++;
  }
  return { users: totals.length, sum, bands };
}

/** 가명 내보내기: 사용자는 점수 높은 순서대로 u1, u2 …(이 파일 안에서만 같은 사람 = 같은 번호). 그 밖의 사용자 정보는 넣지 않는다 */
export function pseudonymize(totals, daily) {
  const alias = new Map();
  const name = id => { if (!alias.has(id)) alias.set(id, `u${alias.size + 1}`); return alias.get(id); };
  const users = [...totals].sort((x, y) => y.total - x.total || String(x.user_id).localeCompare(String(y.user_id)))
    .map(r => ({ user: name(r.user_id), total: r.total, streak: r.streak, last_checkin: r.last_checkin }));
  const days = [...daily].sort((x, y) => String(x.day).localeCompare(String(y.day)) || String(x.kind).localeCompare(String(y.kind)))
    .map(r => ({ user: name(r.user_id), day: r.day, kind: r.kind, points: r.points, n: r.n }));
  return { users, daily: days };
}

export function exportFile(dir, now = new Date(), repoCheck = insideRepo) {
  const d = resolve(dir);
  if (repoCheck(d)) throw new Error(`내보내기 폴더가 저장소 안에 있습니다. 저장소 밖(기본 ${DEFAULT_OUT})을 쓰세요: ${d}`);
  const stamp = now.toISOString().slice(0, 16).replace(/[-:]/g, '').replace('T', '-');
  return join(d, `exp-${stamp}.json`);
}

export function writeExport(path, data) {
  mkdirSync(resolve(path, '..'), { recursive: true, mode: 0o700 });
  writeFileSync(path, JSON.stringify(data, null, 1) + '\n', { mode: 0o600 });
  chmodSync(path, 0o600);
}

export async function run(a, { api, out, now = new Date(), repoCheck = insideRepo, write = writeExport }) {
  if (a.cmd === 'stats') {
    const s = stats(await fetchTotals(api));
    out(`사용자 ${s.users}명 · 적립 합계 ${s.sum}점`);
    for (const [k, v] of Object.entries(s.bands)) out(`  ${k}: ${v}명`);
    return s;
  }
  const path = exportFile(a.out, now, repoCheck);   // 받기 전에 경로부터 확인(저장소 안이면 서버에 묻지 않고 멈춤)
  const data = pseudonymize(await fetchTotals(api), await fetchDaily(api));
  write(path, data);
  out(`사용자 ${data.users.length}명, 하루 합산 ${data.daily.length}행을 내보냈습니다(가명): ${path}`);
  return { path, data };
}

async function main(argv) {
  const redactor = makeRedactor();
  const out = makeOut(redactor);
  const err = (...p) => process.stderr.write(redactor.redact(p.join(' ')) + '\n');
  try {
    const a = parseArgs(argv);
    if (!['stats', 'export'].includes(a.cmd)) { err(USAGE); return 2; }
    const url = resolveUrl(a.url);
    const { key, warnings } = loadSecretKey();
    redactor.add(key);
    for (const w of warnings) err('경고: ' + w);
    await run(a, { api: makeApi({ url, key, redactor }), out });
    return 0;
  } catch (e) {
    err('오류: ' + (e && e.message ? e.message : '알 수 없는 오류'));
    return 1;
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main(process.argv.slice(2)).then(code => { process.exitCode = code; });
}
export { main };
