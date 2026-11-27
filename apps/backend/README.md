# Helpdesk 백엔드

## 개발 환경 실행

저장소 루트에서 Docker Compose로 Rails와 PostgreSQL을 시작한다. API는 기본적으로 `127.0.0.1:3001`에 바인딩된다. 포트를 바꾸려면 `HELPDESK_API_PORT`를 지정한다. 설정 항목은 [환경 변수 예시](../../.env.example)에 있다.

```sh
docker compose up --build --wait
curl --fail --silent http://127.0.0.1:3001/up
```

## 첫 관리자와 웹 상담함 만들기

최초 배포 때 `HELPDESK_SETUP_TOKEN`을 설정하고 브라우저에서 최초 관리자와 기본 상담함을 생성한다. 관리자는 워크스페이스 설정에서 위젯 코드를 복사하고 팀원에게 보낼 초대 링크를 발급한다. 기존 서버는 일반 로그인 화면을 사용한다. [설치 순서](../../README.md) · [온보딩 명세](../../docs/specs/onboarding.md)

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
