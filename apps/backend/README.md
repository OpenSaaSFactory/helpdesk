# Helpdesk 백엔드

## 개발 환경 실행

저장소 루트에서 Docker Compose로 Rails와 PostgreSQL을 시작한다. API는 기본적으로 `127.0.0.1:3001`에 바인딩된다. 포트를 바꾸려면 `HELPDESK_API_PORT`를 지정한다. 설정 항목은 [환경 변수 예시](../../.env.example)에 있다.

```sh
docker compose up --build --wait
curl --fail --silent http://127.0.0.1:3001/up
```

## 빈 데이터베이스에 상담 채널 만들기

Rails 콘솔에서 신규 워크스페이스, 웹 채팅 상담함, 상담원 계정을 만든다.

```sh
docker compose exec backend bin/rails console
```

콘솔에서 아래 두 줄을 실행하고 프롬프트에 테스트 계정 비밀번호를 입력한다.

```ruby
require "io/console"
password = IO.console.getpass("Agent password: "); nil
```

그다음 워크스페이스와 상담함의 ID를 확인한다.

```ruby
Workspace.transaction do
  workspace = Workspace.create!(name: "Support")
  inbox = Inbox.create!(workspace: workspace, name: "Web chat")
  user = User.create!(email: "support@example.test", password: password)
  Membership.create!(workspace: workspace, user: user, role: "admin")
  puts({ workspace_id: workspace.id, inbox_id: inbox.id }.to_json)
end
```

## 첫 상담 메시지

1. 공개 상담함 ID로 `POST /api/v1/inboxes/{inbox_id}/visitor_sessions`를 호출한다. 응답의 방문자 토큰은 30일 유효하며 같은 세션의 기록을 조회하는 데 사용한다.
2. 방문자 토큰을 `Authorization: Bearer <token>`에 넣고 `POST /api/v1/visitor/conversation/messages`에 `client_message_id` UUID와 `body`를 JSON으로 보낸다. 같은 UUID와 본문으로 재시도하면 기존 메시지를 반환한다.
3. 상담원은 `POST /api/v1/agent/sessions`에 이메일과 비밀번호를 JSON으로 보내 8시간 유효한 상담원 토큰을 얻는다. 이 토큰으로 워크스페이스의 대화 목록과 기록을 조회한다. 방문자는 자신의 방문자 토큰으로 `GET /api/v1/visitor/conversation/messages`를 호출한다.

요청과 응답의 상세 형식은 [HTTP API v1](../../contracts/openapi/helpdesk.v1.yaml)에 있다.

## 테스트

저장소 루트에서 별도 테스트 데이터베이스에 마이그레이션을 적용하고 테스트를 실행한다.

```sh
docker compose run --rm -e RAILS_ENV=test backend sh -c 'bin/rails db:prepare && bin/rails test'
```
