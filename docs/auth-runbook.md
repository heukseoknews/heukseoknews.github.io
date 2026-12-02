# 로그인 서버 실행 절차서(관리자용)

맥에서 위에서부터 한 단계씩 따라 하는 문서다. 설계 배경은 [auth-plan.md](auth-plan.md), 이 문서가 쓰는 파일은 다음과 같다.

| 파일 | 하는 일 |
|---|---|
| `supabase/migrations/0001_init.sql` | 표 3개·권한·트리거(SQL Editor 에 붙여 넣어 실행) |
| `scripts/admin/users.mjs` | 계정 관리: `check`·`create`·`reset-password`·`list`·`disable`·`enable` |
| `scripts/admin/verify.mjs` | 보안 자동 검증(임시 시험 계정을 만들고 검사한 뒤 지움) |
| `supabase/migrations/0007_exp.sql` · `supabase/checks/0007_exp_check.sql` | 활동 점수·등급(2-6장). 뒤의 것은 롤백으로 끝나는 날짜·권한 검증 SQL |
| `scripts/admin/exp.mjs` | 활동 점수 통계·가명 내보내기(docs/gamification.md) |
| `supabase/migrations/0008_exp_click_share.sql` · `supabase/checks/0008_precheck.sql` · `supabase/checks/0008_exp_click_share_check.sql` | 기사 클릭·채팅 공유 적립(2-7장). 점검은 적용 **전**(읽기 전용), 검증은 적용 뒤(롤백) |

## 0. 시작 전에 지킬 것

- **비밀 키·학번·비밀번호는 어디에도 붙여 넣지 않는다**: 저장소 파일, 커밋 메시지, 이슈, 대화창(Claude 포함), 스크린샷. 스크립트 출력에는 이 값들이 나오지 않게 만들어 두었다(출력을 그대로 공유해도 된다).
- 비밀 키와 계정 목록은 맥의 `~/.heukseok/` 폴더에만 둔다. 저장소 폴더 안에 두면 스크립트가 실행을 거절한다.
- 이 문서의 예시 값(`<프로젝트 ref>`, `kim`, `김가짜`, `00000000` 등)은 모두 가짜다.
- 모든 스크립트는 **기본이 모의 실행**이다. 화면에 '할 일'만 보여 주고 아무것도 바꾸지 않는다. 확인한 뒤 같은 명령에 `--apply` 를 붙여야 실제로 반영된다.

## 1. 맥 준비(처음 한 번)

### 1-1. 터미널을 열고 저장소로 이동

```sh
cd ~/dev/heukseoknews.github.io
git pull
node --version        # v20 이상이면 된다
```

### 1-2. 비밀 폴더 권한 확인

```sh
ls -la ~/.heukseok/
chmod 700 ~/.heukseok
chmod 600 ~/.heukseok/supabase.env ~/.heukseok/accounts.csv
```

`supabase.env` 는 한 줄이다(값은 대시보드 Settings → API Keys 의 secret 키 `admin_script`, `sb_secret_` 로 시작).

```
SUPABASE_SECRET_KEY=<비밀 키>
```

- 파일 위치를 바꾸고 싶으면 `export HEUKSEOK_SECRET_ENV=<다른 경로>`.
- 예전 JWT 방식 키(`eyJ…`)는 쓰지 않는다(스크립트가 거절). 대시보드 Settings → API Keys 에서 예전 키(anon·service_role)는 꺼 둔다.

### 1-3. 계정 목록 파일 `~/.heukseok/accounts.csv`

첫 줄은 열 이름, 그다음 한 사람이 한 줄이다(가짜 예시).

```
login_id,display_name,student_no
kim,김가짜,00000000
lee,이가짜,00000001
```

| 열 | 규칙 |
|---|---|
| `login_id` | 영문 소문자로 시작, 소문자·숫자·`_`·`-`·`.` 3~20자. 대문자로 적어도 소문자로 바뀐다 |
| `display_name` | 1~20자, 다른 사람과 겹치지 않게(댓글·채팅에 보일 이름) |
| `student_no` | 초기 비밀번호. 8자 이상(서버 최소 길이), 공백 없이, 아이디를 포함하지 않게 |

- 쉼표가 든 이름은 `"김, 가짜"` 처럼 큰따옴표로 감싼다. 엑셀에서 만들면 'CSV UTF-8' 로 저장한다.
- 다른 파일을 쓰려면 명령에 `--csv <경로>` 를 붙인다(파일 이름이 `accounts…csv` 이면 저장소 무시 목록에도 걸린다).

### 1-4. 터미널 변수(비밀 아님)

새 터미널 창을 열 때마다 한 번 입력한다.

```sh
export SUPABASE_URL=https://<프로젝트 ref>.supabase.co
export NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=<publishable 키>
```

- 둘 다 대시보드에서 찾는다: 프로젝트 URL 은 Settings → Data API(또는 프로젝트 홈의 'Project URL'), publishable 키(`sb_publishable_…`)는 Settings → API Keys.
- 이 두 값은 브라우저에 공개되는 값이라 비밀이 아니다. 그래도 저장소에는 쓰지 않는다(빌드 변수로 따로 넣는다, 12장).

## 2. SQL 적용

1. 대시보드 → 왼쪽 **SQL Editor** → **New query**.
2. 저장소의 `supabase/migrations/0001_init.sql` 을 텍스트 편집기로 열어 **전체를 복사**해 붙여 넣는다.
3. **Run**. 'Success. No rows returned' 가 나오면 된다. 경고 창('destructive operation')이 뜨면 내용(정책을 지웠다 다시 만드는 줄)을 확인하고 실행한다.
4. 여러 번 실행해도 결과가 같다. SQL 파일을 고친 뒤에도 같은 방법으로 다시 실행한다.

확인 쿼리(새 query 에 하나씩 붙여 Run):

```sql
select table_name, grantee, string_agg(privilege_type, ',' order by privilege_type)
  from information_schema.role_table_grants
 where table_schema = 'public' and grantee in ('anon','authenticated','service_role')
 group by 1, 2 order by 1, 2;
```

| table_name | grantee | 기대 |
|---|---|---|
| account_security | authenticated | SELECT |
| account_security | service_role | DELETE,INSERT,SELECT,UPDATE |
| profiles | authenticated | SELECT |
| profiles | service_role | DELETE,INSERT,SELECT,UPDATE |
| user_state | authenticated | DELETE,INSERT,SELECT,UPDATE |
| user_state | service_role | DELETE,INSERT,SELECT,UPDATE |

**anon 줄이 하나도 없어야 한다.** (다른 표가 더 있으면 그 표 줄은 무시)

```sql
select tablename, rowsecurity from pg_tables where schemaname = 'public';                    -- 세 표 모두 true
select tablename, policyname, cmd from pg_policies where schemaname = 'public' order by 1, 3; -- profiles 1, account_security 1, user_state 4
select event_object_table, trigger_name from information_schema.triggers
 where trigger_name in ('on_auth_user_created','on_auth_password_changed','user_state_touch','user_state_limits') order by 1, 2;
-- users: on_auth_password_changed, on_auth_user_created / user_state: user_state_limits, user_state_touch
```

주의: SQL Editor 는 관리자(`postgres`) 권한으로 돌아 RLS 를 무시한다. 여기서 표가 보인다고 사용자에게도 보이는 것이 아니다. 실제 사용자 권한 확인은 4장 자동 검증으로 한다.

## 2-1. 표시 이름 변경 SQL 적용(0002)

사용자가 마이페이지 → 계정에서 자기 표시 이름을 바꾸게 하는 서버 함수(`public.set_display_name`)와 열(`profiles.display_name_changed_at`)을 만든다. 0001 을 적용한 뒤에 한다. 사이트 화면은 이 SQL 보다 먼저 배포돼도 깨지지 않는다(저장할 때 '아직 준비 중' 한 줄만 보임).

1. 대시보드 → **SQL Editor** → **New query**(새 쿼리 탭. 0001 을 붙였던 탭을 다시 쓰지 않는다).
2. `supabase/migrations/0002_display_name.sql` **전체를 복사**해 붙여 넣고 **Run**. 'Success. No rows returned' 면 된다. 여러 번 실행해도 결과가 같다.
   - `0001_init.sql 을 먼저 적용하세요` 로 멈추면 2장을 먼저 한다.
3. 확인 쿼리(새 query 에 붙여 Run):

```sql
select grantee, privilege_type from information_schema.routine_privileges
 where routine_schema = 'public' and routine_name = 'set_display_name' order by 1;
-- authenticated EXECUTE (+ postgres 등 관리 역할). anon·PUBLIC 줄이 없어야 한다
```

4. 이어서 4장 `verify --apply` 를 돌린다. 2-1·4-1·5-1 번(표시 이름) 항목이 모두 ✓ 여야 한다.

되돌리기: 0002 파일 끝의 주석 두 줄(`drop function …`, `alter table … drop column …`)을 새 query 에 붙여 실행한다. 이미 바꾼 표시 이름은 그대로 남는다.

## 2-2. 채팅 SQL 적용(0003)

전체 채팅방(/chat/)의 표 `public.chat_messages` 와 서버 함수(`chat_send`·`chat_delete`·`chat_list`)를 만들고 Realtime 발행에 표를 넣는다. 0001·0002 를 적용한 뒤에 한다. 사이트 화면은 이 SQL 보다 먼저 배포돼도 깨지지 않는다(채팅 화면에 '채팅 준비 중입니다' 한 줄과 [다시 시도]만 보임).

1. 대시보드 → **SQL Editor** → **New query**(새 쿼리 탭).
2. `supabase/migrations/0003_chat.sql` **전체를 복사**해 붙여 넣고 **Run**. 'Success. No rows returned' 면 된다. 여러 번 실행해도 결과가 같다.
   - `0001_init.sql 을 먼저 적용하세요` 로 멈추면 2장을 먼저 한다.
   - 결과에 `supabase_realtime 발행이 없습니다` 알림이 보이면 아래 4번(Realtime 확인)을 본다.
3. 확인 쿼리(새 query 에 붙여 Run):

```sql
-- 표 권한: authenticated 는 SELECT 만, anon 줄이 없어야 한다
select grantee, string_agg(privilege_type, ',' order by privilege_type) from information_schema.role_table_grants
 where table_schema = 'public' and table_name = 'chat_messages' and grantee in ('anon','authenticated','service_role') group by 1;
-- 함수 실행 권한: chat_send·chat_delete·chat_list 각각 authenticated(+ postgres 등 관리 역할). anon·PUBLIC 없음
select routine_name, grantee from information_schema.routine_privileges
 where routine_schema = 'public' and routine_name in ('chat_send','chat_delete','chat_list') order by 1, 2;
```

4. **Realtime 이 켜졌는지** 확인(둘 다):
   - SQL: 아래가 한 줄(`public | chat_messages`)이면 발행에 들어간 것이다.

     ```sql
     select schemaname, tablename from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'chat_messages';
     ```

   - 대시보드 → **Database** → **Publications** → `supabase_realtime` 의 테이블 목록에 `chat_messages` 가 켜져 있다(또는 **Table Editor** → chat_messages → 오른쪽 위 **Realtime on**).
   - 화면에서: 두 기기(또는 창 두 개)로 /chat/ 을 열고 한쪽에서 글을 보내 다른 쪽에 새로 고침 없이 바로 보이면 된다. 방 위에 '연결 중'·'연결이 끊겨 다시 연결하는 중'이 계속 보이면 Realtime 설정을 다시 본다(그래도 글은 20초마다·탭을 다시 볼 때 보충된다).
   - Realtime 이벤트도 표의 읽기 정책(RLS)을 따른다: 로그아웃·비밀번호 변경 전 사용자에게는 새 글 이벤트가 가지 않는다.
5. 이어서 4장 `verify --apply` 를 돌린다. 2-2·4-2·5-2~5-5 번(채팅) 항목과 '10. 시험 계정의 채팅 글 함께 삭제'가 모두 ✓ 여야 한다.
   - verify 는 시험 계정으로 채팅 글 약 65건(분당 상한 확인용 60건 포함)을 실제 방에 올렸다가 계정과 함께 지운다. 그동안 /chat/ 을 열어 둔 친구에게는 잠깐 보였다가 사라진다 — 사람이 적은 시간에 돌린다.
6. 관리자 삭제 권한: 관리자 계정은 `profiles.is_admin = true` 여야 모든 글에 [삭제]가 보인다(Table Editor → profiles 에서 본인 행의 is_admin 을 켠다). 0005(2-4장)부터 **글 삭제는 관리자만** 된다.

보관 기간 정리(오래된 글 자동 삭제)는 아직 없다. 나중에 pg_cron 으로 N일 지난 글을 지우는 작업을 붙인다(0003 머리말 참고, `created_at` 인덱스 있음).

되돌리기: 0003 파일 끝의 주석 네 줄(발행에서 빼기·함수·표 지우기)을 새 query 에 붙여 실행한다. 채팅 글이 모두 지워지고 화면은 '채팅 준비 중입니다'로 돌아간다.

## 2-3. 채팅 기사만 보내기·읽음 수 SQL 적용(0004)

기사만 있는 글(본문 없이 기사 첨부만)을 받게 `chat_send` 를 바꾸고, 글마다 '읽음 N'을 세는 표 `public.chat_reads` 와 함수 `chat_mark_read`·`chat_read_counts` 를 만든다. 0003 을 적용한 뒤에 한다. 사이트 화면은 이 SQL 보다 먼저 배포돼도 깨지지 않는다(읽음 표시가 숨고, 기사만 보내면 '전송 실패 — 글을 함께 적어 주세요'가 보인다. 채팅은 그대로).

1. 대시보드 → **SQL Editor** → **New query**(새 쿼리 탭).
2. `supabase/migrations/0004_chat_reads.sql` **전체를 복사**해 붙여 넣고 **Run**. 'Success. No rows returned' 면 된다. 여러 번 실행해도 결과가 같다.
   - `0003_chat.sql 을 먼저 적용하세요` 로 멈추면 2-2장을 먼저 한다.
3. 확인 쿼리(새 query 에 붙여 Run):

```sql
-- chat_reads 표 권한: service_role(와 postgres)만. anon·authenticated 줄이 없어야 한다(직접 읽기·쓰기 막힘)
select grantee, string_agg(privilege_type, ',' order by privilege_type) from information_schema.role_table_grants
 where table_schema = 'public' and table_name = 'chat_reads' group by 1;
-- 함수 실행 권한: chat_send·chat_mark_read·chat_read_counts 각각 authenticated(+ postgres 등). anon·PUBLIC 없음
select routine_name, grantee from information_schema.routine_privileges
 where routine_schema = 'public' and routine_name in ('chat_send','chat_mark_read','chat_read_counts') order by 1, 2;
-- Realtime 발행: chat_messages 한 줄만(chat_reads 는 없어야 한다 — 누가 읽었는지 이벤트로 새지 않게)
select tablename from pg_publication_tables where pubname = 'supabase_realtime' and tablename like 'chat_%';
```

4. 화면 확인: 두 창으로 /chat/ 을 열고 한쪽에서 글을 보낸 뒤 다른 쪽에서 맨 아래까지 보면, 보낸 쪽 글의 시각 옆에 '읽음 1'이 20초 안에 보인다(상대가 글을 보내면 바로). [기사 첨부]로 기사만 고르고 글 없이 [보내기]가 된다.
5. 이어서 4장 `verify --apply` 를 돌린다. 2-3·4-3·5-6·5-7 번과 '10. 시험 계정의 읽은 위치 함께 삭제'가 모두 ✓ 여야 한다.
   - '5-7. B 가 읽음 처리 → A 의 글 읽음 +1' 은 그 순간 다른 사람이 방을 읽으면 +2 가 되어 실패할 수 있다. 그때는 한 번 더 돌린다.

저장 구분: 보통 글 = 본문(1~500자) · 기사만 있는 글 = 본문 빈 문자열('') + 기사 · 삭제된 글 = 본문·기사 null + 삭제 시각. 읽음 수 = 글쓴이를 뺀 사용자 중 그 글까지 읽은 사람 수(숫자만, 누가 읽었는지는 나오지 않는다).

되돌리기: 0004 파일 끝의 되돌리기 주석을 순서대로 새 query 에 붙여 실행한 뒤 0003 을 다시 실행한다. 읽음 기록과 기사만 있는 글이 지워진다.

## 2-4. 채팅 글 삭제는 관리자만 SQL 적용(0005)

**규칙: 채팅 글 삭제는 관리자(`profiles.is_admin = true`)만 할 수 있다.** 글쓴이 본인이라도 관리자가 아니면 지울 수 없다. 지운 글은 행을 남기고 본문·첨부를 비우며 '삭제된 글입니다'로 보인다(다른 화면에도 실시간 반영).

`public.chat_delete` 를 관리자만 되게 바꾼다. 0003·0004 를 적용한 뒤에 한다. 화면은 이 SQL 보다 먼저 배포돼도 깨지지 않는다(화면은 이미 관리자에게만 [삭제]를 보인다).

1. 먼저 관리자 계정의 표시를 확인한다(5장 3번). 관리자가 하나도 없으면 아무도 글을 지울 수 없다.
2. 대시보드 → **SQL Editor** → **New query**(새 쿼리 탭).
3. `supabase/migrations/0005_chat_delete_admin_only.sql` **전체를 복사**해 붙여 넣고 **Run**. 'Success. No rows returned' 면 된다. 여러 번 실행해도 결과가 같다.
   - `0003_chat.sql 을 먼저 적용하세요` 로 멈추면 2-2장을 먼저 한다.
4. 확인 쿼리(새 query 에 붙여 Run):

```sql
-- 실행 권한: authenticated(+ postgres 등)만, anon·PUBLIC 없음
select grantee from information_schema.routine_privileges where routine_schema = 'public' and routine_name = 'chat_delete' order by 1;
-- 관리자 계정: 한 줄 이상이어야 한다(표시 이름만 보인다)
select display_name from public.profiles where is_admin;
```

5. 이어서 4장 `verify --apply` 를 돌린다. 5-4·5-6 의 삭제 항목(비관리자 거절, 관리자 삭제, 다시 지워도 오류 없음, '정리 뒤 B 의 관리자 표시 꺼짐')이 모두 ✓ 여야 한다.

0005 적용 전후 차이: 적용 전에는 서버가 예전 규칙(글쓴이 본인 또는 관리자)이라, 화면에 버튼은 없어도 일반 사용자가 API 로 직접 부르면 자기 글을 지울 수 있다. 적용 뒤에는 서버도 관리자만 받는다.

되돌리기: 0005 파일 끝의 주석(0004 시점의 chat_delete 본문)을 새 query 에 붙여 실행한다. 화면까지 예전처럼 본인 글에 [삭제]를 보이려면 `lib/chat.ts` canDelete 도 되돌린다.

## 2-5. 기사 피드백 SQL 적용(0006)

기사 카드의 [관련 없음] [도움 됨] 기록을 담는 표 `public.article_feedback` 을 만든다(설계·분석 주의는 docs/feedback.md). 본인 행만 읽고 쓸 수 있고(비밀번호를 바꾼 계정만), 로그인 안 한 요청은 막힌다. **화면(버튼)을 배포하기 전에 적용한다.** 0001 을 적용한 뒤에 한다.

1. 대시보드 → **SQL Editor** → **New query**(새 쿼리 탭).
2. `supabase/migrations/0006_article_feedback.sql` **전체를 복사**해 붙여 넣고 **Run**. 'Success. No rows returned' 면 된다. 여러 번 실행해도 결과가 같다.
   - `0001_init.sql 을 먼저 적용하세요` 로 멈추면 2장을 먼저 한다.
3. 확인 쿼리(새 query 에 하나씩 붙여 Run):

```sql
-- 표 권한: authenticated·service_role 에 DELETE,INSERT,SELECT,UPDATE, anon 줄 없음
select grantee, string_agg(privilege_type, ',' order by privilege_type) from information_schema.role_table_grants
 where table_schema = 'public' and table_name = 'article_feedback' group by 1 order by 1;
-- RLS 켜짐(true), 정책 4개(DELETE·INSERT·SELECT·UPDATE, 모두 authenticated)
select rowsecurity from pg_tables where schemaname = 'public' and tablename = 'article_feedback';
select policyname, cmd, roles from pg_policies where schemaname = 'public' and tablename = 'article_feedback' order by cmd;
-- 트리거 2개: article_feedback_limit, article_feedback_stamp
select trigger_name from information_schema.triggers where event_object_table = 'article_feedback' group by 1 order by 1;
```

4. 이어서 3장 `check` 를 돌린다. `표 article_feedback 읽기(service_role)` 와 `로그인 안 한 요청(publishable 키)으로 article_feedback 읽기 차단` 이 ✓ 여야 한다(표가 없으면 둘 다 ✗).
5. 4장 `verify --apply` 를 돌리면 2-4·4-4·5-8·6·9·10 의 피드백 항목까지 확인한다(임시 시험 계정 2개를 만들고 지운다).

화면은 이 SQL 보다 먼저 배포돼도 깨지지 않는다(표가 없으면 버튼 상태만 비고, 누르면 '저장하지 못했습니다' 안내 후 되돌림). 그래도 순서는 SQL → 화면.

되돌리기: 0006 파일 끝의 주석(표·함수 삭제)을 새 query 에 붙여 실행한다. 모든 피드백 기록이 지워진다.

## 2-6. 활동 점수·등급 SQL 적용(0007)

출석(+10)·연속 보너스·레벨·직급 로고용 표 `public.exp_totals`·`exp_daily`·`exp_ledger`, 설정 `private.exp_settings`·`exp_kinds`, 서버 함수 `exp_checkin`·`exp_me`·`member_levels` 를 만든다(사양·구조는 docs/gamification.md). 0001 을 적용한 뒤에 한다.

**적용 순서(바꾸지 않는다): ① 0007 마이그레이션 → ② 검증 SQL → ③ `verify.mjs --apply` → ④ 그 뒤에 화면 코드 push.** 화면 코드(마이페이지 `활동`, 채팅 직급 로고, 로그인 문구)는 마이그레이션보다 먼저 배포하지 않는다. 먼저 배포돼도 깨지지는 않지만(채팅은 로고만 빠지고 `활동` 화면은 '준비 중' 한 줄) 사용자가 빈 화면을 보게 된다.

1. 대시보드 → **SQL Editor** → **New query**(새 쿼리 탭).
2. `supabase/migrations/0007_exp.sql` **전체를 복사**해 붙여 넣고 **Run**. 'Success. No rows returned' 면 된다. 여러 번 실행해도 결과가 같다(설정값은 덮어쓰지 않는다).
   - `0001_init.sql 을 먼저 적용하세요` 로 멈추면 2장을 먼저 한다.
3. 확인 쿼리(새 query 에 하나씩 붙여 Run): 파일 끝 '확인 쿼리' 주석 4개. 표 권한은 authenticated 에 SELECT 뿐·anon 줄 없음, 함수는 `exp_checkin`·`exp_me`·`member_levels` 가 authenticated(+ postgres 등)에만, RLS 세 표 true·정책 3개(모두 SELECT).
4. **롤백 검증 SQL**: 새 query 에 `supabase/checks/0007_exp_check.sql` 전체를 붙여 넣고 Run. 한국 자정 경계(23:59/00:00)·연속 7·14일째 보너스·끊김·하루 한도·내역 50건·레벨 경계값·권한을 확인하고 **항상 롤백**한다(아무것도 남지 않음). 통과하면 빨간 오류 칸에 `PASS (N건) — 롤백됨` 이 보이고, 실패하면 `FAIL: <항목>` 이다(그 문장만 알려 주면 된다).
   - 시험 전용 가짜 계정(이메일 없는 `auth.users` 행)을 만들어 쓰므로 실제 사용자의 행·락을 건드리지 않는다. 가짜 계정을 못 만드는 환경이면 실제 계정 하나의 점수 행을 이 트랜잭션 안에서만 지우고 롤백으로 되돌린다.
5. 4장 `verify --apply`. 2-5·4-5·5-9·6(exp_totals)·10(활동 점수) 항목이 모두 ✓ 여야 한다. 시험 계정의 출석은 실제 서버 시계로 한 번 한다.
6. 그다음에 화면 코드를 push 한다(CLAUDE.md Git 절차).

되돌리기: 0007 파일 끝의 주석(함수·표 삭제)을 새 query 에 붙여 실행한다. 모든 활동 점수 기록이 지워진다.

## 2-7. 활동 점수 2·3단계(기사 클릭·채팅 공유) SQL 적용(0008)

기사 링크 클릭(+1, 하루 10점)과 채팅 기사 공유(+3, 하루 9점) 적립을 만든다: 표 `public.exp_refs`, 설정 행 `click`·`share`, 함수 `exp_click`, 그리고 **`chat_send`·`exp_grant`·`exp_state` 교체**(같은 시그니처, `create or replace`). 0007 과 0004 를 적용한 뒤에 한다(사양·구조는 docs/gamification.md).

**적용 순서(바꾸지 않는다): ① 0008_precheck.sql(읽기 전용, `same` 줄이 전부 true 일 때만 진행) → ② 0008 마이그레이션 → ③ 0008 검증 SQL → ④ `verify.mjs --apply` → ⑤ 그 뒤에 화면 코드 push.** 화면 코드(클릭 전송, 활동 화면 한도 줄, 로그인 문구)는 마이그레이션보다 먼저 배포하지 않는다. 먼저 배포돼도 깨지지는 않지만(클릭 전송은 조용히 실패, 한도 줄은 안 보임) 점수가 적립되지 않는다.

1. **적용 전 점검(읽기 전용)**: SQL Editor 새 쿼리에 `supabase/checks/0008_precheck.sql` 전체를 붙여 넣고 Run. 결과 표에서 `chat_send same as 0004`·`exp_grant same as 0007`·`exp_state same as 0007` 이 모두 `true` 이고, 시그니처·`security definer`·`search_path`·실행 권한(anon=false, authenticated=true)이 기대와 같아야 한다. 하나라도 `false` 면 **적용하지 말고** 표를 알려 준다(누가 손으로 고쳤거나 적용 순서가 다른 것). 파일을 붙여 넣을 때 줄바꿈이 바뀌어도 SQL 이 `\r` 을 지워 비교한다.
2. **마이그레이션**: 새 쿼리에 `supabase/migrations/0008_exp_click_share.sql` 전체를 붙여 넣고 Run('Success. No rows returned'). 여러 번 실행해도 결과가 같다. `0007_exp.sql 을 먼저 적용하세요`·`0004_chat_reads.sql 을 먼저 적용하세요` 로 멈추면 그 장을 먼저 한다. 적용 뒤 점검 SQL 을 다시 돌리면 '0008 반영' 줄 세 개가 `true` 가 된다.
3. **롤백 검증 SQL**: 새 쿼리에 `supabase/checks/0008_exp_click_share_check.sql` 전체를 붙여 넣고 Run. `PASS (N건) — 롤백됨` 이 보이면 통과, `FAIL: <항목>` 이면 그 줄만 알려 준다. **사용자가 적은 시간대에 한 번에** 돌린다: 시험 전용 가짜 계정으로 채팅 글 약 60건을 만들었다가 롤백한다(롤백 전까지 다른 사용자의 채팅 화면에는 보이지 않는다. 같은 트랜잭션 안에서만 존재). 끝나면 아무것도 남지 않는다.
4. **verify**: `node scripts/admin/verify.mjs --apply`. 2-6·4-6·5-9·5-10·6(exp_refs) 항목이 모두 ✓ 여야 한다. 시험 계정이 기사 클릭 약 25건과 첨부 글 몇 건을 서버 시계로 보냈다가 계정과 함께 지워진다.
5. **화면 push**: 위가 모두 통과한 뒤 push(CLAUDE.md Git 절차).

0008 이 바꾸는 `chat_send` 는 0004 본문 그대로이고, 글 저장 뒤에 기사 첨부가 있으면 같은 트랜잭션에서 공유 점수를 주는 블록 하나만 더해졌다(점수 쪽 오류는 삼켜 채팅이 막히지 않는다). 응답 모양은 그대로다.

되돌리기: 0008 파일 끝의 주석 순서대로(chat_send 를 0004 로 → 함수 삭제 → exp_grant·exp_state 를 0007 로 → 표·설정 삭제). 클릭·공유 적립이 멈추고 이미 쌓인 점수는 그대로다.

## 3. 연결 확인(`check`, 읽기만)

```sh
node scripts/admin/users.mjs check
```

기대 출력(모두 ✓):

```
✓ Auth 관리 API(비밀 키, apikey 헤더) — 계정 조회 가능(첫 페이지 0건)
✓ 표 profiles 읽기(service_role) — SQL 적용됨
✓ 표 account_security 읽기(service_role)
✓ 표 user_state 읽기(service_role)
✓ 표 article_feedback 읽기(service_role) — 0006 적용됨
✓ 로그인 안 한 요청(publishable 키)으로 profiles 읽기 차단 — 막힘(HTTP 401)
✓ 로그인 안 한 요청(publishable 키)으로 account_security 읽기 차단 — 막힘(HTTP 401)
✓ 로그인 안 한 요청(publishable 키)으로 user_state 읽기 차단 — 막힘(HTTP 401)
✓ 로그인 안 한 요청(publishable 키)으로 article_feedback 읽기 차단 — 막힘(HTTP 401)
모두 정상
```

- 첫 줄이 `needs_bearer … HEUKSEOK_ADMIN_BEARER=1` 로 실패하면: 공식 권장 방식(키를 `apikey` 헤더에만)으로는 Auth 관리 API 가 막히고, `Authorization: Bearer` 를 더하면 통과한다는 뜻이다(14장 근거). `export HEUKSEOK_ADMIN_BEARER=1` 을 입력하고 `check` 를 다시 실행한다. 이 설정은 Auth 관리 API 요청에만 적용된다.
- 다른 실패는 11장 표를 본다.

## 4. 보안 자동 검증(`verify`)

```sh
node scripts/admin/verify.mjs            # 할 일 목록만(모의 실행)
node scripts/admin/verify.mjs --apply    # 실제 검증
```

- 임시 시험 계정 `zz-verify-a`, `zz-verify-b` 를 무작위 비밀번호로 만들고(화면에 안 보임), 아래를 확인한 뒤 **지운다**(중간에 실패해도 지운다).
  1. 계정을 만들면 '변경 필요'가 켜지고 프로필이 생긴다
  2. 로그인 안 한 요청은 세 표 모두 읽기·쓰기가 막힌다(anon)
  3. 비밀번호를 바꾸기 전에는 자기 `user_state` 도 읽기 0행·쓰기 막힘
  4. 표시 이름·관리자 표시·'변경 필요'를 사용자가 고칠 수 없다
  5. 비밀번호를 바꾸면(현재 비밀번호 필요) '변경 필요'가 꺼지고 `user_state` 를 쓸 수 있다
  6. 다른 사용자의 행은 읽기·고치기·지우기·대신 만들기 모두 안 된다
  7. 서버 상한(채널당 북마크 3,000·폴더 100·태그 200·메모 1,000자·북마크당 태그 50·사용자당 채널 10)을 넘으면 거절, 화면 한도를 넘는 '합친 결과'(북마크 2,000·폴더 40·태그 100)는 저장된다
  8. 내부 함수는 밖에서 부를 수 없다
  9. 관리자 초기화 뒤 다시 막히고, 새 비밀번호로 로그인해도 '변경 필요'가 유지된다
  - 표시 이름(0002, 2-1장): 로그인 안 한 요청·비밀번호 변경 전 호출은 막힘(2-1·4-1), 변경 후에는 자기 이름을 바꿀 수 있고 profiles 에 반영, 21자·빈 값·공백만·줄바꿈 거절, 다른 사용자 이름(대소문자·공백만 다른 것 포함) 거절, 10분 안 재변경 거절, profiles 직접 고치기는 여전히 막힘(5-1)
  - 기사만 보내기·읽음(0004, 2-3장): 로그인 안 한 요청·비밀번호 변경 전 사용자는 chat_mark_read·chat_read_counts 막힘(2-3·4-3), 본문 없이 기사만 전송·본문도 기사도 없으면 거절·기사만 있는 글 삭제 시 본문·기사 비움(5-6), 읽음 처리하면 읽음 +1·글쓴이 본인 제외·응답은 id·숫자만·읽은 위치 줄지 않음·최대 id 로 맞춤·삭제 글 제외·chat_reads 직접 읽기·쓰기 막힘(5-7), 계정을 지우면 읽은 위치도 지워짐(10)
  - 기사 피드백(0006, 2-5장): 로그인 안 한 요청은 읽기·쓰기 막힘(2-4, 권한 거절 401·403 만 통과 — 표가 없어 나는 404 는 실패), 비밀번호 변경 전에는 읽기 0행·만들기 막힘(4-4), 변경 후 본인 기록·바꾸기·취소, created_at 은 서버 시각, 잘못된 signal·channel·article_id·같은 기사 두 번째 행 거절(5-8), 다른 사용자는 A 의 피드백 읽기·고치기·지우기 0행·A 의 user_id 로 만들기·자기 행 user_id 바꾸기 막힘(6), 관리자 초기화 뒤 다시 막힘(9), 계정을 지우면 피드백도 함께 지워짐(10)
  - 활동 점수(0007, 2-6장): 로그인 안 한 요청은 exp_checkin·exp_me·member_levels·exp_totals 읽기·쓰기 막힘(2-5, 권한 거절 401·403 만 통과), 비밀번호 변경 전에는 세 함수 막힘·exp_totals 0행(4-5), 변경 후 처음 0점·Lv1 → 출석 +10·연속 1 → 두 번째 호출은 점수 없음 → 시각 인자를 붙인 호출 거절 → 표 직접 만들기·고치기·지우기 막힘 → 본인 행만 읽기 → B 의 member_levels 는 (user_id, level) 두 필드뿐·점수 없음·없는 id 는 행 없음·201명 거절(5-9), B 는 A 의 점수 읽기 0행·고치기 막힘(6), 계정을 지우면 점수도 함께 지워짐(10)
  - 기사 클릭·채팅 공유(0008, 2-7장): 로그인 안 한 요청은 exp_click 호출·exp_refs 읽기·쓰기 막힘(2-6), 비밀번호 변경 전에는 exp_click 막힘·exp_refs 0행(4-6), 변경 후 클릭 +1 → 같은 기사 두 번째 0점 → 잘못된 id·점수 인자 거절 → 같은 기사 동시 5번 = 한 번만 적립 → 서로 다른 12개 동시 = 하루 10점 → 한도 뒤 0점 → 최근 적립 클릭 한 줄 → exp_refs 본인 읽기 10행·직접 쓰기·service_role 읽기 막힘 → 기사 첨부 채팅 글 공유 +3 → 같은 기사·첨부 오류 시 점수 그대로 → 하루 9점(5-10), B 는 A 의 exp_refs 읽기 0행(6)
  - 채팅(0003, 2-2장): 로그인 안 한 요청은 읽기·chat_send·chat_list·chat_delete 모두 막힘(2-2), 비밀번호 변경 전에는 읽기 0행·chat_list·chat_send 막힘(4-2), 변경 후 보낸 글을 다른 시험 계정이 chat_list·직접 읽기로 봄(작성자 = 표시 이름, 응답 어디에도 login_id 없음), 500자·기사 첨부 저장(5-2), 빈 글·공백만·501자·제어 문자·잘못된 기사 첨부(javascript: 주소·허용 안 한 키·너무 긴 제목·주소·잘못된 channel·문자열 아닌 값)와 직접 insert·update·delete 거절(5-3), 삭제는 관리자만(0005, 2-4장): 비관리자는 자기 글·남의 글 모두 삭제 거절·글 그대로, 관리자 표시를 서비스 키로 잠시 준 계정은 삭제 가능(본문·첨부 비움)·이미 지운 글 다시 지워도 오류 없음·끝나면 관리자 표시 끔, 목록 페이지(5-4), 한 계정의 61번째 전송(1분 안) 거절(5-5), 계정을 지우면 채팅 글도 함께 지워짐(10)
- 트리거는 login_id(와 '변경 필요')를 보장하고 표시 이름은 create/verify 가 계정을 만든 직후 채운다(Auth 서버가 app_metadata 를 사용자 행을 만든 뒤에 기록해 트리거 시점엔 비어 있다).
- 마지막 줄이 `모두 통과(N건)` 이면 끝. 실패가 있으면 출력 전체를 그대로 공유한다(비밀이 들어 있지 않다).
- 0007 을 아직 적용하지 않았으면 2-5·4-5·5-9·6 의 exp_totals 줄과 10 의 활동 점수 줄만 실패로 나온다(다른 항목에는 영향 없음).
- 0006 을 아직 적용하지 않았으면 피드백 항목(2-4·4-4·5-8·6·9 의 피드백 줄)만 실패로 나온다.
- 0003 을 아직 적용하지 않았으면 채팅 항목은, 0004 를 아직 적용하지 않았으면 2-3·4-3·5-6·5-7 항목은, 0005 를 아직 적용하지 않았으면 '5-4. 비관리자 A 가 자기 글 삭제 거절'·'5-4. 거절 뒤 A 의 글 그대로'·'5-6. 비관리자 A 가 자기 기사만 있는 글 삭제 거절' 은 실패로 나온다(다른 항목에는 영향 없음).
- 로그인을 4번 정도 하므로 로그인 제한(5분 30회)에 걸리지 않는다. 연달아 여러 번 돌릴 때만 5분 쉰다.

## 5. 관리자(본인) 계정 만들기

1. `~/.heukseok/accounts.csv` 에 본인 줄이 있는지 확인한다.
2. 모의 실행 → 반영 → 확인:

```sh
node scripts/admin/users.mjs create            # '대상 N건' 과 각 줄을 확인
node scripts/admin/users.mjs create --apply
node scripts/admin/users.mjs list              # 마지막 로그인은 한국 시간(YYYY-MM-DD HH:mm), 없으면 '—'
```

3. 관리자 표시(채팅 글 삭제 권한 — 0005 부터 글 삭제는 관리자만, 2-4장): SQL Editor 에서

```sql
update public.profiles set is_admin = true where login_id = '<내 아이디>';
```

CSV 에 친구들 줄도 이미 있다면, 2번에서 함께 만들어진다. 본인만 먼저 만들고 싶으면 본인 줄만 든 파일을 따로 만들어 `--csv ~/.heukseok/accounts-me.csv` 로 실행한다.

## 6. 테스트 계정 1~2개(선택)

로그인 화면(세션 A 작업)이 나온 뒤 직접 로그인해 보고 싶을 때 만든다. 지금 서버 확인은 4장이 대신한다.

1. `~/.heukseok/accounts-test.csv` 를 만든다(가짜 예시, 초기 비밀번호는 8자 이상 아무 값).

```
login_id,display_name,student_no
test-a,시험 A,<8자 이상 임시 값>
test-b,시험 B,<8자 이상 임시 값>
```

2. `node scripts/admin/users.mjs create --csv ~/.heukseok/accounts-test.csv` → 확인 → `--apply`.
3. 로그인 화면에서: 초기 비밀번호로 로그인 → 비밀번호 변경 화면으로 강제 이동 → 바꾼 뒤 이용 가능한지 본다.

## 7. 테스트 계정 정리

- `verify` 의 `zz-verify-*` 는 자동으로 지워진다. `list` 에 남아 있으면 대시보드에서 지운다.
- 6장 계정: 대시보드 → Authentication → Users → 해당 사용자 `…` → **Delete user**. 세 표의 행도 함께 지워진다. 잠깐 쉬게만 하려면 `disable`(10장).

## 8. 실제 친구 계정 일괄 생성

1. `~/.heukseok/accounts.csv` 에 모두 적는다(1-3 규칙).
2. 모의 실행:

```sh
node scripts/admin/users.mjs create
```

   - `대상 N건`: 이번에 만들 계정
   - `건너뜀`: 이미 있는 아이디(다시 실행해도 안전)
   - `검증 실패`: 그 줄만 만들지 않는다(줄 번호와 이유가 나온다 — 아이디 형식, 표시 이름 중복·길이, 학번 8자 미만 등). 고친 뒤 다시 실행한다.
3. 반영: `node scripts/admin/users.mjs create --apply` → 마지막 줄 `끝: 만듦 N, 건너뜀 N, 검증 실패 N, 실패 N`.
4. 확인: `node scripts/admin/users.mjs list` — 모두 '변경 필요'·'사용 중'. 마지막 로그인 열은 한국 시간이다(예: 서버 `04:23Z` → `13:23`).
5. 전달: 각자에게 **아이디만** 알려 주고 "초기 비밀번호는 본인 학번, 처음 로그인하면 바로 새 비밀번호로 바꿔야 한다"고 안내한다.
6. 학번은 같은 반 사람이 알 수 있으므로 **로그인 화면이 배포된 뒤에 만들고 바로 첫 로그인을 하도록** 한다. 며칠 뒤 `list` 에서 '변경 필요'가 남은 계정은 재촉하거나 `disable` 한다.

## 9. 비밀번호 재초기화(잊어버렸을 때)

```sh
node scripts/admin/users.mjs reset-password <아이디>            # 모의 실행
node scripts/admin/users.mjs reset-password <아이디> --apply
```

- 초기 비밀번호는 CSV 의 그 사람 학번이다. 마지막 줄이 `완료: … 첫 로그인 변경 필요 = 켬(확인함)` 이면 끝.
- 순서가 중요해서 스크립트가 지킨다: ① 초기화 진행 표시 → ② 비밀번호 변경 → ③ '변경 필요' 켬 → ④ 다시 읽어 확인. 실패하면 같은 명령을 다시 실행한다.
- 이미 로그인해 있던 기기는 최대 1시간 동안 세션이 남지만, '변경 필요'가 켜져 있어 그동안 동기화는 막힌다.

## 10. 사용 중지·다시 사용·삭제

```sh
node scripts/admin/users.mjs disable <아이디> --apply   # 로그인·토큰 갱신 불가(기록은 남음)
node scripts/admin/users.mjs enable <아이디> --apply    # 다시 사용
```

삭제는 대시보드 → Authentication → Users → **Delete user**(기록도 함께 삭제, 되돌릴 수 없음).

## 11. 문제가 생겼을 때

| 증상 | 원인 | 대처 |
|---|---|---|
| `비밀 키 파일을 읽을 수 없습니다` | 경로·이름 오타 | `ls -la ~/.heukseok/` 로 `supabase.env` 확인 |
| `새 방식 비밀 키(sb_secret_ 로 시작)가 아닙니다` | 예전 JWT 키를 넣음 | API Keys 에서 secret 키(`sb_secret_…`)를 다시 복사 |
| `경고: … chmod 600` | 다른 사용자도 읽을 수 있는 권한 | `chmod 600 ~/.heukseok/supabase.env` |
| `저장소 폴더 안에 있습니다` | 키·CSV 를 저장소에 둠 | `~/.heukseok/` 로 옮기고 저장소에서 지운다(커밋했다면 12장 유출 절차) |
| `check` 첫 줄 HTTP 401/403 | 키가 틀림·꺼짐, 또는 헤더 방식 | 키를 다시 확인. `needs_bearer` 이면 3장 안내대로 |
| `check` 표 읽기 HTTP 404(`PGRST205`) | SQL 을 아직 실행하지 않음 | 2장 |
| `check` 표 읽기 HTTP 401/403(`42501`) | service_role GRANT 누락 | 2장 SQL 을 다시 실행, 확인 쿼리 |
| anon 차단 줄이 ✗ '읽혔습니다' | anon 에 권한이 생김 | 즉시 2장 SQL 재실행 후 확인 쿼리. 그래도 anon 줄이 있으면 `revoke all on table public.<표> from anon;` |
| `create` 실패 `HTTP 500 … Database error creating new user` | 트리거 오류(표 모양이 다름 등) | 2장 SQL 재실행. 대시보드 Logs → Postgres 에서 오류 원문 확인 |
| `create` 실패 `no_profile` | 이메일 형식이 아니거나 아이디·표시 이름이 다른 계정과 겹쳐 프로필이 안 생김 | `list` 로 확인 → 대시보드에서 그 사용자 삭제 → CSV 고친 뒤 다시 `create` |
| `주의: 프로필 없는 Auth 계정` | 대시보드에서 직접 만든 계정 등 | 아이디 계정이면 대시보드에서 지우고 스크립트로 다시 만든다 |
| `create` 실패 `HTTP 422 weak_password` | 초기 비밀번호가 서버 규칙에 걸림 | 대시보드 Authentication → 비밀번호 규칙(필수 문자 종류) 꺼짐 확인 |
| SQL 실행이 `필요한 열이 없습니다: …` 로 멈춤 | 예전에 다른 모양으로 만든 표가 있음 | 아직 실제 데이터가 없으면 확인 쿼리의 표를 지우고(`drop table public.user_state, public.account_security, public.profiles;`) 다시 실행 |
| `verify` 7번 '합친 결과 저장' ✗ 또는 '3,001건 거절' ✗ | 예전 상한(북마크 1,000 등)의 SQL 이 적용돼 있음 | 2장 SQL 을 다시 실행(여러 번 실행해도 안전, 상한 함수만 새것으로 바뀜) |
| `HTTP 429` | 로그인 제한(5분 30회) | 5분 기다린다 |
| 모든 요청 실패·대시보드에 'Paused' | 무료 플랜 일시 중지 | 대시보드 **Resume project**. 그동안 사이트 기사 읽기·기기 안 북마크는 그대로 된다 |

## 12. 키가 유출됐을 때(또는 의심될 때)

1. **바로** 대시보드 → Settings → API Keys → secret 키 `admin_script` 삭제(이 순간부터 그 키는 못 쓴다).
2. 같은 화면에서 새 secret 키를 만들고(이름 예: `admin_script_2`) `~/.heukseok/supabase.env` 의 값을 바꾼다.
3. `node scripts/admin/users.mjs check` 로 새 키 확인.
4. 원인 제거: 키가 들어간 파일·셸 기록(`history | grep sb_secret_`)·메모를 지운다. 공개 저장소에 커밋됐으면 키를 먼저 지운 뒤 이력 정리 여부를 따로 정한다.
5. 피해 확인: `list` 로 모르는 계정·상태 변화, 대시보드 Authentication → Users·Table Editor 에서 이상한 변경을 본다.

publishable 키는 공개용이라 유출 대상이 아니다. 바꾸고 싶으면 새로 만들고 빌드 변수(13장)를 바꾼 뒤 옛 키를 지운다.

## 13. 사이트 빌드에 쓸 변수 이름(GitHub Variables)

로그인 화면을 붙일 때(세션 A) 저장소 Settings → Secrets and variables → Actions → **Variables** 탭에 등록할 이름이다. 둘 다 공개 값이라 Secrets 가 아니라 Variables 에 둔다. 워크플로 연결은 화면 작업 때 한다.

| 이름 | 값 |
|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | `https://<프로젝트 ref>.supabase.co` |
| `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | `sb_publishable_…` |

secret 키는 GitHub 어디에도(Secrets 포함) 넣지 않는다. 사이트는 secret 키가 필요 없다.

## 14. 설계 메모

### 누가 무엇을 할 수 있나

| 표 | 로그인 안 함(anon) | 로그인 사용자(authenticated) | 관리 스크립트(service_role) |
|---|---|---|---|
| `profiles`(아이디·표시 이름·관리자 표시) | 없음 | 본인 행 읽기 | 전체(RLS 우회) |
| `account_security`(변경 필요·바꾼 시각) | 없음 | 본인 행 읽기 | 전체 |
| `user_state`(채널별 북마크·폴더·태그·메모·읽음) | 없음 | 본인 행 읽기·쓰기 — **아이디 계정이고 비밀번호를 바꾼 뒤에만** | 전체 |

사용자에게 `profiles`·`account_security` 의 쓰기 권한(GRANT)이 아예 없어서, 정책을 실수로 더해도 사용자가 표시 이름·관리자 표시·'변경 필요'를 바꿀 수 없다.

### 첫 로그인 비밀번호 변경 강제

- 계정을 만들면 `must_change_password = true`. 사용자는 이 값을 고칠 권한이 없다.
- false 가 되는 길은 하나: Auth 서버에서 비밀번호 해시가 실제로 바뀔 때 DB 트리거가 바꾼다. 비밀번호를 바꾸려면 현재 비밀번호가 필요하다(대시보드 'Require current password').
- true 인 동안은 서버가 `user_state` 읽기·쓰기를 막는다(화면 게이트를 우회해도 기록에 닿지 못함).
- 관리자 초기화도 같은 트리거를 지나므로, 스크립트가 '초기화 진행' 표시를 먼저 켜 트리거가 '변경 필요'를 유지하게 하고, 끝에 한 번 더 켠 뒤 다시 읽어 확인한다.
- 한계
  - 비밀번호 강도 규칙(영문·숫자 섞기, 아이디 미포함)은 화면에서만 검사한다. 서버는 최소 8자와 '이전과 같은 비밀번호 거절'만 한다.
  - 화면 게이트(로그인 화면 먼저)는 브라우저 검사라 우회할 수 있다. 기사는 원래 공개 데이터라 받아들인다.
  - 관리자 초기화 뒤에도 이미 로그인한 기기의 세션은 최대 1시간 남는다(그동안 동기화만 막힘).
  - Auth 서버가 사용자 동작 없이 비밀번호 해시를 다시 쓰는 경우가 있으면 그때 '변경 필요'가 꺼질 수 있다. 기본 설정에서는 없다고 보며 `verify` 9번이 확인한다.

### 서버 상한과 한계

서버 상한은 악용 방지용으로 넉넉하게 두고, 실제 사용 한도는 화면에서만 검사한다(auth-plan.md 3.3). 두 기기 기록을 합친 결과가 화면 한도를 넘어도 동기화가 거절되지 않게 하기 위해서다.

| 항목 | 화면 한도(새로 만들 때만 막음) | 서버 상한(넘으면 저장 거절) |
|---|---|---|
| 채널당 북마크(지운 표시 제외) | 1,000 | 3,000 |
| 폴더 | 20 | 100 |
| 태그 | 50 | 200 |
| 메모 | 200자 | 1,000자 |
| 북마크당 태그 | 10 | 50 |
| 사용자당 채널 행 | — | 10 |
| 행 크기(압축 전) | — | 4MB |

- 이전 값보다 늘지 않는 변경은 상한을 넘어도 통과한다(상한 위의 행에서 줄이는 변경이 막히지 않게).
- 메모와 북마크당 태그는 합칠 때 이어 붙지 않고 북마크 단위로 한쪽을 고르므로 화면 한도를 넘지 않는다. 서버 값은 API 를 직접 불러 한 항목을 키우는 것만 막는다.
- 행 크기(실제 기사로 잰 압축 전 크기): 화면 한도까지 채운 1기기(북마크 1,000·메모 모두 200자·읽음 5,000) 약 1.7MB, 두 기기를 합친 결과(북마크 2,000) 약 3.1MB. 북마크 3,000 에 메모까지 모두 200자로 채우면 약 4.6MB 라 북마크 수보다 행 크기 상한이 먼저 걸린다(메모 평균 100자면 약 3.7MB 로 들어감).
- 상한에 걸리면 오류 코드 23514. 정상 사용으로는 닿지 않는 값이라 동기화 쪽은 '동기화 실패'로만 다루면 된다.

### 새 방식 비밀 키로 Auth 관리 API 를 부르는 방법(근거)

- 공식 문서 [API keys](https://supabase.com/docs/guides/api/api-keys) 'Known limitations': "Send publishable and secret keys on the `apikey` header, not on `Authorization: Bearer`." / "Because the keys aren't JWTs, anything that tries to verify one as a JWT fails."
- 같은 문서: "Secret keys authorize access to your project's data through the built-in `service_role` Postgres role." / "Policies never apply to a secret key, because `service_role` has the `BYPASSRLS` attribute." / 브라우저 차단: "A secret key doesn't work in a browser. Supabase matches on the `User-Agent` header and returns HTTP 401 Unauthorized."
- [Securing your API](https://supabase.com/docs/guides/api/securing-your-api): "A missing grant returns a permission error, including for `service_role`." → SQL 에서 service_role 에도 GRANT 를 준다.
- 사용 중지: [updateUserById](https://supabase.com/docs/reference/javascript/auth-admin-updateuserbyid) 예시 `{ ban_duration: '876000h' }`. 해제 값 `'none'` 은 Auth 서버 저장소 설명 기준(공식 레퍼런스 본문에서는 확인하지 못함) — `enable` 뒤 스크립트가 상태를 다시 읽어 확인한다.
- **확인하지 못한 것**: Auth 관리 API(`/auth/v1/admin/users`)가 `apikey` 헤더만으로 동작한다는 명시 문장은 찾지 못했다. 그래서 스크립트는 문서 권장대로 `apikey` 헤더만 쓰고, `check` 가 읽기 전용 요청으로 먼저 시험한다. 막히면 같은 읽기 요청을 `Authorization: Bearer` 를 더해 한 번만 시험해 결과를 알려 준다(바꾸는 요청은 보내지 않음). 사용자 토큰을 쓰는 요청(로그인 뒤 동기화)은 `Authorization: Bearer <사용자 토큰>` + `apikey: <publishable 키>` 다.
- 사용자 비밀번호 변경 요청 본문의 현재 비밀번호 필드 이름(`current_password`)은 auth-plan.md 2.5(supabase-js 기준)를 따랐다 — `verify` 5번이 실제로 확인한다.

### 스크립트가 지키는 것

- 비밀 키는 `~/.heukseok/supabase.env`(또는 `HEUKSEOK_SECRET_ENV`)에서만 읽고, `sb_secret_` 로 시작하지 않으면 거절한다. 키 파일·CSV 가 저장소 안에 있으면 거절한다.
- 키·학번·비밀번호·사용자 토큰은 출력 전에 모두 [가림] 으로 바뀐다. 오류 메시지에도 넣지 않는다. 학번은 메모리에서만 쓰고 파일로 옮기지 않는다.
- 새 의존성 없이 Node 내장 `fetch` 만 쓴다. 사이트 코드(`app/`·`lib/`·`components/`)는 이 스크립트를 import 하지 않는다(`tests/test_no_secrets.py` 가 확인).
- 저장소 비밀 검사(`tests/test_no_secrets.py`, CI): `sb_secret_` 모양 키, service_role JWT, 값이 붙은 `SUPABASE_SECRET_KEY=`, `*.env`·`accounts*.csv`·학번 열 CSV 가 커밋되면 실패한다.
