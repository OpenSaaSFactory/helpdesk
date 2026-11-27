# 공개 계약

구현된 HTTP 동작은 [Helpdesk HTTP API v1](openapi/helpdesk.v1.yaml)에 버전 관리한다. 어댑터 인터페이스는 [채널 커넥터 v1](connectors/channel.v1.yaml)에 있다.

| 위치 | 계약 범위 |
| --- | --- |
| [`openapi/`](openapi/) | 상담원 콘솔, 위젯, 외부 클라이언트가 사용하는 HTTP API의 경로, 요청과 응답, 인증과 오류를 명세한다. |
| [`connectors/`](connectors/) | 채널 커넥터가 제공하는 작업, 발신 요청과 결과, 수신 이벤트, 재시도와 중복 처리 규칙을 명세한다. |

## 실시간 알림

`/cable`에서 Action Cable의 `actioncable-v1-json`을 사용한다. 연결할 때 보조 WebSocket 서브프로토콜로 `helpdesk.session.<token>`을 함께 제안한다. 구독 식별자는 채널 이름 `HelpdeskChannel`과 `audience`를 받으며, 상담원 구독은 `workspace_id`도 전달한다.

서버는 `message.created` 또는 `conversation.changed`를 `type`으로, 갱신할 대화 ID를 `conversation_id`로 보낸다. 클라이언트는 알림을 받거나 재연결하면 HTTP로 필요한 최신 기록을 다시 읽는다. 계약과 이에 의존하는 구현 및 검증은 같은 PR에서 갱신한다.

상담원은 `agent_notifications` 구독으로 개인 알림함과 읽음 상태의 변경을 받는다. `notification.changed`를 받으면 알림함을, `conversation.read_changed`를 받으면 `conversation_id`의 읽음 상태와 상담 목록을 다시 조회한다. 이 구독은 현재 상담원과 워크스페이스 멤버십에 묶인다.
