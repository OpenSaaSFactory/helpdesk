# 0008. 비공개 첨부 저장소와 메시지 연결

상태는 채택됨이다.

## 배경

오류 화면이나 영수증을 고객과 상담원이 같은 상담에서 주고받는다. 파일은 고객 브라우저를 다시 열거나 이메일 복귀로 인증한 뒤에도 같은 상담에서 읽을 수 있어야 한다.

## 결정

- Rails는 업로드 세션과 상담 범위에 묶인 요청 ID로 파일을 임시 보관한다. 크기와 형식, 검사 결과를 확인한 뒤 첨부 ID를 반환한다. 클라이언트는 이 ID를 공개 메시지 요청에 전달한다.
- PostgreSQL 트랜잭션과 행 잠금으로 첨부, 메시지, 아웃박스를 함께 저장한다. 첨부에 순서를 부여하고 재시도에서 원래 목록을 비교한다. 정리 워커는 행 잠금으로 연결 여부와 만료 시각을 다시 확인한다.
- 이미지 원본을 내려받을 수 있고, 미리보기는 libvips로 생성한 JPEG를 사용한다. PDF 구조는 qpdf로 검사한다. 검사 도구 실행 시간과 메모리, 처리 가능한 이미지 크기를 제한한다. 파일명은 표시와 다운로드에 사용하고 저장 키는 서버가 발급한다. [libvips 썸네일](https://www.libvips.org/API/current/using-vipsthumbnail.html) · [qpdf 검사](https://qpdf.readthedocs.io/en/stable/cli.html#option-check)
- 기본 저장소는 Rails와 Sidekiq가 공유하는 비공개 Compose 볼륨이다. 확장 설치는 Rails `config.x.attachment_store` 팩토리로 `stage`, `publish`, `read`, `delete`, `prune_orphans`를 구현한 저장소를 제공한다.

## 영향

운영자는 PostgreSQL과 첨부 볼륨을 같은 백업 시점으로 보관·복구한다. 파일을 읽을 때 메시지와 상담 권한을 다시 확인한다. 답변 이메일에는 기존 상담 복귀 링크가 담기고, 첨부는 인증 후 상담 화면에서 열 수 있다. [기능 명세](../specs/conversation-attachments.md)
