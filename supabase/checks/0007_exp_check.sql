-- 활동 점수(0007) 롤백 검증: 자정 경계·연속 출석·끊김·하루 한도·레벨 경계·권한을 운영 DB 에서 확인한다. 아무것도 남기지 않는다.
-- 실행(관리자, 0007 적용 뒤): Supabase 대시보드 → SQL Editor → 새 쿼리 탭에 이 파일 전체를 붙여 넣고 Run.
--   - 통과하면 'PASS (N건) — 롤백됨' 오류 메시지가 보인다(검증이 끝나면 일부러 오류를 내서 트랜잭션을 되돌린다. BEGIN … ROLLBACK 과 이중 안전장치).
--   - 실패하면 'FAIL: <항목>' 이 보인다. 그 문장만 공유하면 된다(비밀·개인 정보 없음).
-- 무엇을 건드리나: 시험 전용 가짜 계정(이메일 없는 auth.users 행, 이 트랜잭션 안에서만 존재)을 만들어 쓴다. 가짜 계정을 만들 수 없을 때만 실제 계정 하나의 exp 행을 이 트랜잭션 안에서 지우고 쓴다(롤백으로 원래대로). 시험용 kind 'zz_test' 도 롤백으로 사라진다.
--   적립 시각은 private.exp_checkin_at(uid, 시각) 에 직접 넘긴다(2030-01-01 부터의 가상 날짜). 실제 now()·다른 사용자·설정값은 바꾸지 않는다.
-- 저장소 밖 검증(verify.mjs)은 anon·본인·타인 접근을, 이 파일은 날짜 로직을 맡는다. docs/gamification.md 5장.

begin;

create temp sequence if not exists chk_n;
create or replace function pg_temp.chk(ok boolean, label text) returns void language plpgsql as $f$
begin
  if ok is not true then
    raise exception 'FAIL: %', label;
  end if;
  perform nextval('pg_temp.chk_n');
end $f$;
-- 가상 한국 시각: day = 2030-01-01 + 일수, hhmmss = 'HH:MM:SS'(한국 시간)
create or replace function pg_temp.kst(day int, hhmmss text) returns timestamptz language sql as $f$
  select ((date '2030-01-01' + day)::text || ' ' || hhmmss || '+09')::timestamptz
$f$;

do $$
declare
  u   uuid;
  r   jsonb;
  i   int;
  g   int;
  tot int;
begin
  -- 시험 전용 가짜 계정(이메일 없음 → 프로필은 안 만들어지고 로그인도 불가). 롤백으로 사라지므로 실제 계정의 행·락을 건드리지 않는다.
  u := gen_random_uuid();
  begin
    insert into auth.users (id) values (u);
  exception when others then
    -- 가짜 계정을 못 만들면(Auth 쪽 제약이 다를 때) 실제 계정 하나를 빌려 쓴다: 이 트랜잭션 안에서만 exp 행을 지우고 롤백으로 되돌림
    select p.user_id into u from public.profiles p order by p.user_id limit 1;
    perform pg_temp.chk(u is not null, '시험용 계정을 만들 수 없고 빌릴 프로필도 없음');
    delete from public.exp_ledger where user_id = u;
    delete from public.exp_daily  where user_id = u;
    delete from public.exp_totals where user_id = u;
  end;

  -- ── 1. 자정 경계(한국 시간) ──
  r := private.exp_checkin_at(u, pg_temp.kst(0, '23:59:00'));
  perform pg_temp.chk((r->>'already')::boolean = false and (r->>'granted')::int = 10 and (r->>'streak')::int = 1 and (r->>'total')::int = 10, '1-1 23:59 첫 출석 +10, 연속 1');
  r := private.exp_checkin_at(u, pg_temp.kst(0, '23:59:59'));
  perform pg_temp.chk((r->>'already')::boolean and (r->>'granted')::int = 0 and (r->>'total')::int = 10, '1-2 같은 날 23:59:59 두 번째는 점수 없음(하루 1회)');
  r := private.exp_checkin_at(u, pg_temp.kst(1, '00:00:00'));
  perform pg_temp.chk(not (r->>'already')::boolean and (r->>'granted')::int = 10 and (r->>'streak')::int = 2 and (r->>'total')::int = 20, '1-3 다음 날 00:00:00 에 초기화되어 +10, 연속 2');
  -- UTC 로 적은 경계: 14:59:59Z = 한국 23:59:59(같은 날), 15:00:00Z = 한국 00:00:00(다음 날)
  r := private.exp_checkin_at(u, '2030-01-02 14:59:59+00');
  perform pg_temp.chk((r->>'already')::boolean and (r->>'total')::int = 20, '1-4 UTC 14:59:59 = 한국 23:59:59 → 아직 같은 날');
  r := private.exp_checkin_at(u, '2030-01-02 15:00:00+00');
  perform pg_temp.chk(not (r->>'already')::boolean and (r->>'streak')::int = 3 and (r->>'total')::int = 30, '1-5 UTC 15:00:00 = 한국 00:00:00 → 다음 날 출석, 연속 3');
  r := private.exp_state(u, pg_temp.kst(2, '12:00:00'));
  perform pg_temp.chk((r->>'checked_today')::boolean, '1-6 출석한 날 상태는 checked_today');
  r := private.exp_state(u, pg_temp.kst(3, '00:00:00'));
  perform pg_temp.chk(not (r->>'checked_today')::boolean and (r->>'streak')::int = 3, '1-7 다음 날 0시: 버튼 다시 활성, 연속은 아직 3(어제 출석)');

  -- ── 2. 7일째 보너스(+20, 그날 합계 +30) ──
  for i in 3..5 loop
    r := private.exp_checkin_at(u, pg_temp.kst(i, '12:00:00'));
    perform pg_temp.chk((r->>'granted')::int = 10 and (r->>'bonus')::int = 0 and (r->>'streak')::int = i + 1, format('2-1 연속 %s일째 +10, 보너스 없음', i + 1));
  end loop;
  r := private.exp_checkin_at(u, pg_temp.kst(6, '12:00:00'));
  perform pg_temp.chk((r->>'streak')::int = 7 and (r->>'granted')::int = 30 and (r->>'bonus')::int = 20 and (r->>'total')::int = 90, '2-2 연속 7일째 +10 +20 = +30, 누적 90');
  r := private.exp_checkin_at(u, pg_temp.kst(7, '12:00:00'));
  perform pg_temp.chk((r->>'streak')::int = 8 and (r->>'granted')::int = 10 and (r->>'total')::int = 100, '2-3 8일째는 +10(보너스는 7일마다)');

  -- ── 3. 끊김: 하루(1/9)를 빠지면 연속 0 ──
  r := private.exp_state(u, pg_temp.kst(8, '23:59:59'));
  perform pg_temp.chk((r->>'streak')::int = 8 and not (r->>'checked_today')::boolean, '3-1 빠진 첫날 마감 전까지 연속 8 유지(아직 출석 가능)');
  r := private.exp_state(u, pg_temp.kst(9, '00:00:00'));
  perform pg_temp.chk((r->>'streak')::int = 0, '3-2 하루를 빠지면 화면의 연속은 0');
  r := private.exp_checkin_at(u, pg_temp.kst(9, '12:00:00'));
  perform pg_temp.chk((r->>'streak')::int = 1 and (r->>'granted')::int = 10 and (r->>'bonus')::int = 0 and (r->>'total')::int = 110, '3-3 끊긴 뒤 첫 출석은 연속 1, +10');

  -- ── 4. 14일째 보너스(끊긴 뒤 새로 센 연속이 7·14일) ──
  for i in 10..21 loop            -- 연속 2~13일째
    r := private.exp_checkin_at(u, pg_temp.kst(i, '08:00:00'));
    g := (r->>'streak')::int;
    perform pg_temp.chk(g = i - 8 and (r->>'granted')::int = case when g = 7 then 30 else 10 end, format('4-1 연속 %s일째 점수', g));
  end loop;
  r := private.exp_checkin_at(u, pg_temp.kst(22, '08:00:00'));
  perform pg_temp.chk((r->>'streak')::int = 14 and (r->>'granted')::int = 30 and (r->>'bonus')::int = 20, '4-2 연속 14일째도 +30');
  select total into tot from public.exp_totals where user_id = u;
  -- 합계: 110 + (연속 2~14일째 13번 × 10) + 보너스 2번 × 20 = 280
  perform pg_temp.chk(tot = 280, '4-3 누적 280 = 110 + 13×10 + 보너스 2×20');
  perform pg_temp.chk((select count(*) from public.exp_ledger where user_id = u) <= 50, '4-4 내역은 최근 50건 이하');

  -- ── 5. 하루 한도(시험용 kind: 1점씩, 하루 3점) ──
  insert into private.exp_kinds (kind, points, daily_cap) values ('zz_test', 1, 3);
  for i in 9..11 loop
    g := private.exp_grant(u, 'zz_test', pg_temp.kst(30, lpad(i::text, 2, '0') || ':00:00'));
    perform pg_temp.chk(g = 1, '5-1 한도 안에서는 1점씩');
  end loop;
  for i in 1..2 loop
    g := private.exp_grant(u, 'zz_test', pg_temp.kst(30, '23:59:59'));
    perform pg_temp.chk(g = 0, '5-2 하루 한도(3점) 넘으면 0점');
  end loop;
  perform pg_temp.chk((select points from public.exp_daily where user_id = u and kind = 'zz_test' and day = date '2030-01-31') = 3, '5-3 하루 합산 3점');
  perform pg_temp.chk(private.exp_grant(u, 'zz_test', pg_temp.kst(31, '00:00:00')) = 1, '5-4 한국 자정 이후 한도 초기화');
  begin
    perform private.exp_grant(u, 'no_such_kind', pg_temp.kst(31, '01:00:00'));
    perform pg_temp.chk(false, '5-5 없는 kind 는 거절돼야 함');
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;
  perform pg_temp.chk(true, '5-5 없는 kind 거절');

  -- ── 6. 행 수 상한: 내역 50건·하루 합산 400일 ──
  for i in 100..170 loop
    perform private.exp_grant(u, 'zz_test', pg_temp.kst(i, '09:00:00'));
  end loop;
  perform pg_temp.chk((select count(*) from public.exp_ledger where user_id = u) = 50, '6-1 내역은 최근 50건만 남음');
  perform pg_temp.chk((select min(day) from public.exp_ledger where user_id = u) > date '2030-01-01' + 100, '6-2 남은 내역은 최근 것');
  perform private.exp_grant(u, 'zz_test', pg_temp.kst(600, '09:00:00'));
  perform pg_temp.chk((select count(*) from public.exp_daily where user_id = u and day < date '2030-01-01' + 200) = 0, '6-3 400일 지난 하루 합산 행은 지워짐');

  -- ── 7. 레벨 경계(40레벨 = 10티어 × 4단계, 필요 점수 8 + 3×(n−1)). 티어·단계 이름은 화면이 레벨 숫자로 붙이므로 서버는 레벨 숫자만 확인 ──
  perform pg_temp.chk(private.exp_level(0) = 1 and private.exp_level(7) = 1 and private.exp_level(8) = 2, '7-1 Lv1→2 는 8점');
  perform pg_temp.chk(private.exp_level(49) = 4 and private.exp_level(50) = 5, '7-2 브론즈 시작(Lv5) = 50');
  perform pg_temp.chk(private.exp_level(147) = 8 and private.exp_level(148) = 9, '7-3 실버 시작(Lv9) = 148');
  perform pg_temp.chk(private.exp_level(293) = 12 and private.exp_level(294) = 13, '7-4 골드 시작(Lv13) = 294');
  perform pg_temp.chk(private.exp_level(487) = 16 and private.exp_level(488) = 17, '7-5 플래티넘 시작(Lv17) = 488');
  perform pg_temp.chk(private.exp_level(729) = 20 and private.exp_level(730) = 21, '7-6 에메랄드 시작(Lv21) = 730');
  perform pg_temp.chk(private.exp_level(1019) = 24 and private.exp_level(1020) = 25, '7-7 다이아몬드 시작(Lv25) = 1020');
  perform pg_temp.chk(private.exp_level(1357) = 28 and private.exp_level(1358) = 29, '7-8 마스터 시작(Lv29) = 1358');
  perform pg_temp.chk(private.exp_level(1743) = 32 and private.exp_level(1744) = 33, '7-8b 그랜드마스터 시작(Lv33) = 1744');
  perform pg_temp.chk(private.exp_level(2177) = 36 and private.exp_level(2178) = 37, '7-8c 챌린저 시작(Lv37) = 2178');
  perform pg_temp.chk(private.exp_level(2534) = 39 and private.exp_level(2535) = 40 and private.exp_level(1000000) = 40, '7-9 최고 Lv40 = 2535, 이후 점수는 쌓여도 레벨 그대로');
  perform pg_temp.chk((select next_exp is null and floor_exp = 2535 from private.exp_level_info(5000)), '7-10 최고 레벨은 다음 단계 없음');

  -- ── 8. 권한·구조 ──
  perform pg_temp.chk((select pronargs from pg_proc where oid = 'public.exp_checkin()'::regprocedure) = 0, '8-1 exp_checkin 은 인자가 없음(클라이언트 시각·점수를 받지 않음)');
  perform pg_temp.chk(pg_get_function_result('public.member_levels(uuid[])'::regprocedure) = 'TABLE(user_id uuid, level integer)', '8-2 공개 조회는 (user_id, level) 만 돌려줌');
  perform pg_temp.chk(has_function_privilege('authenticated', 'public.exp_checkin()', 'execute')
                  and has_function_privilege('authenticated', 'public.exp_me()', 'execute')
                  and has_function_privilege('authenticated', 'public.member_levels(uuid[])', 'execute'), '8-3 로그인 사용자는 세 함수 실행 가능');
  perform pg_temp.chk(not has_function_privilege('anon', 'public.exp_checkin()', 'execute')
                  and not has_function_privilege('anon', 'public.exp_me()', 'execute')
                  and not has_function_privilege('anon', 'public.member_levels(uuid[])', 'execute'), '8-4 anon 은 세 함수 실행 불가');
  perform pg_temp.chk(not has_function_privilege('authenticated', 'private.exp_checkin_at(uuid, timestamptz)', 'execute')
                  and not has_function_privilege('authenticated', 'private.exp_grant(uuid, text, timestamptz)', 'execute')
                  and not has_function_privilege('anon', 'private.exp_checkin_at(uuid, timestamptz)', 'execute'), '8-5 시각을 받는 내부 함수는 사용자 실행 불가');
  perform pg_temp.chk(not exists (
    select 1 from pg_proc f join pg_namespace n on n.oid = f.pronamespace
     where n.nspname = 'private' and f.proname like 'exp\_%'
       and (has_function_privilege('anon', f.oid, 'execute') or has_function_privilege('authenticated', f.oid, 'execute'))), '8-5b private 의 exp_ 함수 전부: anon·authenticated 실행 불가');
  perform pg_temp.chk((select count(*) from pg_proc f join pg_namespace n on n.oid = f.pronamespace
     where n.nspname = 'public' and f.proname in ('exp_checkin', 'exp_me', 'member_levels') and f.prosecdef
       and f.proconfig::text like '%search_path=%') = 3, '8-5c 공개 함수 3개는 SECURITY DEFINER + search_path 고정');
  perform pg_temp.chk(not has_table_privilege('authenticated', 'public.exp_totals', 'insert')
                  and not has_table_privilege('authenticated', 'public.exp_totals', 'update')
                  and not has_table_privilege('authenticated', 'public.exp_daily', 'insert')
                  and not has_table_privilege('authenticated', 'public.exp_ledger', 'delete')
                  and has_table_privilege('authenticated', 'public.exp_totals', 'select'), '8-6 사용자는 표를 읽기만(직접 쓰기 없음)');
  perform pg_temp.chk(not has_table_privilege('anon', 'public.exp_totals', 'select')
                  and not has_table_privilege('anon', 'public.exp_daily', 'select')
                  and not has_table_privilege('anon', 'public.exp_ledger', 'select'), '8-7 anon 은 표 권한 없음');
  perform pg_temp.chk((select count(*) from pg_tables where schemaname = 'public' and tablename in ('exp_totals', 'exp_daily', 'exp_ledger') and rowsecurity) = 3, '8-8 세 표 RLS 켜짐');
  perform pg_temp.chk((select count(*) from pg_policies where schemaname = 'public' and tablename in ('exp_totals', 'exp_daily', 'exp_ledger') and cmd = 'SELECT') = 3
                  and (select count(*) from pg_policies where schemaname = 'public' and tablename in ('exp_totals', 'exp_daily', 'exp_ledger') and cmd <> 'SELECT') = 0, '8-9 정책은 읽기 3개뿐');
  perform pg_temp.chk(not has_table_privilege('authenticated', 'private.exp_settings', 'select') and not has_table_privilege('authenticated', 'private.exp_kinds', 'select'), '8-10 설정 표는 사용자 권한 없음');

  -- 끝: 항상 오류로 끝내 트랜잭션을 되돌린다(아무것도 남지 않음)
  raise exception 'PASS (%건) — 롤백됨', currval('pg_temp.chk_n');
end $$;

rollback;
