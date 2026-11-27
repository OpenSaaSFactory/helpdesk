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

상담원용 `agent` 구독은 내부 메모가 추가되면 `conversation.timeline_changed`와 `conversation_id`를 받는다. 상담원 콘솔은 이 신호와 `conversation.changed`를 받아 타임라인을 다시 조회한다. 멘션 알림의 `timeline_entry_id`는 같은 상담의 `timeline?around=`에 전달한다. 담당자만 바뀌면 `conversation.changed`는 상담원 구독으로 전달된다. 고객 위젯은 공개 메시지와 상담 상태의 갱신 신호를 받는다. 고객 이메일 복귀 화면은 HTTP로 공개 메시지를 갱신한다.

태그 연결이 변경되면 `conversation.tags_changed`와 `conversation_id`로 목록과 상세를 갱신한다. 카탈로그가 바뀌면 상담원 워크스페이스 구독에서 `workspace.tags_changed` 또는 `workspace.routing_changed`를 받는다. 메시지에서 일치한 검색 결과의 `message_id`는 타임라인의 `around_message`로 연다.

첨부는 [`conversation-attachments.v1.yaml`](openapi/conversation-attachments.v1.yaml)의 인증된 업로드와 다운로드를 사용한다. 파일이 있는 공개 메시지에는 첨부 메타데이터가 포함되고, 전송 재시도는 본문과 첨부 ID의 순서를 함께 비교한다.
