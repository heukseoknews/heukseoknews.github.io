'use client';
import { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { CalendarCheck } from 'lucide-react';
import { AUTH_MODE } from '../lib/authConfig';
import { loginHref } from '../lib/auth';
import { EXP_NOT_READY, type ExpFail, type ExpMe, QUOTA_LABEL, QUOTA_ORDER, levelInfo, kindLabel } from '../lib/exp';
import { ME_ACTIVITY, ME_HOME } from '../lib/me';
import { useAccount, useSyncUser } from '../lib/useAccount';
import RankBadge from './RankBadge';

type Phase = { s: 'loading' } | { s: 'ready'; me: ExpMe } | { s: 'fail'; why: ExpFail };

const dayText = (d: string) => `${Number(d.slice(5, 7))}월 ${Number(d.slice(8, 10))}일`;

/** 마이페이지 → 활동: 티어·단계, 다음 단계까지 진행 막대, 오늘 출석 버튼, 연속 출석일, 최근 적립 내역. 정확한 점수는 본인에게만 보인다.
 *  버튼 상태와 연속일은 서버 응답(exp_me·exp_checkin)이 정한다. 화면은 점수·날짜·시각을 보내지 않는다.
 *  서버 함수가 아직 없으면(SQL 적용 전) '준비 중' 한 줄만 보인다. 로그인을 켠 빌드에서만 메뉴가 보인다. */
export default function ActivityPanel() {
  const acc = useAccount();
  const { uid, waiting } = useSyncUser(AUTH_MODE);
  const [ph, setPh] = useState<Phase>({ s: 'loading' });
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState('');
  const alive = useRef(true);

  useEffect(() => { if (AUTH_MODE === 'off') location.replace(ME_HOME); }, []);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);

  const load = useCallback(async () => {
    try {
      const { expMe } = await import('../lib/expBackend');
      const me = await expMe();
      if (alive.current) setPh({ s: 'ready', me });
    } catch (e) { if (alive.current) setPh(p => p.s === 'ready' ? p : { s: 'fail', why: (e as { kind?: ExpFail })?.kind ?? 'network' }); }
  }, []);
  useEffect(() => {
    if (!uid) return;
    load();
    const onVis = () => { if (document.visibilityState === 'visible') load(); };   // 자정을 넘겨 다시 볼 때 버튼 상태를 서버에서 새로 받는다
    document.addEventListener('visibilitychange', onVis);
    return () => document.removeEventListener('visibilitychange', onVis);
  }, [uid, load]);

  if (AUTH_MODE === 'off' || acc.state === 'unknown' || waiting) return <div className="empty">불러오는 중입니다…</div>;
  if (acc.state === 'out' || !uid) return <section className="articles dataPanel" aria-labelledby="exp-title">
    <h2 id="exp-title">활동</h2>
    <p className="nameNow">로그인이 필요합니다.</p>
    <div className="dataActions"><Link href={loginHref(ME_ACTIVITY.href)} className="confirm">로그인</Link></div>
  </section>;

  const checkin = async () => {
    if (busy) return;
    setBusy(true); setNote('');
    try {
      const { expCheckin } = await import('../lib/expBackend');
      const me = await expCheckin();
      if (!alive.current) return;
      setPh({ s: 'ready', me });
      setNote(me.already ? '오늘은 이미 출석했습니다.' : me.bonus ? `출석 +${me.granted}점 (연속 보너스 포함)` : `출석 +${me.granted}점`);
    } catch (e) {
      if (alive.current) setNote((e as { kind?: ExpFail })?.kind === 'notReady' ? EXP_NOT_READY : '출석하지 못했습니다. 잠시 뒤 다시 눌러 주세요.');
    }
    if (alive.current) setBusy(false);
  };

  if (ph.s === 'loading') return <div className="empty">불러오는 중입니다…</div>;
  if (ph.s === 'fail') return <section className="articles dataPanel" aria-labelledby="exp-title">
    <h2 id="exp-title">활동</h2>
    <p className="nameNow">{ph.why === 'notReady' ? EXP_NOT_READY : '활동 기록을 불러오지 못했습니다.'}</p>
    {ph.why !== 'notReady' && <div className="dataActions"><button type="button" className="confirm" onClick={() => { setPh({ s: 'loading' }); load(); }}>다시 시도</button></div>}
  </section>;

  const me = ph.me;
  const lv = levelInfo(me.total);
  const pct = Math.round(lv.progress * 100);
  return <section className="articles dataPanel expPanel" aria-labelledby="exp-title">
    <h2 id="exp-title">활동</h2>
    <div className="expRank">
      <RankBadge level={lv.level} size={44} showTier={false} />
      <div><b className="expLabel">{lv.label}</b><span className="expTotal">누적 {me.total.toLocaleString()}점{lv.max ? ' · 최고 티어' : ` · 다음 단계까지 ${(me.next! - me.total).toLocaleString()}점`}</span></div>
    </div>
    <div className="expBar" role="progressbar" aria-label="다음 단계까지" aria-valuemin={0} aria-valuemax={100} aria-valuenow={pct}><span style={{ width: `${pct}%` }} /></div>
    <div className="expCheck">
      <button type="button" className="confirm" onClick={checkin} disabled={busy || me.checkedToday}><CalendarCheck size={16} aria-hidden="true" /> {me.checkedToday ? '오늘 출석 완료' : busy ? '출석 중…' : '오늘 출석'}</button>
      <span className="expStreak">연속 출석 {me.streak.toLocaleString()}일</span>
    </div>
    <p id="expNote" className="nameMsg ok" role="status">{note}</p>
    {me.quota && <ul className="expQuota" aria-label="오늘 적립 한도">{QUOTA_ORDER.filter(k => me.quota![k]).map(k => { const q = me.quota![k]; return <li key={k} className={q.used >= q.cap ? 'full' : ''}>{QUOTA_LABEL[k]} {q.used}/{q.cap}</li>; })}</ul>}
    <h3 className="expSub">최근 적립</h3>
    {me.recent.length === 0 ? <p className="dataNote">아직 적립 내역이 없습니다.</p>
      : <ul className="expLog">{me.recent.map((r, i) => <li key={i}><span>{dayText(r.day)}</span><span>{kindLabel(r.kind)}</span><b>+{r.points}</b></li>)}</ul>}
  </section>;
}
