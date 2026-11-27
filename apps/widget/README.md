# Helpdesk 웹 채팅 위젯

웹사이트에 공개 상담함 ID와 Helpdesk 주소를 지정한다.

```html
<script
  defer
  src="https://support.example.com/widget/embed.js"
  data-inbox-id="여기에-공개-상담함-UUID"
></script>
```

설치 코드는 고객 사이트에 문의 버튼을 추가하고, Helpdesk에서 제공하는 iframe을 연다. 사이트에 콘텐츠 보안 정책이 있으면 `script-src`, `style-src`, `frame-src`에 Helpdesk 주소를 추가한다.

익명 방문자 세션은 고객 사이트의 브라우저 저장소에 Helpdesk 주소와 상담함 ID별로 보관된다. iframe은 정해진 부모 출처와 토큰을 교환하며 API 요청에는 Bearer 토큰을 사용한다. 이 저장소를 사용할 수 없는 브라우저에서는 열린 페이지 안에서만 익명 세션이 유지된다.

## 로그인한 회원 연결

Helpdesk의 워크스페이스 설정에서 **회원 식별 출처**를 만들고 상담함에 연결한다. 발급된 서명 키는 고객 사이트 서버에 저장한다. Helpdesk의 배포 환경에는 식별 출처 키를 암호화하는 데 쓰는 고정 `SECRET_KEY_BASE`를 설정한다. 키를 발급한 설치에서는 재배포와 복구에도 같은 값을 사용한다.

### 사이트 서버에서 토큰 발급

다음은 Node.js 서명 함수 예시다. 사이트의 `GET /support/identity`에서 로그인 세션을 확인하고, 그 계정의 고정 ID로 이 함수를 호출해 `{ identity_token }`을 반환한다. 만료 시각은 발급 후 최대 5분이며, 위젯 회원 세션은 30분간 유효하다. 식별 출처의 서명 키를 교체하면 이전 키의 식별 증명과 해당 출처의 기존 위젯 회원 세션이 폐기된다.

```js
import { createHmac } from "node:crypto";

export function signHelpdeskMember(member) {
  const now = Math.floor(Date.now() / 1000);
  const claims = {
    iss: process.env.HELPDESK_IDENTITY_SOURCE_ID,
    aud: process.env.HELPDESK_INBOX_ID,
    sub: String(member.id),
    iat: now,
    exp: now + 120,
    profile: {
      name: member.name,
      email: member.email,
      phone: member.phone,
    },
  };
  const encoded = [{ alg: "HS256", typ: "JWT" }, claims]
    .map((value) => Buffer.from(JSON.stringify(value)).toString("base64url"))
    .join(".");
  const signature = createHmac("sha256", process.env.HELPDESK_IDENTITY_SIGNING_KEY)
    .update(encoded)
    .digest("base64url");
  return `${encoded}.${signature}`;
}
```

### 로그인한 페이지에 연결

위젯 로더가 준비되기 전에 `helpdesk:ready` 이벤트를 등록한다. `HelpdeskWidget.identify(inboxId, getIdentityToken)`은 위젯을 열거나 세션을 갱신할 때 콜백을 호출한다. 회원이 로그인한 페이지에서 아래와 같이 연결한다.

```js
const inboxId = "여기에-공개-상담함-UUID";

function connectMember() {
  window.HelpdeskWidget.identify(inboxId, async () => {
    const response = await fetch("/support/identity", { cache: "no-store" });
    if (!response.ok) throw new Error("회원 식별 증명을 발급받을 수 없습니다.");
    return (await response.json()).identity_token;
  });
}

window.addEventListener("helpdesk:ready", (event) => {
  if (event.detail.inboxId === inboxId) connectMember();
});
```

로그인 화면에서 위젯 로더가 이미 실행되었다면 로그인 성공 시 `connectMember()`를 호출한다. 계정을 바꿨을 때도 새 계정으로 이 함수를 다시 호출한다. 로그아웃 시 `window.HelpdeskWidget.clearIdentity(inboxId)`를 호출하면 이전 상담을 화면에서 지우고 회원 세션을 폐기한다.

회원의 세션 토큰은 iframe 메모리에만 보관한다. 회원은 같은 상담함에서 이용하던 문의를 이어가며, 완료한 상담 아래에서 **새 문의**를 열 수 있다. 로그인하지 않은 사이트에서는 기본 설치 코드만 사용하면 된다.

### 답변 이메일에서 같은 상담 열기

워크스페이스 설정에서 고객 답변 이메일을 켜고 이 위젯이 설치된 지원 페이지를 등록한다. 이메일의 복귀 화면은 이 주소로 상담 참조가 담긴 URL 프래그먼트를 전달한다. 위젯은 회원 식별 콜백을 등록할 때까지 회원 복귀 요청을 보류한다. 사이트가 로그인 과정에서 페이지를 이동하면 지원 페이지에 돌아올 때 이 프래그먼트를 유지한다.

사이트 라우터가 프래그먼트를 직접 처리하면 인증된 회원의 `identify`를 등록한 뒤 `HelpdeskWidget.openReply(inboxId, reference)`로 전달할 수 있다. 받은 참조를 서버 로그나 분석 이벤트에 남기지 않는다. 등록된 지원 페이지에서 원래 방문자의 유효한 익명 세션도 사용할 수 있으며, 세션을 잃은 방문자는 이메일 코드로 복귀할 수 있다. [고객 답변 알림 명세](../../docs/specs/customer-reply-notifications.md)

Compose는 이 디렉토리에서 정적 위젯 이미지를 빌드한다. 위젯을 제공하는 공개 주소에서 `/api/v1/`과 `/cable`도 함께 사용할 수 있어야 한다.
