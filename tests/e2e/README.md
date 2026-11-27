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
