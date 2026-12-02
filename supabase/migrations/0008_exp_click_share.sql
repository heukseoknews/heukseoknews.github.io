-- 흑석일보 활동 점수 2·3단계: 기사 링크 클릭(+1)·채팅 기사 공유(+3) (0008)
-- 실행: Supabase 대시보드 → SQL Editor → 새 쿼리 탭에 이 파일 전체를 붙여 넣고 Run(0001~0007 을 먼저 적용한 뒤). 여러 번 실행해도 결과가 같다(멱등, 운영자가 바꾼 설정값은 덮어쓰지 않는다).
-- 절차: docs/auth-runbook.md 2-7장. 사양: docs/gamification.md. 적용 전 읽기 전용 점검: supabase/checks/0008_precheck.sql. 적용 뒤 롤백 검증: supabase/checks/0008_exp_click_share_check.sql.
--
-- 무엇이 바뀌나
--   설정(private.exp_kinds): click(+1, 하루 10) · share(+3, 하루 9) 행을 더한다. 열 ledger_merge(기본 false)를 더한다 — true 인 kind 는 '최근 적립' 내역에서
--     하루 한 줄로 합쳐진다(click 만 true: 하루 클릭이 한 줄 '기사 읽기 +N'). 클릭이 출석·공유·연속 보너스 내역을 밀어내지 않게 하려는 것.
--   표 public.exp_refs(user_id, kind, article_id, day) — 같은 기사 하루 1회 확인용 기록. 어떤 기사를 눌렀는지 남기는 기록이라 중복 방지에만 쓰고,
--     적립할 때 3일을 넘은 행(day < 오늘 - 2)을 지운다. 점수가 실제로 적립된 경우에만 행을 남긴다(한도에 막힌 클릭은 기록하지 않음).
--     사용자는 본인 행 읽기만(RLS, anon·직접 쓰기 없음), service_role 에도 권한을 주지 않는다(관리자 내보내기는 exp_daily 의 종류·날짜별 합계만 쓴다). 계정을 지우면 함께 지워진다.
--     사용자당 행 상한: 하루 click 10 + share 3 = 13 → 3일 ≤ 39행.
--   함수
--     private.exp_grant_ref(uid, kind, 기사 id, 시각)  같은 기사 하루 1회 + kind 하루 한도로 적립(0007 의 private.exp_grant 를 부른다). 아무에게도 실행 권한 없음
--     private.exp_click_at(uid, 기사 id, 시각)          클릭 적립 본체(시각을 인자로 — 검증 SQL 이 시각을 바꿔 가며 부른다). 아무에게도 실행 권한 없음
--     public.exp_click(p_article_id text)               클릭 적립: 인자는 기사 id 하나뿐, 날짜는 서버 now(). {granted: 0 또는 1} 을 돌려준다. PT401·PT403·PT422(bad_article)
--     private.exp_grant   (교체, 같은 시그니처) ledger_merge kind 는 같은 날 내역을 한 줄(가장 최근 줄)로 합산. 그 밖의 동작은 0007 과 같다
--     private.exp_state   (교체, 같은 시그니처·반환 jsonb) 응답에 quota 키 추가: 한도가 점수보다 큰 kind(click·share)의 오늘 사용·한도. 기존 키는 그대로
--     public.chat_send    (교체, 같은 시그니처·SECURITY DEFINER·search_path·권한) 0004 본문 그대로, 글 저장 뒤에 기사 첨부가 있으면 share 적립을 같은 트랜잭션에서 한다.
--                         적립 오류(종류를 끔·점수 쪽 문제)는 하위 트랜잭션에서 삼켜 채팅이 막히지 않는다. 응답 모양은 그대로.
--   public.exp_me 는 바뀌지 않는다(private.exp_state 를 부르므로 quota 가 함께 나간다. 반환 jsonb).
--   날짜는 모두 한국 날짜(Asia/Seoul), 클라이언트 시각·점수는 받지 않는다. 같은 사용자의 동시 호출은 advisory lock('heukseok.exp:uid')으로 차례로 처리한다.
--   알려진 한계: 기사 id 는 서버가 실제 기사인지 확인할 수 없다(기사는 정적 파일). 임의의 id 로도 하루 click 10점·share 9점까지는 적립된다.
-- 바뀌지 않는 것: 0001~0007 의 표·정책(chat_send·exp_grant·exp_state 는 위처럼 같은 시그니처로 교체).

begin;

-- 0007 과 0004 가 먼저 적용됐는지 확인(없으면 여기서 멈추고 전체 취소)
do $$
begin
  if to_regprocedure('private.exp_grant(uuid, text, timestamptz)') is null or to_regprocedure('private.exp_state(uuid, timestamptz)') is null
     or to_regclass('private.exp_kinds') is null then
    raise exception '0007_exp.sql 을 먼저 적용하세요';
  end if;
  if to_regprocedure('public.chat_send(text, jsonb)') is null or to_regclass('public.chat_reads') is null then
    raise exception '0004_chat_reads.sql 을 먼저 적용하세요';
  end if;
end $$;

-- ───────────────────────── 설정 ─────────────────────────
alter table private.exp_kinds add column if not exists ledger_merge boolean not null default false;
insert into private.exp_kinds (kind, points, daily_cap, ledger_merge) values
  ('click', 1, 10, true), ('share', 3, 9, false)
on conflict (kind) do nothing;

-- ───────────────────────── 표 exp_refs ─────────────────────────
create table if not exists public.exp_refs (
  user_id    uuid not null references auth.users(id) on delete cascade,                 -- 계정을 지우면 함께 지워진다
  kind       text not null references private.exp_kinds(kind) on update cascade,
  article_id text not null check (article_id ~ '^[A-Za-z0-9_.:-]{1,64}$'),              -- 채팅 첨부(chat_article_ok)와 같은 형식
  day        date not null,                                                             -- 한국 날짜
  primary key (user_id, kind, article_id, day)
);

alter table public.exp_refs enable row level security;
revoke all on table public.exp_refs from public, anon, authenticated, service_role;
grant select on table public.exp_refs to authenticated;                                  -- 읽기만(아래 정책이 본인 행으로 제한). service_role 은 일부러 권한 없음

drop policy if exists "exp_refs: 본인 행 읽기" on public.exp_refs;
create policy "exp_refs: 본인 행 읽기" on public.exp_refs for select to authenticated
  using ((select auth.uid()) = user_id and (select private.password_ready()));
-- insert·update·delete 정책은 만들지 않는다(GRANT 도 없음 → 직접 쓰기는 42501)

-- ───────────────────────── 내부 함수(private, 실행 권한 없음) ─────────────────────────
-- 0007 의 private.exp_grant 에서 달라진 것: ledger_merge kind 는 같은 날 내역 한 줄에 합산(없으면 새 줄). 나머지는 같다.
create or replace function private.exp_grant(p_uid uuid, p_kind text, p_at timestamptz) returns int
  language plpgsql security definer set search_path = '' as $$
declare
  k    private.exp_kinds%rowtype;
  d    date := private.exp_day(p_at);
  used int;
  g    int;
  lid  bigint;
  lpts int;
begin
  select * into k from private.exp_kinds x where x.kind = p_kind and x.enabled;
  if not found then
    raise exception 'unknown exp kind %', p_kind;
  end if;
  perform pg_advisory_xact_lock(hashtext('heukseok.exp:' || p_uid::text));
  select coalesce(sum(e.points), 0) into used from public.exp_daily e where e.user_id = p_uid and e.day = d and e.kind = p_kind;
  g := least(k.points, k.daily_cap - used);
  if g <= 0 then
    return 0;
  end if;
  insert into public.exp_daily (user_id, day, kind, points, n) values (p_uid, d, p_kind, g, 1)
  on conflict (user_id, day, kind) do update set points = public.exp_daily.points + excluded.points, n = public.exp_daily.n + 1;
  -- 합치는 kind 는 오늘의 기존 줄을 지우고 합산한 줄을 새로 넣는다(새 줄이 가장 최근 id 가 되어, 아래 50건 정리에서 오늘의 합친 줄은 절대 지워지지 않는다)
  if k.ledger_merge then
    select l.id, l.points into lid, lpts from public.exp_ledger l
     where l.user_id = p_uid and l.day = d and l.kind = p_kind order by l.id desc limit 1;
    if found then
      delete from public.exp_ledger l where l.id = lid;
    end if;
  end if;
  insert into public.exp_ledger (user_id, day, kind, points, created_at) values (p_uid, d, p_kind, coalesce(lpts, 0) + g, p_at);
  insert into public.exp_totals (user_id, total) values (p_uid, g)
  on conflict (user_id) do update set total = public.exp_totals.total + excluded.total, updated_at = now();
  -- 행 수 상한: 하루 합산은 400일, 내역은 최근 50건만 남긴다
  delete from public.exp_daily e where e.user_id = p_uid and e.day < d - 400;
  delete from public.exp_ledger l where l.user_id = p_uid
     and l.id not in (select x.id from public.exp_ledger x where x.user_id = p_uid order by x.id desc limit 50);
  return g;
end $$;

-- 같은 기사 하루 1회 + kind 하루 한도. 적립한 점수를 돌려준다(이미 오늘 받은 기사·한도에 막히면 0).
-- 점수가 실제로 적립됐을 때만 기록(exp_refs)을 남기고, 호출할 때마다 3일을 넘은 기록을 지운다.
create or replace function private.exp_grant_ref(p_uid uuid, p_kind text, p_ref text, p_at timestamptz) returns int
  language plpgsql security definer set search_path = '' as $$
declare
  d date := private.exp_day(p_at);
  g int;
begin
  if p_ref is null or p_ref !~ '^[A-Za-z0-9_.:-]{1,64}$' then
    raise sqlstate 'PT422' using message = 'bad_article';
  end if;
  perform pg_advisory_xact_lock(hashtext('heukseok.exp:' || p_uid::text));
  delete from public.exp_refs r where r.user_id = p_uid and r.day < d - 2;
  if exists (select 1 from public.exp_refs r where r.user_id = p_uid and r.kind = p_kind and r.article_id = p_ref and r.day = d) then
    return 0;
  end if;
  g := private.exp_grant(p_uid, p_kind, p_at);
  if g > 0 then
    insert into public.exp_refs (user_id, kind, article_id, day) values (p_uid, p_kind, p_ref, d) on conflict do nothing;
  end if;
  return g;
end $$;

-- 클릭 적립 본체(시각을 인자로)
create or replace function private.exp_click_at(p_uid uuid, p_article_id text, p_at timestamptz) returns jsonb
  language plpgsql security definer set search_path = '' as $$
begin
  return jsonb_build_object('granted', private.exp_grant_ref(p_uid, 'click', p_article_id, p_at));
end $$;

-- 본인 상태(화면용). 0007 과 같고 quota 키만 더한다: 한도가 점수보다 큰 kind 의 오늘 사용·한도
create or replace function private.exp_state(p_uid uuid, p_at timestamptz) returns jsonb
  language plpgsql security definer set search_path = '' as $$
declare
  t    public.exp_totals%rowtype;
  d    date := private.exp_day(p_at);
  inf  record;
  rec  jsonb;
  qt   jsonb;
begin
  select * into t from public.exp_totals x where x.user_id = p_uid;
  select * into inf from private.exp_level_info(coalesce(t.total, 0));
  select coalesce(jsonb_agg(jsonb_build_object('day', l.day, 'kind', l.kind, 'points', l.points, 'at', l.created_at) order by l.id desc), '[]'::jsonb)
    into rec
    from (select * from public.exp_ledger x where x.user_id = p_uid order by x.id desc limit 20) l;
  select coalesce(jsonb_object_agg(k.kind, jsonb_build_object('used', coalesce(e.points, 0), 'cap', k.daily_cap)), '{}'::jsonb)
    into qt
    from private.exp_kinds k
    left join public.exp_daily e on e.user_id = p_uid and e.day = d and e.kind = k.kind
   where k.enabled and k.daily_cap > k.points;
  return jsonb_build_object(
    'total', coalesce(t.total, 0),
    'level', inf.lvl,
    'floor', inf.floor_exp,
    'next', inf.next_exp,
    'streak', case when t.last_checkin is not null and t.last_checkin >= d - 1 then t.streak else 0 end,
    'checked_today', coalesce(t.last_checkin = d, false),
    'today', d,
    'recent', rec,
    'quota', qt);
end $$;

revoke execute on function
  private.exp_grant_ref(uuid, text, text, timestamptz), private.exp_click_at(uuid, text, timestamptz)
  from public, anon, authenticated;

-- ───────────────────────── 공개 함수 ─────────────────────────
-- 클릭 적립: 인자는 기사 id 하나. 날짜는 서버 시계(now())로만 정한다
create or replace function public.exp_click(p_article_id text) returns jsonb
  language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid());
begin
  if uid is null then
    raise sqlstate 'PT401' using message = 'not_signed_in';
  end if;
  if not private.password_ready() then
    raise sqlstate 'PT403' using message = 'not_allowed';
  end if;
  return private.exp_click_at(uid, p_article_id, now());
end $$;

revoke all on function public.exp_click(text) from public, anon, authenticated;
grant execute on function public.exp_click(text) to authenticated;

-- ───────────────────────── 채팅 보내기(0004 본문 그대로 + 공유 적립 블록) ─────────────────────────
create or replace function public.chat_send(p_body text, p_article jsonb default null) returns jsonb
  language plpgsql security definer set search_path = '' as $$
declare
  uid uuid  := (select auth.uid());
  b   text  := regexp_replace(coalesce(p_body, ''), '^[[:space:]]+|[[:space:]]+$', '', 'g');   -- 앞뒤 공백·줄바꿈 제거
  a   jsonb := case when p_article is null or jsonb_typeof(p_article) = 'null' then null else p_article end;
  nm  text;
  n   int;
  r   public.chat_messages%rowtype;
begin
  if uid is null then
    raise sqlstate 'PT401' using message = 'not_signed_in';
  end if;
  select p.display_name into nm from public.profiles p where p.user_id = uid;
  if not found or not private.password_ready() then
    raise sqlstate 'PT403' using message = 'not_allowed';
  end if;
  if char_length(b) > 500 or (a is null and char_length(b) < 1) then
    raise sqlstate 'PT422' using message = 'body_length';
  end if;
  -- 줄바꿈(\n)만 허용. 그 밖의 C0·DEL·C1 제어 문자와 글자 방향을 바꾸는 문자(U+202A–202E, U+2066–2069)는 거절
  if b ~ '[\x01-\x09\x0b-\x1f\x7f\u0080-\u009f‪-‮⁦-⁩]' then
    raise sqlstate 'PT422' using message = 'body_format';
  end if;
  if a is not null and not private.chat_article_ok(a) then
    raise sqlstate 'PT422' using message = 'article_format';
  end if;
  perform pg_advisory_xact_lock(hashtext('heukseok.chat_send:' || uid::text));
  select count(*) into n from public.chat_messages m where m.user_id = uid and m.created_at > now() - interval '1 minute';
  if n >= 60 then
    raise sqlstate 'PT429' using message = 'rate_limited';
  end if;
  insert into public.chat_messages (user_id, author_name, body, article)
  values (uid, coalesce(nullif(btrim(nm), ''), '이름 없음'), b, a)
  returning * into r;
  insert into public.chat_reads as cr (user_id, last_read_id, updated_at) values (uid, r.id, now())
  on conflict (user_id) do update set last_read_id = greatest(cr.last_read_id, excluded.last_read_id), updated_at = now();
  -- 기사를 붙인 글이면 공유 점수(같은 기사 하루 1회·하루 9점). 글 저장과 같은 트랜잭션이고, 점수 쪽 오류는 삼켜서 채팅이 막히지 않게 한다
  if a is not null then
    begin
      perform private.exp_grant_ref(uid, 'share', a ->> 'id', now());
    exception when others then
      null;
    end;
  end if;
  return jsonb_build_object('id', r.id, 'created_at', r.created_at, 'author_name', r.author_name);
end $$;

-- 실행 권한: create or replace 로 유지되지만 0004 와 같은 줄을 다시 둔다(public·anon 회수, authenticated 만)
revoke all on function public.chat_send(text, jsonb) from public, anon, authenticated;
grant execute on function public.chat_send(text, jsonb) to authenticated;

-- Realtime 발행에는 넣지 않는다. 혹시 들어 있으면 뺀다
do $$
begin
  if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'exp_refs') then
    alter publication supabase_realtime drop table public.exp_refs;
  end if;
end $$;

commit;

-- ───────────────────────── 확인 쿼리(따로 실행) ─────────────────────────
-- 1) exp_refs 권한: authenticated 에 SELECT 뿐, anon·service_role 줄 없음
-- select grantee, string_agg(privilege_type, ',' order by privilege_type) from information_schema.role_table_grants
--  where table_schema = 'public' and table_name = 'exp_refs' and grantee in ('anon','authenticated','service_role') group by 1;
-- 2) 함수 실행 권한: exp_click 과 chat_send 가 authenticated(+ postgres 등)에만, anon·PUBLIC 없음
-- select routine_name, grantee from information_schema.routine_privileges
--  where routine_schema = 'public' and routine_name in ('exp_click','chat_send') order by 1, 2;
-- 3) 설정: click·share 행
-- select * from private.exp_kinds order by kind;

-- ───────────────────────── 되돌리기(필요할 때만, 따로 실행) ─────────────────────────
-- 클릭·공유 점수 적립이 멈춘다(이미 쌓인 점수는 그대로). 화면은 함수가 없어도 클릭 전송만 조용히 실패한다.
-- 1) chat_send 를 0004 의 내용으로: 0004_chat_reads.sql 의 chat_send 함수 정의(create or replace function public.chat_send … end $$;)만 새 query 에 붙여 실행
-- 2) drop function if exists public.exp_click(text);
--    drop function if exists private.exp_click_at(uuid, text, timestamptz), private.exp_grant_ref(uuid, text, text, timestamptz);
-- 3) 0007_exp.sql 의 private.exp_grant·private.exp_state 정의를 새 query 에 붙여 실행(0007 내용으로 되돌아감)
-- 4) drop table if exists public.exp_refs;
--    delete from private.exp_kinds where kind in ('click', 'share');   -- 먼저 exp_daily 의 해당 행이 있으면 지워야 한다: delete from public.exp_daily where kind in ('click','share');
-- (선택) alter table private.exp_kinds drop column if exists ledger_merge;
