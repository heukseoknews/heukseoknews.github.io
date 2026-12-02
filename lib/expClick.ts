/** 기사 링크 클릭 적립(0008) 전송. 링크 이동과 완전히 분리된 '조용한' 보고다.
 *  - 점수·날짜·시각은 보내지 않는다. 기사 id 하나뿐(서버 exp_click 이 한국 날짜·하루 1회·하루 10점을 정한다).
 *  - 링크 이동을 막지 않는다: 호출은 바로 돌아오고(preventDefault 없음), 토큰이 만료돼 있으면 갱신은 뒤에서 한다. 실패는 모두 삼킨다.
 *  - 같은 탭에서 같은 기사 id 는 하루(화면의 한국 날짜) 한 번만 보낸다(메모리 Set). 이 날짜는 요청을 아끼는 데만 쓰이고 점수에는 영향이 없다.
 *  - 새 탭으로 열리는 링크라 페이지가 남지만, 같은 탭 이동에도 요청이 끊기지 않게 fetch keepalive 로 보낸다(sendBeacon 은 인증 헤더를 못 보낸다). */
import { AUTH_KEY, AUTH_MODE, AUTH_URL } from './authConfig.ts';
import { SESSION_KEY, browserKV, readAccount, sessionUser } from './auth.ts';
import { kstDay } from './exp.ts';

export const CLICK_ID_RE = /^[A-Za-z0-9_.:-]{1,64}$/;

export type ClickDeps = {
  enabled(): boolean;                         // 로그인을 켠 빌드 + 로그인 + 비밀번호 변경 끝남
  token(): string | null;                     // 저장된 세션의 아직 유효한 접근 토큰(없거나 곧 만료면 null)
  refresh(): Promise<string | null>;          // 토큰 갱신(기다리는 쪽은 보고 쪽뿐, 링크 이동은 아님)
  fetch: (url: string, init: RequestInit) => Promise<{ ok: boolean }>;
  url: string;                                // 프로젝트 URL
  key: string;                                // publishable 키
  today(): string;                            // 중복 전송 방지용 날짜 키
};

export function createClickReporter(d: ClickDeps): (articleId: string) => void {
  const sent = new Set<string>();
  const post = async (id: string, k: string) => {
    try {
      const t = d.token() ?? await d.refresh();
      if (!t) { sent.delete(k); return; }
      const r = await d.fetch(`${d.url}/rest/v1/rpc/exp_click`, {
        method: 'POST', keepalive: true, credentials: 'omit',
        headers: { apikey: d.key, Authorization: `Bearer ${t}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ p_article_id: id }),
      });
      if (!r.ok) sent.delete(k);              // 실패하면 다음 클릭에서 다시 시도(조용히)
    } catch { sent.delete(k); }
  };
  return id => {
    try {
      if (typeof id !== 'string' || !CLICK_ID_RE.test(id) || !d.enabled()) return;
      const k = `${d.today()}|${id}`;
      if (sent.has(k)) return;
      sent.add(k);
      void post(id, k);
    } catch { /* 클릭 적립은 어떤 경우에도 링크를 막지 않는다 */ }
  };
}

const storedToken = (): string | null => {
  try {
    const s = JSON.parse(browserKV.get(SESSION_KEY) ?? 'null');
    const exp = Number(s?.expires_at);
    return typeof s?.access_token === 'string' && s.access_token && exp * 1000 > Date.now() + 10_000 ? s.access_token : null;
  } catch { return null; }
};

const refreshToken = async (): Promise<string | null> => {
  const run = (async () => {
    const { client } = await import('./authBackend');
    const { data } = await (await client()).auth.getSession();
    return data.session?.access_token ?? null;
  })();
  return Promise.race([run, new Promise<null>(r => setTimeout(() => r(null), 4000))]);
};

export const reportClick = createClickReporter({
  enabled: () => {
    if (AUTH_MODE === 'off') return false;
    const u = sessionUser(browserKV);
    return !!u && readAccount(browserKV, u)?.mustChange === false;
  },
  token: storedToken,
  refresh: refreshToken,
  fetch: (url, init) => fetch(url, init),
  url: AUTH_URL,
  key: AUTH_KEY,
  today: () => kstDay(Date.now()),
});
