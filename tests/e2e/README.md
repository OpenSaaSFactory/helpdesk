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

## 내부 메모·멘션·상담 인수인계

위 SMTP 환경을 사용한다. 인수인계 사례만 재현하려면 실행 명령 끝에 `-g 'private note and mention'`을 추가한다.

상담원 두 명과 고객 브라우저의 세션을 분리한다. 첫 상담원이 내부 메모에서 동료를 선택하고 담당을 이관하면, 다음 담당자가 개인 알림에서 메모를 열어 이력을 확인하고 공개 답변을 보낸다. 원래 위젯의 화면과 실시간 수신, 실제 SMTP로 받은 이메일, 새 브라우저의 이메일 인증 복귀에서는 공개 메시지의 범위를 확인한다. 화면 캡처는 Playwright 테스트 결과에 첨부한다.

## 이미지·파일 첨부

같은 SMTP 환경에서 `-g 'attachments survive'`로 첨부 사례를 단독 실행할 수 있다. 위젯에서 업로드를 한 번 실패시킨 뒤 이미지만 첫 문의로 보내고, 상담원이 이미지와 PDF를 답변으로 보낸다. 고객 위젯과 새 브라우저의 이메일 복귀 화면에서 원본 PDF를 내려받아 바이트가 일치하는지 확인한다. 이메일 화면에서 새 파일을 전송하면 상담원 타임라인에 나타난다.

일회용 Compose 프로젝트에서 `HELPDESK_E2E_ATTACHMENT_RESTART=1`을 설정하면 상담원 답변을 받은 뒤 Rails 컨테이너를 재시작하고 다운로드를 검증한다.

## 상담 태그·검색

기본 Compose 환경에서 `npm test -- conversation-tags-and-search.spec.js`를 실행한다. 관리자가 만든 태그를 두 상담원이 동시에 붙이고, 보관한 태그를 포함한 상담을 검색한다. 기본 타임라인 페이지 밖의 일치 메시지로 바로 이동하고, 다른 워크스페이스의 상담원이 태그와 결과에 접근할 수 없는지 확인한다.

## 저장 답변

기본 개발용 Compose에서 실행한다. 저장 답변 사례만 재현하려면 실행 명령 끝에 `-- saved-replies.spec.js`를 추가한다.

관리자와 상담원, 고객 브라우저를 분리한다. 관리자가 등록한 문구를 상담원이 버튼 또는 단축 코드로 초안에 삽입하고, 직접 고친 답변을 위젯에서 받는지 확인한다. 키보드와 조합 입력 이벤트, 모바일 화면, 길이 제한, 보관 반영, 조회 실패와 워크스페이스 전환도 검증한다.

## 팀 배정·보류·운영시간

기본 개발용 Compose에서 실행한다. 팀 배정 사례만 재현하려면 실행 명령 끝에 `-- team-routing.spec.js`를 추가한다. 상담원 알림과 자동 배정 상태를 확인할 수 있도록 워커도 기동한다.

관리자, 팀 상담원, 고객 브라우저를 분리한다. 상담함 운영시간과 고객 브라우저의 시간대를 다르게 설정하고 운영시간 밖의 안내와 실제 접수를 확인한다. 상담원은 팀 대기열에서 상담을 배정하고 보류한다. 원래 고객이 위젯에 다시 접속해 추가 문의를 보내면 같은 상담이 진행 목록으로 복귀한다. 관리자가 운영시간 제한을 해제하면 워커가 처리 한도에 여유가 있는 새 팀 담당자에게 배정하는지 확인한다.
