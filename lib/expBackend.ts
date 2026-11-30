/** 활동 점수 서버 연결(0007). 마이페이지 '활동' 화면에서만 동적 import 한다.
 *  쓰기는 exp_checkin() 하나뿐이고 인자가 없다(점수·날짜·시각을 보내지 않는다). 읽기는 exp_me().
 *  콘솔에는 상태·코드만 남긴다. 서버가 무응답이면 15초 뒤 실패로 본다. */
import { client } from './authBackend';
import { ExpError, type ExpMe, expFailOf, parseExpMe } from './exp';

const TIMEOUT_MS = 15_000;
type PgErr = { code?: string; message?: string } | null;

async function call(fn: 'exp_me' | 'exp_checkin'): Promise<ExpMe> {
  const ac = new AbortController();
  const t = setTimeout(() => ac.abort(), TIMEOUT_MS);
  try {
    const { data, error, status } = await (await client()).rpc(fn).abortSignal(ac.signal);
    if (error) {
      const kind = expFailOf({ status, code: (error as PgErr)?.code, message: (error as PgErr)?.message });
      console.error(`[exp] ${fn}`, status, (error as PgErr)?.code ?? '', kind);
      throw new ExpError(kind);
    }
    const me = parseExpMe(data);
    if (!me) { console.error(`[exp] ${fn} 응답 모양`); throw new ExpError('network'); }
    return me;
  } catch (e) {
    if (e instanceof ExpError) throw e;
    console.error(`[exp] ${fn} request`, (e as Error)?.name ?? '');
    throw new ExpError('network');
  } finally { clearTimeout(t); }
}

export const expMe = () => call('exp_me');
export const expCheckin = () => call('exp_checkin');
