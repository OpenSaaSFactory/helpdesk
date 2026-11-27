# Helpdesk

Helpdesk는 웹사이트 방문자와 상담원을 연결하는 셀프 호스팅 상담 서비스입니다.

## 로컬 실행

Docker Compose로 상담원 콘솔, 위젯, Rails API, PostgreSQL, Redis, 워커를 실행합니다.

```sh
docker compose up --build --wait
```

상담원 콘솔은 기본으로 `http://127.0.0.1:3001/`에 열립니다. 빈 데이터베이스에는 [백엔드 실행 안내](apps/backend/README.md)에 따라 워크스페이스, 상담함, 계정을 만듭니다. 발급된 상담함 ID를 고객 사이트에 설치하는 스크립트에 넣습니다.

```html
<script defer src="https://helpdesk.example.com/widget/embed.js" data-inbox-id="INBOX_UUID"></script>
```

설치 후 고객 사이트에서 위젯을 열고 메시지를 보내면 상담함에 나타납니다. 상담원은 답변을 보내고 담당자를 지정하거나 대화를 종료할 수 있습니다.

## 셀프 호스팅

운영에서는 HTTPS 리버스 프록시를 Helpdesk의 로컬 포트에 연결합니다. 기존 `Host`와 WebSocket 업그레이드 헤더를 전달하고, `HELPDESK_PUBLIC_ORIGIN`에 외부에서 사용하는 Helpdesk 주소를 지정합니다. [환경 변수 예시](.env.example)의 변수에 개별 PostgreSQL 비밀번호, `HELPDESK_RAILS_ENV=production`, 생성한 `SECRET_KEY_BASE`를 설정합니다. PostgreSQL과 Redis는 Compose 내부에서만 접속합니다. 서비스 데이터를 복구할 수 있도록 PostgreSQL 볼륨을 백업합니다.

전화와 문자 연동은 [선택형 한국AI통신 커넥터](connectors/koreaaitel/README.md)에서 설정합니다.

## 개발

- [에이전트 및 개발 안내](AGENTS.md)
- [아키텍처](docs/architecture.md)
- [상담 기능 명세](docs/specs/conversations.md)
- [공개 계약](contracts/README.md)
- [브라우저 인수 테스트](tests/e2e/)
