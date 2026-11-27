# Helpdesk 브라우저 테스트

빈 개발용 Compose 프로젝트를 기동한다. 아래 예시는 포트 43001을 사용한다.

```sh
HELPDESK_API_PORT=43001 docker compose -p helpdesk-e2e up --build --wait
cd tests/e2e
npm ci
npx playwright install chromium
HELPDESK_E2E_PROJECT=helpdesk-e2e HELPDESK_E2E_URL=http://127.0.0.1:43001 npm test
```

기존 Chromium 계열 브라우저로 실행하려면 `HELPDESK_CHROME_PATH`에 실행 파일의 절대 경로를 지정한다. 테스트는 이 개발용 프로젝트에 임의의 상담원과 워크스페이스를 생성한다. 실제 외부 페이지와 같은 별도 출처에서 iframe을 열어 메시지 전송, Action Cable 수신, 담당자 배정, 종료와 다시 열기, 연결 복구, 새로고침 후 기록 조회를 검증한다.

## 최초 설치부터 첫 답변까지

저장소 루트에서 초기 설정 이력이 없는 별도의 Compose 프로젝트로 실행한다. 설치당 초기 설정은 한 번 실행할 수 있으므로 재검증에는 새로운 테스트 프로젝트를 사용한다.

```sh
export HELPDESK_SETUP_TOKEN="$(openssl rand -hex 32)"
HELPDESK_API_PORT=43002 docker compose -p helpdesk-onboarding-e2e up --build --wait
cd tests/e2e
HELPDESK_E2E_PROJECT=helpdesk-onboarding-e2e HELPDESK_E2E_URL=http://127.0.0.1:43002 \
  HELPDESK_E2E_SETUP_TOKEN="$HELPDESK_SETUP_TOKEN" npm test -- onboarding.spec.js
```

테스트는 운영자, 초대받은 상담원, 방문자를 분리한다. 빈 서버의 관리자 설정, 위젯 설치 코드와 팀원 초대 링크의 클립보드 복사, 초대 수락, 별도 출처에서 받은 첫 문의와 위젯 답변을 검증한다. 기존 계정이 비밀번호로 로그인해 새 워크스페이스에 합류하는 흐름도 별도로 확인한다.

## 회원 식별과 상담 이력

저장소 루트에서 개발용 Compose 프로젝트에 고정 `SECRET_KEY_BASE`를 지정해 실행한다.

```sh
export SECRET_KEY_BASE="$(openssl rand -hex 64)"
HELPDESK_API_PORT=43003 docker compose -p helpdesk-identity-e2e up --build --wait
cd tests/e2e
HELPDESK_E2E_PROJECT=helpdesk-identity-e2e HELPDESK_E2E_URL=http://127.0.0.1:43003 \
  HELPDESK_E2E_IDENTITY=1 npm test -- customer-identity.spec.js
```

테스트는 관리자 콘솔에서 식별 출처를 만들고 상담함에 연결한다. 별도 출처의 사이트 서버가 서명한 토큰으로 두 브라우저가 같은 고객의 상담을 이어가고, 상담원이 별도의 새 문의에서 기존 문의 내역을 다시 열 수 있는지 확인한다. 계정 전환 후 이전 세션으로 기록에 접근하는 경우도 검증한다.

## 미배정, 안 읽음, 상담원 알림

```sh
HELPDESK_API_PORT=43004 docker compose -p helpdesk-inbox-e2e up --build --wait
cd tests/e2e
HELPDESK_E2E_PROJECT=helpdesk-inbox-e2e HELPDESK_E2E_URL=http://127.0.0.1:43004 \
  npm test -- agent-inbox-notifications.spec.js
```

방문자와 두 상담원의 브라우저 저장소를 분리한다. 한 상담원의 두 탭에서 읽음 요청을 거꾸로 서버에 도착시키고, 개인별 안 읽음 상태와 대기열 갱신을 관찰한다. 다른 상담원이 다음 페이지를 조회하는 중 담당자를 바꾸는 경우와, 알림 확인 후 새로고침으로 기록을 복원하는 경우도 확인한다.

브라우저 푸시 검증에는 설치된 Google Chrome과 [VAPID 설정](../../README.md#상담원-브라우저-알림)을 사용한다. 같은 명령에 `HELPDESK_E2E_WEB_PUSH=1`을 추가하면 실제 푸시 구독을 등록하고, 상담함 탭을 닫은 사이에 방문자가 문의한다. Chrome에서 수신과 알림 표시 이벤트를 확인한 뒤, 서비스 워커에 테스트 클릭 이벤트를 전달해 얻은 주소로 접속한다. 로그인 후 해당 대화가 열리고, 로그아웃 시 이 브라우저의 구독이 해제되는지 확인한다.

운영체제의 실제 알림 클릭을 함께 검증하려면 `HELPDESK_E2E_WEB_PUSH_HEADED=1`과 `HELPDESK_E2E_WEB_PUSH_NATIVE_CLICK=1`을 추가한다. Chrome의 운영체제 알림이 허용된 환경에서 실행하고, 테스트가 클릭을 기다릴 때 Helpdesk 알림을 누른다.

## 고객이 떠난 뒤 답변 이메일

저장소 루트에서 로컬 Helpdesk와 Mailpit을 시작한다. SMTP 포트는 Compose 내부에서 사용하고, Mailpit 화면과 API는 `127.0.0.1:43016`에 바인딩한다. [Mailpit SMTP](https://mailpit.axllent.org/docs/configuration/smtp/) · [Mailpit API](https://mailpit.axllent.org/docs/api-v1/)

```sh
export SECRET_KEY_BASE="$(openssl rand -hex 64)"
HELPDESK_API_PORT=43006 HELPDESK_CUSTOMER_REPLY_ORIGIN=http://127.0.0.1:43006 \
  HELPDESK_SMTP_HOST=mailpit HELPDESK_SMTP_PORT=1025 HELPDESK_SMTP_SECURITY=plain \
  HELPDESK_SMTP_FROM=helpdesk@example.test HELPDESK_CUSTOMER_REPLY_DELAY_SECONDS=2 \
  HELPDESK_CUSTOMER_REPLY_PRESENCE_SECONDS=6 \
  docker compose -f compose.yaml -f tests/e2e/compose.smtp.yaml -p helpdesk-customer-reply-e2e up --build --wait
cd tests/e2e
HELPDESK_E2E_PROJECT=helpdesk-customer-reply-e2e HELPDESK_E2E_URL=http://127.0.0.1:43006 \
  HELPDESK_E2E_CUSTOMER_REPLY=1 npm test -- customer-reply-notifications.spec.js
```

브라우저를 상담원, 원래 고객, 복귀한 고객으로 분리한다. 테스트 수신함에서 인증 코드와 답변 이메일을 받아 연속 답변이 한 통으로 묶이는지 검사한다. 익명 고객은 추가 인증 후 답변하고 수신을 철회한다. 회원은 두 번째 브라우저에서 읽었을 때 발송이 제외되는지 확인하고, 이전 상담의 이메일 링크로 돌아와 로그인해 해당 상담을 연다.
