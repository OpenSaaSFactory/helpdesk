# Helpdesk 개발 안내

Helpdesk는 웹사이트 방문자와 상담원을 연결하는 셀프 호스팅 고객 상담 서비스다. 제품과 배포 구성은 이 저장소에서 관리한다.

## 작업에 필요한 문서

- 시스템 구성과 각 앱의 책임은 [아키텍처](docs/architecture.md)를 읽는다.
- 상담 흐름과 인수 조건은 [상담 기능 명세](docs/specs/conversations.md)를 읽는다.
- 첫 관리자 설정, 위젯 설치, 팀원 초대에는 [초기 설정과 팀원 초대 명세](docs/specs/onboarding.md)를 읽는다.
- 회원 연동, 방문자 세션, 고객별 이전 문의에는 [고객 식별과 상담 이력 명세](docs/specs/customer-identity-and-history.md)를 읽는다.
- 상담원별 읽음 상태, 미배정 목록, 개인 알림에는 [안 읽음·미배정·상담원 알림 명세](docs/specs/agent-inbox-notifications.md)를 읽는다.
- 고객이 위젯을 닫은 뒤 받는 이메일과 상담 복귀에는 [고객이 떠난 뒤 답변 알림 명세](docs/specs/customer-reply-notifications.md)를 읽는다.
- 상담원끼리 남기는 메모, 동료 호출, 담당 변경 이력에는 [내부 메모와 상담 인수인계 명세](docs/specs/internal-notes-and-mentions.md)를 읽는다.
- 고객과 상담원이 주고받는 이미지와 파일에는 [이미지·파일 첨부 명세](docs/specs/conversation-attachments.md)를 읽는다.
- 상담 분류와 과거 기록 찾기에는 [상담 태그·검색 명세](docs/specs/conversation-tags-and-search.md)를 읽는다.
- 팀에서 공통으로 쓰는 답변 문구에는 [저장 답변 명세](docs/specs/saved-replies.md)를 읽는다.
- 팀별 상담 대기열과 응대 시간에는 [팀 배정·보류·운영시간 명세](docs/specs/team-routing-and-business-hours.md)를 읽는다.
- [설계 결정 기록](docs/adr/)에는 주요 결정의 근거와 영향이 있다.
- 외부에 노출하는 인터페이스 작업은 [공개 계약 안내](contracts/README.md)에서 시작한다.

## 설계와 코드 변경

- 사용자에게 보이는 동작, 앱 간 책임, 공개 계약을 바꾸는 PR에는 해당 문서 변경과 검증 결과를 함께 담는다.
- 중요한 설계의 근거는 ADR에 남긴다. 기존 결정을 변경하면 새 ADR에서 대체한 기록을 연결한다.
- 기획 중인 동작은 초안 또는 검토 항목으로 표시한다. 구현이 끝나면 검증한 동작을 기준으로 문서를 갱신한다.
- 워크스페이스 경계, 상담 기록 저장, 커넥터 의존성을 변경하는 작업은 관련 설계와 인수 조건을 먼저 확인한다.

## 검증

[백엔드 실행 안내](apps/backend/README.md)에 PostgreSQL 테스트와 초기 워크스페이스 생성 방법이 있다. 위젯과 상담원 콘솔을 연결한 변경은 [브라우저 인수 테스트](tests/e2e/README.md)로 검증한다. 한국AI통신 변경에는 `node --test connectors/koreaaitel/adapter.test.mjs`를 실행한다. 문서 변경에는 `git diff --check`와 상대 링크를 확인한다.
