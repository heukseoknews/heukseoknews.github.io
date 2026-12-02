-- 0008 적용 전 점검(읽기 전용): 운영 DB 의 chat_send·exp_grant·exp_state 가 저장소의 0004·0007 과 같은지 본다. 아무것도 바꾸지 않는다.
-- 실행(관리자): Supabase 대시보드 → SQL Editor → 새 쿼리 탭에 이 파일 전체를 붙여 넣고 Run. 결과 표 한 개(항목 · 값 · 기대)가 나온다.
--   - 'same' 줄이 모두 true 이면 0008 이 교체하려는 함수가 운영에서도 저장소의 0004·0007 그대로라는 뜻이다. false 이면 0008 을 적용하지 말고 이 표를 알려 달라(누가 손으로 고쳤거나 적용 순서가 다른 것).
--   - body_md5 는 함수 본문(prosrc)의 md5, 기대값은 저장소 파일의 본문(첫 $$ 와 둘째 $$ 사이)의 md5 다. 파일을 붙여 넣을 때 줄바꿈·공백이 바뀌면 달라질 수 있으니
--     false 가 나오면 prosrc 를 직접 비교해 달라(select prosrc from pg_proc where oid = 'public.chat_send(text, jsonb)'::regprocedure).
--   - 0008 적용 뒤에는 같은 쿼리의 '0008 반영' 줄이 true 가 된다(적용 뒤 확인용).

with f as (
  select 'chat_send' as name, p.* from pg_proc p where p.oid = 'public.chat_send(text, jsonb)'::regprocedure
  union all select 'exp_grant', p.* from pg_proc p where p.oid = to_regprocedure('private.exp_grant(uuid, text, timestamptz)')
  union all select 'exp_state', p.* from pg_proc p where p.oid = to_regprocedure('private.exp_state(uuid, timestamptz)')
), rows_ as (
  select 1 as o, 'chat_send same as 0004' as item, (md5(replace(prosrc, chr(13), '')) = '5770bd6a9144404b80baad6e61b228c2')::text as value, 'true' as expected from f where name = 'chat_send'
  union all select 2, 'chat_send 0008 반영(적용 뒤)', (md5(replace(prosrc, chr(13), '')) = 'eac4ec7801ccf46c9345153ff5e2e4b0')::text, '적용 전 false / 적용 뒤 true' from f where name = 'chat_send'
  union all select 3, 'chat_send body_md5', md5(replace(prosrc, chr(13), '')), '(참고)' from f where name = 'chat_send'
  union all select 4, 'chat_send security definer', prosecdef::text, 'true' from f where name = 'chat_send'
  union all select 5, 'chat_send search_path', coalesce(array_to_string(proconfig, ','), '(없음)'), 'search_path=""' from f where name = 'chat_send'
  union all select 6, 'chat_send 인자·반환', pg_get_function_identity_arguments(oid) || ' → ' || pg_get_function_result(oid), 'p_body text, p_article jsonb → jsonb' from f where name = 'chat_send'
  union all select 7, 'chat_send 실행 권한', 'anon=' || has_function_privilege('anon', oid, 'execute') || ' authenticated=' || has_function_privilege('authenticated', oid, 'execute'), 'anon=false authenticated=true' from f where name = 'chat_send'
  union all select 8, 'exp_grant same as 0007', (md5(replace(prosrc, chr(13), '')) = '7feff27d25ee337e2a6072880dcdceed')::text, 'true' from f where name = 'exp_grant'
  union all select 9, 'exp_grant 0008 반영(적용 뒤)', (md5(replace(prosrc, chr(13), '')) = '1a4a3c868e21a95637a93d21d3a8e0f9')::text, '적용 전 false / 적용 뒤 true' from f where name = 'exp_grant'
  union all select 10, 'exp_state same as 0007', (md5(replace(prosrc, chr(13), '')) = '36c7deadd6b02c3accecc686ae31d5bf')::text, 'true' from f where name = 'exp_state'
  union all select 11, 'exp_state 0008 반영(적용 뒤)', (md5(replace(prosrc, chr(13), '')) = 'f5704e766f22e449ed3651bca4381277')::text, '적용 전 false / 적용 뒤 true' from f where name = 'exp_state'
  union all select 12, 'exp_me 반환 타입', pg_get_function_result('public.exp_me()'::regprocedure), 'jsonb'
  union all select 13, 'exp_kinds(현재 설정)', coalesce((select string_agg(kind || ':' || points || '/' || daily_cap || case when enabled then '' else '(끔)' end, ' · ' order by kind) from private.exp_kinds), '(없음)'), 'checkin:10/10 · streak_bonus:20/20 (적용 뒤 click:1/10 · share:3/9 추가)'
  union all select 14, '채팅 글 수(참고)', (select count(*) from public.chat_messages)::text, '(참고)'
)
select item, value, expected from rows_ order by o;
