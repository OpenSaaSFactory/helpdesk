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

방문자 세션은 고객 사이트의 브라우저 저장소에 Helpdesk 주소와 상담함 ID별로 보관된다. iframe은 정해진 부모 출처와 토큰을 교환하며 API 요청에는 Bearer 토큰을 사용한다. 이 저장소를 사용할 수 없는 브라우저에서는 열린 페이지 안에서만 세션이 유지된다.

Compose는 이 디렉토리에서 정적 위젯 이미지를 빌드한다. 위젯을 제공하는 공개 주소에서 `/api/v1/`과 `/cable`도 함께 사용할 수 있어야 한다.
