# Helpdesk 아키텍처

방문자의 채팅 위젯과 상담원 콘솔은 같은 Helpdesk 주소의 HTTP API와 WebSocket을 사용한다. 실행 방법은 [저장소 안내](../README.md)에 있다.

## 실행 구성

셀프 호스팅 운영자는 Docker Compose 단위로 Helpdesk를 설치한다. Nginx가 사용자 요청을 받고, 웹과 백엔드, 위젯을 각각의 진입점으로 연결한다. 백엔드의 웹 프로세스와 워커는 같은 Rails 이미지를 다른 명령으로 실행한다.

| 위치 | 책임 |
| --- | --- |
| `apps/web/` | Next.js 상담원 콘솔. 상담 목록과 대화 화면, 운영 설정을 제공한다. |
| `apps/backend/` | Rails API, 인증과 권한 검사, 상담 상태 변경, Action Cable 실시간 연결, Sidekiq 작업을 담당한다. |
| `apps/widget/` | 고객 사이트에 포함하는 채팅 위젯을 독립 빌드한다. 위젯 화면은 iframe에서 실행한다. |
| `contracts/` | 위젯·콘솔이 사용하는 HTTP API 및 별도 프로세스에서 실행하는 채널 커넥터 계약을 관리한다. |
| `connectors/koreaaitel/` | 전화·문자 등 외부 채널을 연결하는 선택형 한국AI통신 어댑터를 둔다. |
| `deploy/` | 셀프 호스팅 설치와 Nginx 라우팅 구성을 둔다. |

Nginx는 `/api/v1/`과 `/cable`을 Rails에 연결하고, `/widget/`은 독립 위젯 빌드로, 나머지 화면 경로는 Next.js로 연결한다. 방문자 토큰은 고객 사이트의 출처별로 보관한다. 위젯 프레임과 설치 스크립트는 서로의 출처와 창을 확인한 뒤 토큰을 주고받는다.

## 메시지가 전달되는 흐름

1. 백엔드가 메시지 전송 요청을 받아 발신 권한과 대화 범위를 검사한다.
2. 메시지와 후속 처리에 필요한 아웃박스 레코드를 같은 PostgreSQL 트랜잭션으로 저장한다.
3. Sidekiq 워커가 커밋된 아웃박스 이벤트를 PostgreSQL에서 읽고, Redis를 통해 Action Cable로 변경 알림을 발행한다. Redis가 복구되거나 워커를 재시작하면 아직 발행하지 않은 아웃박스 레코드를 처리한다.
4. 클라이언트는 변경 알림을 받거나 다시 연결될 때 HTTP API로 대화 기록을 조회한다. 같은 알림이 반복되어도 조회 결과로 화면을 갱신한다.

PostgreSQL이 상담 상태와 메시지 기록의 기준이다. 방문자 세션은 자기 대화만 구독하고, 상담원 세션은 현재 멤버십이 있는 워크스페이스만 구독한다. 실시간 이벤트를 보낼 때도 권한을 확인한다.

## 선택형 외부 채널

전화와 문자 발신은 선택형 어댑터 프로세스로 요청한다. 연결된 워크스페이스의 관리자가 사용하며, 접수 결과와 서명 검증을 거친 수신 이벤트는 Helpdesk의 채널 이력에 저장한다. 웹 채팅은 기본 Compose로 실행한다. [채널 커넥터 계약](../contracts/connectors/README.md)

## 첫 실행과 팀원 관리

Next.js가 최초 관리자 설정과 팀원 수락 화면을 제공한다. Rails는 설치 상태를 잠그고 초기 계정과 상담함을 PostgreSQL에 저장한다. 관리자 초대는 워크스페이스에 묶이고, 발급한 일회용 링크로 전달한다. [초기 설정과 팀원 초대](specs/onboarding.md)

## 설계 근거와 계약

- [런타임 책임과 배포 단위](adr/0001-runtime-boundaries.md)
- [선택형 채널 커넥터](adr/0002-optional-channel-connectors.md)
- [첫 관리자 설정 권한과 초대 링크](adr/0003-installation-bootstrap-and-invitations.md)
- [HTTP API와 커넥터 계약](../contracts/README.md)
