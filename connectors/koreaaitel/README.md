# 선택형 한국AI통신 커넥터

한국AI통신 발신 API와 서명된 콜백을 Helpdesk의 [채널 커넥터 계약](../../contracts/connectors/README.md)에 맞게 변환합니다. 어댑터 모듈 또는 독립 HTTP 서비스를 다른 제품에서도 사용할 수 있습니다.

## Helpdesk에 설치

먼저 기본 Compose로 Helpdesk를 시작해 연결할 워크스페이스를 만듭니다. 비밀 값은 Compose가 읽는 로컬 환경 파일이나 배포 환경 변수로 전달합니다.

| 환경 변수 | 값 |
| --- | --- |
| `HELPDESK_CONNECTOR_WORKSPACE_ID` | 연동을 활성화할 Helpdesk 워크스페이스 UUID |
| `HELPDESK_CONNECTOR_TOKEN` | Helpdesk와 어댑터 사이에서 공유하는 임의 토큰. 최소 32자 |
| `KOREAAITEL_ACCOUNT_ID`, `KOREAAITEL_API_KEY` | 사용할 한국AI통신 계정과 API 키 |
| `KOREAAITEL_SMS_FROM` | 문자 발신이 허용된 번호 |
| `KOREAAITEL_CALL_FROM`, `KOREAAITEL_CALL_FLOW_ID` | 전화 발신이 허용된 번호와 실행할 콜 플로우 ID |
| `KOREAAITEL_PUBLIC_ORIGIN`, `KOREAAITEL_SIGNING_KEY` | 콜백이 도착하는 공개 HTTPS Helpdesk 주소와 한국AI통신 서명 키 |

```sh
docker compose -f compose.yaml -f compose.koreaaitel.yaml up --build --wait
```

연결한 워크스페이스의 관리자 계정으로 전화와 문자를 요청하고 채널 이력을 조회합니다. 문자 상태와 수신 문자를 받으려면 한국AI통신에서 `/connectors/koreaaitel/webhooks/messages`로 해당 문자 이벤트를 등록합니다. 발신 전화 요청에는 `/connectors/koreaaitel/webhooks/calls` 콜백을 자동 지정합니다. 콜백이 서명에 사용하는 등록 URL과 실제 공개 URL은 일치해야 합니다.

구현에 사용한 공급자 계약은 [문자 발신](https://platform.koreaaitel.com/docs/api/messages/sendMessage) · [전화 발신](https://platform.koreaaitel.com/docs/api/calls/createCall) · [문자 웹훅](https://platform.koreaaitel.com/docs/webhooks/message) · [서명 검증](https://platform.koreaaitel.com/docs/webhooks/signature-verification)에 있습니다.

## 다른 서비스에서 사용

Node.js에서 `createKoreaAITelAdapter(config)`를 가져와 `send(command)`와 `event(kind, rawForm, signature)`를 사용하거나, 이 디렉토리의 컨테이너를 실행하고 [HTTP 계약](../../contracts/connectors/channel.v1.yaml)을 사용합니다. 컨테이너의 `CONNECTOR_EVENT_URL`은 서명 검증이 끝난 이벤트를 저장하는 서비스의 내부 주소입니다. 호출자는 발신 요청 ID와 결과를 영구 저장하고 웹훅의 `event_id`를 기준으로 중복 처리를 막습니다.

테스트는 `node --test connectors/koreaaitel/adapter.test.mjs`로 실행합니다.
