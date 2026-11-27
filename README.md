# Helpdesk

Helpdesk는 웹사이트 방문자와 상담원을 연결하는 셀프 호스팅 상담 서비스입니다.

## 로컬 실행

Docker Compose로 상담원 콘솔, 위젯, Rails API, PostgreSQL, Redis, 워커를 실행합니다.

빈 서버에서 처음 설정할 때는 `openssl rand -hex 32`로 만든 값을 `HELPDESK_SETUP_TOKEN`에 지정합니다. Compose는 저장소 루트의 로컬 `.env` 또는 배포 환경에서 값을 읽습니다.

```sh
docker compose up --build --wait
```

상담원 콘솔은 기본으로 `http://127.0.0.1:3001/`에 열립니다. 첫 화면에 설정 토큰, 워크스페이스 이름, 관리자 이메일과 비밀번호를 입력하면 기본 웹 상담함도 함께 생성됩니다. 초기 설정을 완료한 서버는 일반 로그인 화면으로 열립니다.

관리자는 **워크스페이스 설정**에서 팀원 초대 링크와 상담함별 위젯 설치 코드를 복사할 수 있습니다. 초대 링크는 팀원에게 직접 전달합니다. 새 팀원은 비밀번호를 설정하고, 기존 팀원은 초대받은 이메일의 계정으로 로그인합니다.

고객 사이트에 상담함의 설치 코드를 붙입니다. 아래의 주소와 ID는 관리 화면에서 복사한 값으로 바뀝니다.

```html
<script defer src="https://helpdesk.example.com/widget/embed.js" data-inbox-id="INBOX_UUID"></script>
```

설치 후 고객 사이트에서 위젯을 열고 메시지를 보내면 상담함에 나타납니다. 상담원은 답변을 보내고 담당자를 지정하거나 대화를 종료할 수 있습니다.

상담함에서 **미배정**, **내 담당**, **안 읽음**을 선택해 처리할 대화를 찾을 수 있습니다. 신규 문의와 담당 배정은 **알림함**에 쌓이며, 이전 알림도 다시 열 수 있습니다.

상담원은 **내부 메모**에서 동료를 `@`로 선택해 처리할 내용을 남길 수 있습니다. 동료는 알림함에서 해당 메모를 열고, 상담 타임라인에서 담당 변경 이력을 확인할 수 있습니다. [내부 메모와 상담 인수인계](docs/specs/internal-notes-and-mentions.md)

고객 사이트의 로그인 회원과 상담을 연결하려면 관리 화면에서 회원 식별 출처를 만든 뒤, [사이트 서버 서명 및 위젯 연동 안내](apps/widget/README.md#로그인한-회원-연결)를 따릅니다. 상담원은 고객 프로필과 이전 문의를 같은 상담 화면에서 확인할 수 있습니다.

## 셀프 호스팅

운영에서는 HTTPS 리버스 프록시를 Helpdesk의 로컬 포트에 연결합니다. 기존 `Host`와 WebSocket 업그레이드 헤더를 전달하고, `HELPDESK_PUBLIC_ORIGIN`에 외부에서 사용하는 Helpdesk 주소를 지정합니다. [환경 변수 예시](.env.example)의 변수에 개별 PostgreSQL 비밀번호, `HELPDESK_RAILS_ENV=production`, 생성한 `SECRET_KEY_BASE`를 설정합니다. PostgreSQL과 Redis는 Compose 내부에서만 접속합니다. 서비스 데이터를 복구할 수 있도록 PostgreSQL 볼륨을 백업합니다.

고객과 상담원은 JPEG·PNG·WebP 이미지와 PDF를 보낼 수 있습니다. 외부 프록시에서 `/api/v1/attachments/uploads`의 요청 한도를 11 MiB로 허용하고, 복구 시 PostgreSQL과 같은 시점의 Compose `attachment_data` 볼륨을 함께 사용합니다. [상담 첨부 안내](docs/specs/conversation-attachments.md)

전화와 문자 연동은 [선택형 한국AI통신 커넥터](connectors/koreaaitel/README.md)에서 설정합니다.

### 상담원 브라우저 알림

콘솔 탭을 닫은 뒤에도 상담원 알림을 받으려면 HTTPS와 Web Push를 설정합니다. 아래 명령은 현재 백엔드 이미지로 VAPID 키 쌍을 생성합니다.

```sh
docker compose run --rm --no-deps backend bundle exec ruby -rweb_push \
  -e 'key = WebPush.generate_key; puts key.public_key; puts key.private_key'
```

첫 번째 값을 `HELPDESK_WEB_PUSH_PUBLIC_KEY`, 두 번째 값을 `HELPDESK_WEB_PUSH_PRIVATE_KEY`로 배포 환경에 저장합니다. `HELPDESK_WEB_PUSH_SUBJECT`에는 `mailto:helpdesk@example.com` 형식의 운영 연락처를 넣고, 같은 설정을 백엔드와 워커에 적용합니다. 워커는 지원 브라우저의 푸시 서비스에 HTTPS로 접속합니다.

상담원은 알림함에서 이 브라우저의 알림을 켜거나 끌 수 있습니다. 미설정 설치에서도 앱 알림함을 사용할 수 있습니다. 로그아웃하면 해당 세션에 연결된 브라우저 구독이 해제됩니다. 콘솔 세션이 만료된 뒤 알림을 열면 로그인과 권한 확인을 거칩니다. [상담원 알림 명세](docs/specs/agent-inbox-notifications.md)

### 고객 답변 이메일

고객은 위젯에서 주소를 확인하고 해당 상담의 이메일 알림을 켤 수 있습니다. 상담을 떠난 상태에서 답변이 오면 메일 링크를 받아 같은 상담으로 돌아옵니다. 이 기능을 제공하려면 [환경 변수 예시](.env.example)에 따라 Rails와 워커에 아래 값을 설정합니다.

- `HELPDESK_CUSTOMER_REPLY_ORIGIN`에는 고객이 접속하는 Helpdesk의 공개 HTTPS 주소를 넣습니다. 기존 `HELPDESK_PUBLIC_ORIGIN`을 함께 설정한 설치에서 고객 전용 값을 생략하면 첫 번째 공개 주소를 사용합니다.
- `HELPDESK_SMTP_HOST`, `HELPDESK_SMTP_PORT`, `HELPDESK_SMTP_FROM`에는 SMTP 릴레이와 발신 주소를 지정합니다. `HELPDESK_SMTP_SECURITY`는 기본값 `starttls` 또는 `tls`를 사용합니다. 릴레이가 인증을 요구하면 `HELPDESK_SMTP_USERNAME`과 `HELPDESK_SMTP_PASSWORD`를 둘 다 지정합니다.
- `SECRET_KEY_BASE`를 고정해서 재시작하거나 복구한 뒤에도 이메일 검증과 복귀 링크를 사용할 수 있게 합니다. 키와 SMTP 비밀번호는 배포 환경에 보관합니다.

배포한 뒤 **워크스페이스 설정 → 웹 상담함 → 고객 답변 이메일**에서 상담함별로 기능을 켭니다. 회원 식별을 연결한 상담함에는 위젯이 설치된 고객 사이트의 HTTPS 지원 페이지가 필요합니다. 상담원은 고객 정보에서 마스킹된 주소와 SMTP 접수 상태를 확인할 수 있습니다. [고객 답변 알림 명세](docs/specs/customer-reply-notifications.md)

## 개발

- [에이전트 및 개발 안내](AGENTS.md)
- [아키텍처](docs/architecture.md)
- [상담 기능 명세](docs/specs/conversations.md)
- [공개 계약](contracts/README.md)
- [브라우저 인수 테스트](tests/e2e/)
