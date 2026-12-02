-- 활동 점수 2·3단계(0008) 롤백 검증: 클릭·공유 적립(자정 경계·같은 기사 하루 1회·하루 한도 10/9·3일 정리)과 chat_send 회귀를 운영 DB 에서 확인한다. 아무것도 남기지 않는다.
-- 실행(관리자, 0008 적용 뒤): Supabase 대시보드 → SQL Editor → 새 쿼리 탭에 이 파일 전체를 붙여 넣고 Run.
--   - 통과하면 'PASS (N건) — 롤백됨' 오류 메시지가 보인다(끝에서 일부러 오류를 내 트랜잭션을 되돌린다. BEGIN … ROLLBACK 과 이중 안전장치).
--   - 실패하면 'FAIL: <항목>' 이 보인다. 그 문장만 공유하면 된다(비밀·개인 정보 없음).
-- 무엇을 건드리나: 시험 전용 가짜 계정(이메일 없는 auth.users 행 + 프로필·보안 행, 이 트랜잭션 안에서만 존재)과 그 계정의 점수·채팅 글. 실제 사용자·설정값은 바꾸지 않는다
--   (kind 를 잠시 끄는 시험도 이 트랜잭션 안에서만, 롤백으로 원래대로). 적립 시각은 private 함수에 직접 넘긴다(2020-01-01 부터의 가상 날짜). chat_send 는 JWT 클레임(sub)을 이 트랜잭션에만 설정해 부른다.
-- 0007 검증(0007_exp_check.sql)과 같은 방식. 사양: docs/gamification.md.

begin;

create temp sequence if not exists chk8_n;
create or replace function pg_temp.chk8(ok boolean, label text) returns void language plpgsql as $f$
begin
  if ok is not true then
    raise exception 'FAIL: %', label;
  end if;
  perform nextval('pg_temp.chk8_n');
end $f$;
-- 가상 한국 시각: day = 2020-01-01 + 일수
create or replace function pg_temp.kst8(day int, hhmmss text) returns timestamptz language sql as $f$
  select ((date '2020-01-01' + day)::text || ' ' || hhmmss || '+09')::timestamptz
$f$;

do $$
declare
  u    uuid := gen_random_uuid();
  r    jsonb;
  g    int;
  i    int;
  n    int;
  n0   int;
  sh   int;
  td   date := private.exp_day(now());      -- 실제 오늘(한국) — chat_send 는 서버 now() 로 적립한다
  art  jsonb;
  mid  bigint;
  st   text;
begin
  -- ── 0. 시험 전용 가짜 계정(프로필·보안 행 포함: chat_send 의 로그인·비밀번호 변경 확인을 통과) ──
  begin
    insert into auth.users (id) values (u);
  exception when others then
    raise exception 'FAIL: 시험 계정을 만들 수 없음(%)', sqlerrm;
  end;
  insert into public.profiles (user_id, login_id, display_name)
  values (u, 'zzchk' || substr(md5(u::text), 1, 6), 'zz검증' || substr(md5(u::text), 7, 6));
  insert into public.account_security (user_id, must_change_password, password_changed_at) values (u, false, now())
  on conflict (user_id) do update set must_change_password = false, password_changed_at = now();

  -- ── 1. 클릭: 자정 경계·같은 기사 하루 1회 ──
  r := private.exp_click_at(u, 'art-a', pg_temp.kst8(0, '23:59:00'));
  perform pg_temp.chk8((r->>'granted')::int = 1, '1-1 23:59 첫 클릭 +1');
  r := private.exp_click_at(u, 'art-a', pg_temp.kst8(0, '23:59:59'));
  perform pg_temp.chk8((r->>'granted')::int = 0, '1-2 같은 날 같은 기사 두 번째는 0점');
  r := private.exp_click_at(u, 'art-b', pg_temp.kst8(0, '23:59:59'));
  perform pg_temp.chk8((r->>'granted')::int = 1, '1-3 같은 날 다른 기사는 +1');
  r := private.exp_click_at(u, 'art-a', '2020-01-01 14:59:59+00');
  perform pg_temp.chk8((r->>'granted')::int = 0, '1-4 UTC 14:59:59 = 한국 23:59:59 → 아직 같은 날');
  r := private.exp_click_at(u, 'art-a', '2020-01-01 15:00:00+00');
  perform pg_temp.chk8((r->>'granted')::int = 1, '1-5 UTC 15:00:00 = 한국 00:00:00 → 다음 날 같은 기사 다시 +1');
  perform pg_temp.chk8((select total from public.exp_totals where user_id = u) = 3, '1-6 누적 3점');
  perform pg_temp.chk8((select count(*) from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-01-01') = 1
                   and (select points from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-01-01') = 2, '1-7 하루 클릭은 내역 한 줄로 합쳐짐(+2)');
  perform pg_temp.chk8((select count(*) from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-01-02') = 1, '1-8 다음 날은 새 줄');

  perform pg_temp.chk8((select count(*) from public.exp_refs where user_id = u and day = date '2020-01-01') = 2, '1-9 첫날 기록 2행(art-a·art-b)');

  -- ── 2. 클릭 하루 한도 10 ──
  g := 0;
  for i in 1..12 loop
    g := g + (private.exp_click_at(u, 'cap-' || i, pg_temp.kst8(5, '10:00:00'))->>'granted')::int;
  end loop;
  perform pg_temp.chk8(g = 10, '2-1 서로 다른 기사 12번 눌러도 하루 10점');
  perform pg_temp.chk8((private.exp_click_at(u, 'cap-1', pg_temp.kst8(5, '11:00:00'))->>'granted')::int = 0, '2-2 한도 뒤 이미 받은 기사도 0점');
  r := private.exp_state(u, pg_temp.kst8(5, '12:00:00'));
  perform pg_temp.chk8((r #>> '{quota,click,used}')::int = 10 and (r #>> '{quota,click,cap}')::int = 10 and r #> '{quota,share}' is not null, '2-3 quota: 클릭 10/10, 공유 칸 있음');
  perform pg_temp.chk8((select count(*) from public.exp_refs where user_id = u and kind = 'click' and day = date '2020-01-06') = 10, '2-4 한도에 막힌 클릭은 기록을 남기지 않음(10행)');
  perform pg_temp.chk8((select count(*) from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-01-06') = 1
                   and (select points from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-01-06') = 10, '2-5 클릭 내역은 하루 한 줄(+10)');
  perform pg_temp.chk8((private.exp_click_at(u, 'cap-1', pg_temp.kst8(6, '00:00:00'))->>'granted')::int = 1, '2-6 한국 자정 뒤 한도·기사 모두 초기화');
  perform pg_temp.chk8((select count(*) from public.exp_refs where user_id = u and day < date '2020-01-04') = 0, '2-7 3일을 넘은 첫날·둘째 날 기록은 6일째 적립 때 이미 지워짐');

  -- ── 3. 3일 정리(적립할 때만): 오늘-2 이전 행을 지운다 ──
  perform private.exp_click_at(u, 'p-7', pg_temp.kst8(7, '09:00:00'));
  perform pg_temp.chk8((select count(*) from public.exp_refs where user_id = u and day < date '2020-01-06') = 0, '3-1 (확인) 3일을 넘은 기록이 없음');
  perform pg_temp.chk8((select count(*) from public.exp_refs where user_id = u and day = date '2020-01-06') = 10, '3-2 3일 안(오늘-2)의 기록은 남음');
  perform private.exp_click_at(u, 'p-8', pg_temp.kst8(8, '09:00:00'));
  perform pg_temp.chk8((select count(*) from public.exp_refs where user_id = u and day = date '2020-01-06') = 0, '3-3 하루 더 지나면 그날 기록도 지워짐');
  perform pg_temp.chk8((select count(*) from public.exp_refs where user_id = u) <= 39, '3-4 행 수 상한(39) 이하');

  -- 3-5 합친 내역 줄의 금액 = 그날 exp_daily 의 click 합계(내역이 남아 있는 모든 날에서 같다)
  perform pg_temp.chk8(not exists (
    select 1 from (select day, sum(points)::int as p from public.exp_ledger where user_id = u and kind = 'click' group by day) l
      full join (select day, points as p from public.exp_daily where user_id = u and kind = 'click') d using (day)
     where l.p is distinct from d.p), '3-5 합친 내역 줄의 금액이 그날 exp_daily click 합계와 같음(모든 날)');

  -- ── 4. 공유 한도 9(같은 기사 하루 1회) · 입력 검증 · 종류 끄기 ──
  perform pg_temp.chk8(private.exp_grant_ref(u, 'share', 'sh-1', pg_temp.kst8(20, '10:00:00')) = 3, '4-1 공유 +3');
  perform pg_temp.chk8(private.exp_grant_ref(u, 'share', 'sh-1', pg_temp.kst8(20, '10:30:00')) = 0, '4-2 같은 기사 두 번째 공유는 0점');
  perform pg_temp.chk8(private.exp_grant_ref(u, 'share', 'sh-2', pg_temp.kst8(20, '11:00:00')) = 3, '4-3 다른 기사 +3');
  perform pg_temp.chk8(private.exp_grant_ref(u, 'share', 'sh-3', pg_temp.kst8(20, '12:00:00')) = 3, '4-4 세 번째 +3(하루 9점)');
  perform pg_temp.chk8(private.exp_grant_ref(u, 'share', 'sh-4', pg_temp.kst8(20, '13:00:00')) = 0, '4-5 네 번째는 한도(9)에 막혀 0점');
  perform pg_temp.chk8((select points from public.exp_daily where user_id = u and kind = 'share' and day = date '2020-01-21') = 9, '4-6 하루 합산 9점');
  perform pg_temp.chk8((select count(*) from public.exp_ledger where user_id = u and kind = 'share' and day = date '2020-01-21') = 3, '4-7 공유 내역은 +3 세 줄');
  perform pg_temp.chk8((select count(*) from public.exp_refs where user_id = u and kind = 'share' and day = date '2020-01-21') = 3, '4-8 한도에 막힌 공유는 기록 안 남김');
  begin perform private.exp_click_at(u, '../x', pg_temp.kst8(21, '09:00:00')); perform pg_temp.chk8(false, '4-9 잘못된 id 는 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform private.exp_click_at(u, repeat('a', 65), pg_temp.kst8(21, '09:00:00')); perform pg_temp.chk8(false, '4-9 65자 id 는 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform private.exp_click_at(u, null, pg_temp.kst8(21, '09:00:00')); perform pg_temp.chk8(false, '4-9 null id 는 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform pg_temp.chk8(true, '4-9 잘못된 id(형식·65자·null) 거절');
  update private.exp_kinds set enabled = false where kind = 'click';
  begin perform private.exp_click_at(u, 'off-1', pg_temp.kst8(21, '09:00:00')); perform pg_temp.chk8(false, '4-10 끈 종류는 오류여야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; end;
  update private.exp_kinds set enabled = true where kind = 'click';
  perform pg_temp.chk8((private.exp_click_at(u, 'off-1', pg_temp.kst8(21, '09:00:00'))->>'granted')::int = 1, '4-10 끈 종류를 다시 켜면 적립됨(끄는 동안 기록 안 남음)');

  -- ── 5. 0007 회귀: 출석·연속 보너스·응답 키 ──
  r := private.exp_checkin_at(u, pg_temp.kst8(30, '09:00:00'));
  perform pg_temp.chk8(not (r->>'already')::boolean and (r->>'granted')::int = 10 and (r->>'streak')::int = 1, '5-1 출석 +10·연속 1');
  r := private.exp_checkin_at(u, pg_temp.kst8(30, '23:59:59'));
  perform pg_temp.chk8((r->>'already')::boolean and (r->>'granted')::int = 0, '5-2 같은 날 두 번째 출석은 0점');
  for i in 31..36 loop r := private.exp_checkin_at(u, pg_temp.kst8(i, '09:00:00')); end loop;
  perform pg_temp.chk8((r->>'streak')::int = 7 and (r->>'granted')::int = 30 and (r->>'bonus')::int = 20, '5-3 연속 7일째 +10 +20 = +30');
  perform pg_temp.chk8(r ?& array['total', 'level', 'floor', 'next', 'streak', 'checked_today', 'today', 'recent', 'quota'], '5-4 응답에 0007 의 키와 quota 가 모두 있음');
  perform pg_temp.chk8(private.exp_level(50) = 5 and private.exp_level(2535) = 40, '5-5 레벨 계산 그대로');

  -- ── 5-2. 내역 50건 정리에서 오늘의 합친 줄은 지워지지 않는다(시험용 kind 로 내역을 60줄 더 쌓은 날) ──
  insert into private.exp_kinds (kind, points, daily_cap, ledger_merge) values ('zz_prune', 1, 1000, false);
  for i in 1..60 loop
    perform private.exp_grant(u, 'zz_prune', pg_temp.kst8(40, '08:00:00'));
  end loop;
  for i in 1..3 loop
    perform private.exp_click_at(u, 'pr-' || i, pg_temp.kst8(40, '09:00:00'));
  end loop;
  perform pg_temp.chk8((select count(*) from public.exp_ledger where user_id = u) = 50, '5-6 내역은 최근 50건만 남음');
  perform pg_temp.chk8((select count(*) from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-02-10') = 1
                   and (select points from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-02-10') = 3
                   and (select id from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-02-10') = (select max(id) from public.exp_ledger where user_id = u), '5-7 50건 정리 뒤에도 오늘의 합친 줄(+3)이 남고 가장 최근 줄');
  perform private.exp_click_at(u, 'pr-4', pg_temp.kst8(40, '10:00:00'));
  perform pg_temp.chk8((select count(*) from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-02-10') = 1
                   and (select points from public.exp_ledger where user_id = u and kind = 'click' and day = date '2020-02-10') = 4
                   and (select points from public.exp_daily where user_id = u and kind = 'click' and day = date '2020-02-10') = 4, '5-8 이어서 눌러도 한 줄(+4)이고 exp_daily 합계(4)와 같음');

  -- ── 6. chat_send 회귀 + 공유 적립(실제 서버 now(), JWT 클레임을 이 트랜잭션에만 설정) ──
  perform set_config('request.jwt.claims', json_build_object('sub', u::text, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  perform pg_temp.chk8(private.password_ready(), '6-0 가짜 계정이 로그인·비밀번호 변경 확인을 통과');
  art := jsonb_build_object('id', 'chatart-1', 'channel', 'insurance', 'title', '시험 기사 1', 'url', 'https://example.com/a1', 'source', '시험');
  r := public.chat_send('안녕하세요', art);
  perform pg_temp.chk8((select array_agg(k order by k) from jsonb_object_keys(r) k) = array['author_name', 'created_at', 'id'], '6-1 chat_send 응답은 id·created_at·author_name 그대로');
  sh := (select coalesce(points, 0) from public.exp_daily where user_id = u and kind = 'share' and day = td);
  perform pg_temp.chk8(sh = 3, '6-2 (a) 기사 첨부 글 보내면 공유 +3');
  perform public.chat_send('같은 기사 또', art);
  perform pg_temp.chk8((select points from public.exp_daily where user_id = u and kind = 'share' and day = td) = 3
                   and (select count(*) from public.chat_messages where user_id = u) = 2, '6-3 같은 기사 두 번째 글은 저장되고 점수는 그대로');
  perform public.chat_send('본문만');
  perform pg_temp.chk8((select points from public.exp_daily where user_id = u and kind = 'share' and day = td) = 3, '6-4 첨부 없는 글은 점수 없음');
  n0 := (select count(*) from public.chat_messages where user_id = u);
  -- (c) 첨부 오류: 글도 점수도 없음
  begin perform public.chat_send('나쁜 첨부', jsonb_build_object('id', 'bad-1', 'channel', 'insurance', 'title', 'x', 'url', 'javascript:alert(1)'));
    perform pg_temp.chk8(false, '6-5 javascript: 주소 첨부는 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; st := sqlerrm; end;
  perform pg_temp.chk8(st = 'article_format', '6-5 (c) 첨부 오류는 article_format 으로 거절(원래 동작)');
  begin perform public.chat_send('허용 안 한 키', jsonb_build_object('id', 'bad-2', 'channel', 'insurance', 'title', 'x', 'url', 'https://example.com/b', 'extra', 'y'));
    perform pg_temp.chk8(false, '6-6 허용 안 한 키 첨부는 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform pg_temp.chk8((select count(*) from public.chat_messages where user_id = u) = n0
                   and (select points from public.exp_daily where user_id = u and kind = 'share' and day = td) = 3
                   and not exists (select 1 from public.exp_refs where user_id = u and article_id in ('bad-1', 'bad-2')), '6-6 (c) 첨부 오류: 글 저장 안 됨·점수 그대로·기록 없음');
  begin perform public.chat_send('   ');
    perform pg_temp.chk8(false, '6-7 빈 글은 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; st := sqlerrm; end;
  perform pg_temp.chk8(st = 'body_length', '6-7 본문도 첨부도 없으면 body_length 로 거절(원래 동작)');
  -- (b) share 종류를 끄면 채팅은 성공하고 점수만 0
  update private.exp_kinds set enabled = false where kind = 'share';
  n0 := (select count(*) from public.chat_messages where user_id = u);
  r := public.chat_send('종류를 끈 상태', jsonb_build_object('id', 'chatart-2', 'channel', 'ai', 'title', '시험 기사 2', 'url', 'https://example.com/a2'));
  perform pg_temp.chk8(r ? 'id' and (select count(*) from public.chat_messages where user_id = u) = n0 + 1, '6-8 (b) share 를 꺼도 채팅 보내기는 성공');
  perform pg_temp.chk8((select points from public.exp_daily where user_id = u and kind = 'share' and day = td) = 3
                   and not exists (select 1 from public.exp_refs where user_id = u and article_id = 'chatart-2'), '6-9 (b) share 를 끄면 점수만 0(기록도 없음)');
  update private.exp_kinds set enabled = true where kind = 'share';
  -- 한도 9
  perform public.chat_send('기사 2', jsonb_build_object('id', 'chatart-2', 'channel', 'ai', 'title', '시험 기사 2', 'url', 'https://example.com/a2'));
  perform public.chat_send('기사 3', jsonb_build_object('id', 'chatart-3', 'channel', 'finance', 'title', '시험 기사 3', 'url', 'https://example.com/a3'));
  perform pg_temp.chk8((select points from public.exp_daily where user_id = u and kind = 'share' and day = td) = 9, '6-10 세 기사 공유 = 하루 9점');
  n0 := (select count(*) from public.chat_messages where user_id = u);
  perform public.chat_send('기사 4', jsonb_build_object('id', 'chatart-4', 'channel', 'insurance', 'title', '시험 기사 4', 'url', 'https://example.com/a4'));
  perform pg_temp.chk8((select points from public.exp_daily where user_id = u and kind = 'share' and day = td) = 9
                   and (select count(*) from public.chat_messages where user_id = u) = n0 + 1, '6-11 네 번째 기사는 글은 저장되고 점수는 한도(9)');
  -- 분당 60건(0003 의 상한 그대로)
  loop
    n := (select count(*) from public.chat_messages m where m.user_id = u and m.created_at > now() - interval '1 minute');
    exit when n >= 60;
    perform public.chat_send('상한 시험 ' || n);
  end loop;
  begin perform public.chat_send('61번째');
    perform pg_temp.chk8(false, '6-12 61번째 전송은 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; st := sqlerrm; end;
  perform pg_temp.chk8(st = 'rate_limited', '6-12 분당 60건 상한 그대로(rate_limited)');
  -- 삭제: 관리자만(0005)
  mid := (select min(id) from public.chat_messages where user_id = u);
  begin perform public.chat_delete(mid);
    perform pg_temp.chk8(false, '6-13 비관리자 삭제는 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; st := sqlerrm; end;
  perform pg_temp.chk8(st = 'not_allowed' and (select deleted_at is null from public.chat_messages where id = mid), '6-13 비관리자는 자기 글도 못 지움(0005 그대로)');
  update public.profiles set is_admin = true where user_id = u;
  perform public.chat_delete(mid);
  perform pg_temp.chk8((select body is null and article is null and deleted_at is not null from public.chat_messages where id = mid), '6-14 관리자 삭제: 본문·첨부 비움');
  perform pg_temp.chk8((select points from public.exp_daily where user_id = u and kind = 'share' and day = td) = 9, '6-15 글을 지워도 받은 공유 점수는 그대로');
  update public.profiles set is_admin = false where user_id = u;
  perform pg_temp.chk8((select count(*) from public.chat_list(null, 5)) = 5, '6-16 chat_list 그대로');
  -- 공개 함수(클레임으로 본인 확인): exp_click · exp_me · exp_checkin
  r := public.exp_click('pub-1');
  perform pg_temp.chk8((r->>'granted')::int = 1 and (public.exp_click('pub-1')->>'granted')::int = 0, '6-17 exp_click: 서버 now() 로 +1, 같은 기사 두 번째는 0');
  r := public.exp_me();
  perform pg_temp.chk8((r #>> '{quota,click,used}')::int = 1 and (r #>> '{quota,share,used}')::int = 9 and (r #>> '{quota,share,cap}')::int = 9, '6-18 exp_me quota: 클릭 1/10, 공유 9/9');
  perform pg_temp.chk8((public.exp_checkin()->>'granted')::int = 10, '6-19 exp_checkin 그대로(+10)');
  begin perform public.exp_click('../x');
    perform pg_temp.chk8(false, '6-20 exp_click 잘못된 id 는 거절돼야 함');
  exception when others then if sqlerrm like 'FAIL:%' then raise; end if; st := sqlerrm; end;
  perform pg_temp.chk8(st = 'bad_article', '6-20 exp_click 잘못된 id 는 bad_article');

  -- ── 7. 권한·구조 ──
  perform pg_temp.chk8(pg_get_function_identity_arguments('public.chat_send(text, jsonb)'::regprocedure) = 'p_body text, p_article jsonb'
                   and pg_get_function_result('public.chat_send(text, jsonb)'::regprocedure) = 'jsonb'
                   and (select prosecdef from pg_proc where oid = 'public.chat_send(text, jsonb)'::regprocedure)
                   and (select array_to_string(proconfig, ',') from pg_proc where oid = 'public.chat_send(text, jsonb)'::regprocedure) = 'search_path=""', '7-1 chat_send: 시그니처·SECURITY DEFINER·search_path 그대로');
  perform pg_temp.chk8(has_function_privilege('authenticated', 'public.chat_send(text, jsonb)', 'execute')
                   and not has_function_privilege('anon', 'public.chat_send(text, jsonb)', 'execute'), '7-2 chat_send 권한 그대로(authenticated 만)');
  perform pg_temp.chk8(md5(replace((select prosrc from pg_proc where oid = 'public.chat_send(text, jsonb)'::regprocedure), chr(13), '')) = 'eac4ec7801ccf46c9345153ff5e2e4b0', '7-3 chat_send 본문이 저장소의 0008 과 같음');
  perform pg_temp.chk8(pg_get_function_result('public.exp_me()'::regprocedure) = 'jsonb' and pg_get_function_result('private.exp_state(uuid, timestamptz)'::regprocedure) = 'jsonb', '7-4 exp_me·exp_state 반환 타입 jsonb 그대로');
  perform pg_temp.chk8(has_function_privilege('authenticated', 'public.exp_click(text)', 'execute') and not has_function_privilege('anon', 'public.exp_click(text)', 'execute')
                   and (select pronargs from pg_proc where oid = 'public.exp_click(text)'::regprocedure) = 1, '7-5 exp_click: 인자 하나, authenticated 만 실행');
  perform pg_temp.chk8(not exists (
    select 1 from pg_proc f join pg_namespace s on s.oid = f.pronamespace
     where s.nspname = 'private' and f.proname like 'exp\_%'
       and (has_function_privilege('anon', f.oid, 'execute') or has_function_privilege('authenticated', f.oid, 'execute'))), '7-6 private 의 exp_ 함수 전부(exp_grant_ref·exp_click_at 포함): anon·authenticated 실행 불가');
  perform pg_temp.chk8((select count(*) from pg_proc f join pg_namespace s on s.oid = f.pronamespace
     where s.nspname = 'public' and f.proname in ('exp_click', 'exp_me', 'exp_checkin', 'member_levels', 'chat_send') and f.prosecdef and f.proconfig::text like '%search_path=%') = 5, '7-7 공개 함수 5개는 SECURITY DEFINER + search_path 고정');
  perform pg_temp.chk8(has_table_privilege('authenticated', 'public.exp_refs', 'select')
                   and not has_table_privilege('authenticated', 'public.exp_refs', 'insert')
                   and not has_table_privilege('authenticated', 'public.exp_refs', 'update')
                   and not has_table_privilege('authenticated', 'public.exp_refs', 'delete'), '7-8 exp_refs: 사용자는 읽기만');
  perform pg_temp.chk8(not has_table_privilege('anon', 'public.exp_refs', 'select') and not has_table_privilege('service_role', 'public.exp_refs', 'select')
                   and not has_table_privilege('service_role', 'public.exp_refs', 'insert'), '7-9 exp_refs: anon·service_role 권한 없음');
  perform pg_temp.chk8((select rowsecurity from pg_tables where schemaname = 'public' and tablename = 'exp_refs')
                   and (select count(*) from pg_policies where schemaname = 'public' and tablename = 'exp_refs' and cmd = 'SELECT') = 1
                   and (select count(*) from pg_policies where schemaname = 'public' and tablename = 'exp_refs' and cmd <> 'SELECT') = 0, '7-10 exp_refs: RLS 켜짐·읽기 정책 1개뿐');
  perform pg_temp.chk8((select count(*) from private.exp_kinds where (kind, points, daily_cap, ledger_merge) in (('click', 1, 10, true), ('share', 3, 9, false))) = 2, '7-11 설정: click +1/10(내역 합침) · share +3/9');

  -- ── 8. 계정 삭제 시 함께 삭제 ──
  delete from auth.users where id = u;
  perform pg_temp.chk8(not exists (select 1 from public.exp_refs where user_id = u) and not exists (select 1 from public.exp_totals where user_id = u)
                   and not exists (select 1 from public.exp_daily where user_id = u) and not exists (select 1 from public.exp_ledger where user_id = u)
                   and not exists (select 1 from public.chat_messages where user_id = u), '8-1 계정을 지우면 기록·점수·채팅 글이 함께 지워짐');

  raise exception 'PASS (%건) — 롤백됨', currval('pg_temp.chk8_n');
end $$;

rollback;
