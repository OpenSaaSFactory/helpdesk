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
