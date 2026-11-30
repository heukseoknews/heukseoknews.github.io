-- 흑석일보 활동 점수(EXP)·등급 (0007)
-- 실행: Supabase 대시보드 → SQL Editor → 새 쿼리 탭에 이 파일 전체를 붙여 넣고 Run(0001 을 먼저 적용한 뒤). 여러 번 실행해도 결과가 같다(멱등, 설정값은 덮어쓰지 않는다).
-- 절차: docs/auth-runbook.md 2-6장. 사양·변경 이력: docs/gamification.md. 롤백 검증용 SQL: supabase/checks/0007_exp_check.sql(적용 후, 아무것도 남기지 않음).
--
-- 무엇이 생기나
--   설정(private 스키마, 사용자 권한 없음 — 바꾸려면 SQL Editor 에서 update)
--     private.exp_settings  level_base 8(레벨 1→2 필요 점수) · level_step 3(레벨마다 늘어나는 폭) · ranks 8(직급 수) · tiers 5(직급당 단계 수) · streak_every 7(연속 보너스 주기)
--                           레벨 n → n+1 필요 점수 = level_base + level_step × (n-1). 최고 레벨 = ranks × tiers(40). lib/exp.ts 의 상수와 같아야 한다(tests/exp.test.ts 가 비교).
--     private.exp_kinds    적립 종류(kind)별 점수·하루 한도: checkin(+10, 하루 10) · streak_bonus(+20, 하루 20).
--                           2·3단계(기사 클릭·채팅 공유)는 여기에 행만 더하고 private.exp_grant 를 부른다. 같은 기사 하루 1회 확인용 표(exp_refs)는 그 단계에서 새 마이그레이션으로 더한다.
--   사용자 표(RLS: 본인 행 읽기만, 쓰기 GRANT 없음 — 함수로만 쓴다)
--     public.exp_totals  사용자당 1행: 누적 점수 total · 연속 출석 streak · 마지막 출석일 last_checkin(한국 날짜)
--     public.exp_daily   (사용자, 한국 날짜, kind)별 하루 합산. 400일 지난 행은 적립할 때 지운다(사용자당 상한 ≈ 401일 × kind 수)
--     public.exp_ledger  최근 적립 내역: 사용자당 최근 50건만 남긴다
--   함수
--     private.exp_checkin_at(uid, 시각)  출석 처리 본체. 시각을 인자로 받는다 → 시각을 바꿔 가며 검증(supabase/checks/0007_exp_check.sql). 아무에게도 실행 권한 없음
--     private.exp_grant(uid, kind, 시각) 적립 한 번(하루 한도 적용). 아무에게도 실행 권한 없음
--     public.exp_checkin()   출석 — 인자 없음. 서버 now() 로 위 본체를 부른다. 클라이언트 시각·점수는 받지 않는다
--     public.exp_me()        본인의 점수·레벨·연속일·오늘 출석 여부·최근 내역(버튼 상태는 이 값으로 정한다)
--     public.member_levels(uuid[])  공개 조회 전용: (user_id, level) 만 돌려준다(점수·연속·날짜 없음). 한 번에 200명까지
--   날짜 판정: (시각 at time zone 'Asia/Seoul')::date. 하루 1회·연속·보너스는 모두 이 한국 날짜 기준.
--   연속 출석: 어제(한국 날짜) 출석했으면 +1, 아니면 1부터. 연속일이 7·14·21… 의 배수가 되는 날 +20(그날 합계 +30). 하루라도 빠지면 0 으로 돌아간다(exp_me 의 streak 은 빠진 뒤 0 으로 보인다).
--   오류(0002 와 같은 방식): PT401 not_signed_in · PT403 not_allowed(아이디 계정 아님·비밀번호 변경 전) · PT422 too_many(member_levels 200명 초과)
--   EXP·레벨은 순위·★·섞은 점수·피드백·라벨과 무관하다. 어떤 점수 계산에도 쓰지 않는다.
-- 바뀌지 않는 것: 0001~0006 의 표·정책·함수.

begin;

-- 0001 이 먼저 적용됐는지 확인(없으면 여기서 멈추고 전체 취소)
do $$
begin
  if to_regclass('public.profiles') is null or to_regprocedure('private.password_ready()') is null then
    raise exception '0001_init.sql 을 먼저 적용하세요(profiles 표·private.password_ready 함수가 없습니다)';
  end if;
end $$;

-- ───────────────────────── 설정(private) ─────────────────────────
create table if not exists private.exp_settings (
  key   text primary key check (key ~ '^[a-z_]{1,32}$'),
  value int  not null check (value between 1 and 100000)
);
insert into private.exp_settings (key, value) values
  ('level_base', 8), ('level_step', 3), ('ranks', 8), ('tiers', 5), ('streak_every', 7)
on conflict (key) do nothing;

create table if not exists private.exp_kinds (
  kind      text    primary key check (kind ~ '^[a-z_]{1,32}$'),
  points    int     not null check (points between 1 and 1000),                 -- 한 번 적립 점수
  daily_cap int     not null check (daily_cap >= points),                       -- 한국 날짜 하루 최대 점수(이 kind 합계)
  enabled   boolean not null default true
);
insert into private.exp_kinds (kind, points, daily_cap) values
  ('checkin', 10, 10), ('streak_bonus', 20, 20)
on conflict (kind) do nothing;

alter table private.exp_settings enable row level security;
alter table private.exp_kinds    enable row level security;
revoke all on table private.exp_settings, private.exp_kinds from public, anon, authenticated;

-- ───────────────────────── 사용자 표 ─────────────────────────
create table if not exists public.exp_totals (
  user_id      uuid        primary key references auth.users(id) on delete cascade,   -- 계정을 지우면 함께 지워진다
  total        int         not null default 0 check (total between 0 and 1000000000),
  streak       int         not null default 0 check (streak >= 0),
  last_checkin date,
  updated_at   timestamptz not null default now()
);

create table if not exists public.exp_daily (
  user_id uuid not null references auth.users(id) on delete cascade,
  day     date not null,                                                             -- 한국 날짜
  kind    text not null references private.exp_kinds(kind) on update cascade,
  points  int  not null check (points >= 0),
  n       int  not null check (n >= 0),
  primary key (user_id, day, kind)
);

create table if not exists public.exp_ledger (
  id         bigint      generated always as identity primary key,
  user_id    uuid        not null references auth.users(id) on delete cascade,
  day        date        not null,
  kind       text        not null,
  points     int         not null check (points > 0),
  created_at timestamptz not null
);
create index if not exists exp_ledger_user_idx on public.exp_ledger (user_id, id desc);

alter table public.exp_totals enable row level security;
alter table public.exp_daily  enable row level security;
alter table public.exp_ledger enable row level security;
revoke all on table public.exp_totals, public.exp_daily, public.exp_ledger from public, anon, authenticated;
grant select on table public.exp_totals, public.exp_daily, public.exp_ledger to authenticated;                 -- 읽기만(아래 정책이 본인 행으로 제한)
grant select, insert, update, delete on table public.exp_totals, public.exp_daily, public.exp_ledger to service_role;  -- 관리 스크립트(가명 내보내기)
do $$
begin
  execute format('revoke all on sequence %s from public, anon, authenticated', pg_get_serial_sequence('public.exp_ledger', 'id'));
end $$;

drop policy if exists "exp_totals: 본인 행 읽기" on public.exp_totals;
drop policy if exists "exp_daily: 본인 행 읽기"  on public.exp_daily;
drop policy if exists "exp_ledger: 본인 행 읽기" on public.exp_ledger;
create policy "exp_totals: 본인 행 읽기" on public.exp_totals for select to authenticated
  using ((select auth.uid()) = user_id and (select private.password_ready()));
create policy "exp_daily: 본인 행 읽기"  on public.exp_daily  for select to authenticated
  using ((select auth.uid()) = user_id and (select private.password_ready()));
create policy "exp_ledger: 본인 행 읽기" on public.exp_ledger for select to authenticated
  using ((select auth.uid()) = user_id and (select private.password_ready()));
-- insert·update·delete 정책은 만들지 않는다(GRANT 도 없음 → 직접 쓰기는 42501)

-- ───────────────────────── 내부 함수(private, 실행 권한 없음) ─────────────────────────
create or replace function private.exp_setting(p_key text) returns int
  language plpgsql stable set search_path = '' as $$
declare v int;
begin
  select s.value into v from private.exp_settings s where s.key = p_key;
  if v is null then
    raise exception 'exp_settings 에 % 가 없습니다', p_key;
  end if;
  return v;
end $$;

-- 한국 날짜
create or replace function private.exp_day(p_at timestamptz) returns date
  language sql immutable set search_path = '' as $$
  select (p_at at time zone 'Asia/Seoul')::date
$$;

-- 누적 점수 → 레벨(1~최고), 그 레벨 시작 누적 점수, 다음 레벨 시작 누적 점수(최고 레벨이면 null)
create or replace function private.exp_level_info(p_total int, out lvl int, out floor_exp int, out next_exp int)
  language plpgsql stable set search_path = '' as $$
declare
  base  int := private.exp_setting('level_base');
  stp   int := private.exp_setting('level_step');
  maxlv int := private.exp_setting('ranks') * private.exp_setting('tiers');
  need  int;
begin
  lvl := 1; floor_exp := 0; need := base;
  while lvl < maxlv and coalesce(p_total, 0) >= floor_exp + need loop
    floor_exp := floor_exp + need;
    lvl := lvl + 1;
    need := base + stp * (lvl - 1);
  end loop;
  next_exp := case when lvl < maxlv then floor_exp + need else null end;
end $$;

create or replace function private.exp_level(p_total int) returns int
  language sql stable set search_path = '' as $$
  select i.lvl from private.exp_level_info(p_total) i
$$;

-- 적립 한 번: 하루(한국 날짜) kind 한도까지만. 적립한 점수를 돌려준다(한도에 막히면 0)
create or replace function private.exp_grant(p_uid uuid, p_kind text, p_at timestamptz) returns int
  language plpgsql security definer set search_path = '' as $$
declare
  k    private.exp_kinds%rowtype;
  d    date := private.exp_day(p_at);
  used int;
  g    int;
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
  insert into public.exp_ledger (user_id, day, kind, points, created_at) values (p_uid, d, p_kind, g, p_at);
  insert into public.exp_totals (user_id, total) values (p_uid, g)
  on conflict (user_id) do update set total = public.exp_totals.total + excluded.total, updated_at = now();
  -- 행 수 상한: 하루 합산은 400일, 내역은 최근 50건만 남긴다
  delete from public.exp_daily e where e.user_id = p_uid and e.day < d - 400;
  delete from public.exp_ledger l where l.user_id = p_uid
     and l.id not in (select x.id from public.exp_ledger x where x.user_id = p_uid order by x.id desc limit 50);
  return g;
end $$;

-- 본인 상태(화면용). 연속일은 어제까지 이어지지 않았으면 0 으로 보인다
create or replace function private.exp_state(p_uid uuid, p_at timestamptz) returns jsonb
  language plpgsql security definer set search_path = '' as $$
declare
  t    public.exp_totals%rowtype;
  d    date := private.exp_day(p_at);
  inf  record;
  rec  jsonb;
begin
  select * into t from public.exp_totals x where x.user_id = p_uid;
  select * into inf from private.exp_level_info(coalesce(t.total, 0));
  select coalesce(jsonb_agg(jsonb_build_object('day', l.day, 'kind', l.kind, 'points', l.points, 'at', l.created_at) order by l.id desc), '[]'::jsonb)
    into rec
    from (select * from public.exp_ledger x where x.user_id = p_uid order by x.id desc limit 20) l;
  return jsonb_build_object(
    'total', coalesce(t.total, 0),
    'level', inf.lvl,
    'floor', inf.floor_exp,
    'next', inf.next_exp,
    'streak', case when t.last_checkin is not null and t.last_checkin >= d - 1 then t.streak else 0 end,
    'checked_today', coalesce(t.last_checkin = d, false),
    'today', d,
    'recent', rec);
end $$;

-- 출석 본체(시각을 인자로). 같은 한국 날짜의 두 번째 호출은 점수 없이 already=true
create or replace function private.exp_checkin_at(p_uid uuid, p_at timestamptz) returns jsonb
  language plpgsql security definer set search_path = '' as $$
declare
  t   public.exp_totals%rowtype;
  d   date := private.exp_day(p_at);
  s   int;
  g   int;
  b   int := 0;
begin
  perform pg_advisory_xact_lock(hashtext('heukseok.exp:' || p_uid::text));
  insert into public.exp_totals (user_id) values (p_uid) on conflict (user_id) do nothing;
  select * into t from public.exp_totals x where x.user_id = p_uid for update;
  if t.last_checkin is not null and t.last_checkin >= d then
    return private.exp_state(p_uid, p_at) || jsonb_build_object('already', true, 'granted', 0, 'bonus', 0);
  end if;
  s := case when t.last_checkin = d - 1 then t.streak + 1 else 1 end;
  update public.exp_totals x set streak = s, last_checkin = d, updated_at = now() where x.user_id = p_uid;
  g := private.exp_grant(p_uid, 'checkin', p_at);
  if s % private.exp_setting('streak_every') = 0 then
    b := private.exp_grant(p_uid, 'streak_bonus', p_at);
  end if;
  return private.exp_state(p_uid, p_at) || jsonb_build_object('already', false, 'granted', g + b, 'bonus', b);
end $$;

revoke execute on function
  private.exp_setting(text), private.exp_day(timestamptz), private.exp_level_info(int), private.exp_level(int),
  private.exp_grant(uuid, text, timestamptz), private.exp_state(uuid, timestamptz), private.exp_checkin_at(uuid, timestamptz)
  from public, anon, authenticated;

-- ───────────────────────── 공개 함수(public, authenticated 만) ─────────────────────────
-- 출석: 인자 없음. 날짜는 서버 시계(now())로만 정한다
create or replace function public.exp_checkin() returns jsonb
  language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid());
begin
  if uid is null then
    raise sqlstate 'PT401' using message = 'not_signed_in';
  end if;
  if not private.password_ready() then
    raise sqlstate 'PT403' using message = 'not_allowed';
  end if;
  return private.exp_checkin_at(uid, now());
end $$;

-- 내 상태
create or replace function public.exp_me() returns jsonb
  language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid());
begin
  if uid is null then
    raise sqlstate 'PT401' using message = 'not_signed_in';
  end if;
  if not private.password_ready() then
    raise sqlstate 'PT403' using message = 'not_allowed';
  end if;
  return private.exp_state(uid, now());
end $$;

-- 공개 조회: 계정 id 목록 → (id, level). 점수·연속·날짜·이름은 내놓지 않는다. 프로필이 없는 id 는 돌려주지 않는다
create or replace function public.member_levels(p_ids uuid[]) returns table (user_id uuid, level int)
  language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if (select auth.uid()) is null then
    raise sqlstate 'PT401' using message = 'not_signed_in';
  end if;
  if not private.password_ready() then
    raise sqlstate 'PT403' using message = 'not_allowed';
  end if;
  if p_ids is null then
    return;
  end if;
  if cardinality(p_ids) > 200 then
    raise sqlstate 'PT422' using message = 'too_many';
  end if;
  return query
    select p.user_id, private.exp_level(coalesce(t.total, 0))
      from public.profiles p
      left join public.exp_totals t on t.user_id = p.user_id
     where p.user_id = any (p_ids);
end $$;

revoke all on function public.exp_checkin(), public.exp_me(), public.member_levels(uuid[]) from public, anon, authenticated;
grant execute on function public.exp_checkin(), public.exp_me(), public.member_levels(uuid[]) to authenticated;

-- Realtime 발행에는 넣지 않는다. 혹시 들어 있으면 뺀다
do $$
declare t text;
begin
  foreach t in array array['exp_totals', 'exp_daily', 'exp_ledger'] loop
    if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime drop table public.%I', t);
    end if;
  end loop;
end $$;

commit;

-- ───────────────────────── 확인 쿼리(따로 실행) ─────────────────────────
-- 1) 표 권한: authenticated 는 SELECT 만, service_role 은 4작업, anon 줄 없음
-- select table_name, grantee, string_agg(privilege_type, ',' order by privilege_type) from information_schema.role_table_grants
--  where table_schema = 'public' and table_name like 'exp\_%' and grantee in ('anon','authenticated','service_role') group by 1, 2 order by 1, 2;
-- 2) 함수 실행 권한: exp_checkin·exp_me·member_levels 각각 authenticated(+ postgres 등). anon·PUBLIC 없음
-- select routine_name, grantee from information_schema.routine_privileges
--  where routine_schema = 'public' and routine_name in ('exp_checkin','exp_me','member_levels') order by 1, 2;
-- 3) RLS 켜짐(세 표 true), 정책 3개(모두 SELECT)
-- select tablename, rowsecurity from pg_tables where schemaname = 'public' and tablename like 'exp\_%';
-- select tablename, policyname, cmd from pg_policies where schemaname = 'public' and tablename like 'exp\_%' order by 1;
-- 4) 설정값
-- select * from private.exp_settings order by key;  select * from private.exp_kinds order by kind;

-- ───────────────────────── 되돌리기(필요할 때만, 따로 실행) ─────────────────────────
-- 모든 활동 점수 기록이 지워진다. 화면은 함수가 없어도 점수 영역만 '준비 중'으로 두고 동작한다.
-- drop function if exists public.exp_checkin(), public.exp_me(), public.member_levels(uuid[]);
-- drop function if exists private.exp_checkin_at(uuid, timestamptz), private.exp_state(uuid, timestamptz), private.exp_grant(uuid, text, timestamptz),
--   private.exp_level(int), private.exp_level_info(int), private.exp_day(timestamptz), private.exp_setting(text);
-- drop table if exists public.exp_ledger, public.exp_daily, public.exp_totals;
-- drop table if exists private.exp_kinds, private.exp_settings;
