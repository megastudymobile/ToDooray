# fixtures

`docs/dooray-api.md`를 실행해서 확인하는 자료다. macOS 앱의 테스트, 로컬 모의 서버(`tools/mock-dooray/server.py`), 이후의 Windows 앱이 같은 파일을 읽는다. 응답 본문은 실제 API와 같은 모양이고 내용은 지어낸 것이다.

## 시나리오: `scenarios/<이름>/`

동기화 한 번이 보내는 요청과 그 결과를 한 폴더에 담는다.

### `scenario.json`

```jsonc
{
  "description": "한 줄 설명",
  "tags": ["e2e"],                      // "e2e"가 있으면 실제 앱으로도 돌린다
  "now": "2026-11-19T12:00:00+09:00",   // 긴급도와 워크플로우 캐시 수명을 계산하는 시각
  "timeZone": "Asia/Seoul",             // "오늘"을 정하는 시간대
  "token": "test-token",                // Authorization은 "dooray-api test-token"이어야 한다
  "pageSize": 2,                        // 선택. 기본 100
  "maxPages": 1,                        // 선택. 기본 100. 목록 하나를 몇 페이지까지 읽을지
  "runs": 2,                            // 선택. 한 클라이언트로 동기화하는 횟수. 마지막 결과를 확인한다
  "requests": [
    {
      "method": "GET",                  // 선택. 기본 GET. 업무 고치기는 PUT, POST
      "path": "/project/v1/projects/3000000000000000001/posts",
      "query": { "toMemberIds": "…", "postWorkflowClasses": "registered,working", "page": "0", "size": "100" },
      "responses": [
        { "status": 429, "headers": { "Retry-After": "2" } },
        { "status": 200, "body": "responses/posts-3000000000000000001-0.json", "delayMs": 0 }
      ]
    }
  ],
  "expect": "expected.json"
}
```

요청을 고르는 규칙은 다음과 같다.

- `method`가 같아야 한다. 적지 않은 요청은 GET이다.
- `path`가 정확히 같고 `query`의 키와 값이 모두 같아야 한다. 순서는 상관없다. 적지 않은 키가 요청에 있으면 맞지 않는 것이다. `query`가 없으면 쿼리 없는 요청만 맞는다. 값이 `"*"`인 키는 그 키가 있기만 하면 어떤 값과도 맞는다. 바뀐 업무의 `updatedAt`처럼 확인 시각에 따라 바뀌는 값에 쓴다.
- `responses`는 그 요청이 올 때마다 차례로 하나씩 쓴다. 마지막 응답은 계속 되풀이한다.
- `body`와 `expect`는 이 폴더를 기준으로 한 경로다. 다른 시나리오의 파일을 `../basic/…`로 가리킬 수 있다. `body`가 없으면 빈 본문이다.
- `Authorization` 헤더가 다르면 401을 준다.
- 맞는 요청이 없으면 599를 준다. 테스트는 이것을 실패로 본다.

### `expected.json`

성공하는 시나리오는 정렬까지 끝낸 전체 목록을 적는다.

```jsonc
{
  "tasks": [
    { "id": "5000000000000000001", "key": "FE-1203", "urgency": "overdue", "state": "registered" }
  ],
  "projects": [{ "id": "3000000000000000001", "code": "FE" }],                    // 선택. 동기화가 돌려주는 프로젝트, 목록 순서대로
  "requestCounts": { "/project/v1/projects/3000000000000000001/workflows": 2 },  // 선택. 경로별 요청 횟수
  "maxConcurrentRequests": 4,                                                    // 선택. 동시에 처리 중이던 요청의 최댓값
  "milestones": {                                                                 // 선택. 동기화 뒤에 프로젝트별로 단계 목록을 부른다
    "3000000000000000002": { "milestones": [{ "id": "7000000000000000001", "name": "v1.0.0" }] },
    "3000000000000000001": { "error": "http" }
  },
  "notes": { "…": "사람이 읽는 설명" }                                             // 선택
}
```

`requestCounts`는 단계 목록을 부르기 전에 센다. `milestones`의 목록은 닫힌 단계를 뺀 뒤 API가 준 순서다.

`urgency`는 `overdue`, `dueToday`, `upcoming`, `noDue` 중 하나다. `state`는 내 담당자 상태이고 `registered`나 `working`이다. `key`는 `{프로젝트 코드}-{업무 번호}`다.

실패하는 시나리오는 오류 종류를 적는다.

```json
{ "error": "unauthorized" }
```

| `error` | 뜻 |
| --- | --- |
| `unauthorized` | HTTP 401 |
| `rateLimited` | 재시도 후에도 HTTP 429 |
| `http` | 그 밖의 2xx가 아닌 응답 |
| `api` | 2xx인데 `header.isSuccessful`이 `false` |
| `network` | 응답을 받지 못함 |
| `invalidResponse` | 본문이 규격과 다름 |

### 브리핑 수집 시나리오

`scenario.json`에 `scan`이 있으면 `fetchOpenTasks` 대신 브리핑 수집을 한 번 돌린다. 모의 서버는 `scan`을 읽지 않는다.

```jsonc
"scan": {
  "kind": "messenger",                                               // scanMessenger
  "defaultSince": "2026-12-02T09:00:00+09:00",                       // 이전 확인 시각이 없는 방의 기준 시각
  "roomSince": { "2000000000000000002": "2026-12-02T11:00:00+09:00" } // 방별 이전 확인 시각
}
"scan": { "kind": "taskChanges", "since": "2026-12-02T09:00:00+09:00" } // scanTaskChanges
```

`now`가 수집의 끝 시각이다. `expected.json`은 종류마다 모양이 다르다. 두 종류 모두 위의 `requestCounts`와, 보낸 요청 전체 수인 `requestTotal`을 선택으로 적는다. 401처럼 수집 전체가 실패하면 `{ "error": "unauthorized" }`만 적는다.

```jsonc
// messenger
{
  "messages": [
    // 방은 수정 시각이 최근인 순, 방 안은 오래된 순. sender는 "member:<이름>", "me:<이름>", "bot"
    { "room": "…", "id": "…", "sentAt": "…", "roomKind": "direct", "roomTitle": "", "sender": "member:이동료", "text": "…" }
  ],
  "checked": ["2000000000000000001"],  // 끝까지 읽어 now로 확인한 방
  "roomCount": 4, "faults": 0, "gaps": 0, "unidentified": 0
}
// taskChanges
{
  "tasks": [                           // 수정 시각이 최근인 순. roles는 assignee, author, cc를 정렬해 적는다
    { "id": "…", "key": "FE-301", "subject": "…", "roles": ["assignee"], "author": "박팀장", "isNew": false,
      "updatedAt": "…", "dueDate": null, "workflow": "진행 중", "closed": false, "body": null,
      "comments": [{ "id": "…", "createdAt": "…", "author": "최기획", "isMine": false, "text": "…" }] }
  ],
  "others": [{ "id": "…", "key": "APP-121", "subject": "…", "author": "최기획", "createdAt": "…" }],
  "projectCount": 2,
  "issues": ["postsFailed:FE", "commentLimit:OPS-41"]  // ScanIssue의 이름과 인자, 생긴 순서대로
}
```

## 규칙 표: `rules/<규칙>.json`

네트워크 없이 확인하는 규칙이다. 파일마다 `cases` 배열이 있고 각 항목은 입력과 `expect`를 가진다.

| 파일 | 규칙 | 입력 |
| --- | --- | --- |
| `urgency.json` | 긴급도 | `now`, `timeZone`, `dueDate` |
| `selection.json` | 업무 선별 규칙 1–4와 직접 지정. 판정은 `expect`, 직접 지정 여부는 `direct` | `me`, `workflows`(ID → class), 업무의 `workflowClass`, API 모양 그대로의 `users.to` |
| `ordering.json` | 정렬과 동률 처리 | `now`, `timeZone`, 순서를 섞은 `tasks` |
| `jev-judgment.json` | Jev 판정의 기준(`thresholds`: 트리거와 바로 실행)과 메신저 질문 배정(`routes`) | 질문별 확률 `answers`, 메시지의 `roomKind`·`sender`·`mine` |

## 릴리스: `releases/`

GitHub `GET /repos/megastudymobile/ToDooray/releases/latest`의 응답과 같은 모양이다. 앱은 `tag_name`, `html_url`, `assets[].name`, `assets[].browser_download_url`만 읽는다.

| 파일 | 내용 |
| --- | --- |
| `latest.json` | `v9.9.9`. `.zip`과 `.dmg` 자산이 있어 받기 주소는 `.dmg`다. 모의 서버가 내준다 |
| `zip-only.json` | `v1.0.1`. `.zip` 자산뿐이라 받기 주소는 릴리스 페이지다 |

모의 서버는 시나리오와 상관없이 `GET /releases/latest`에 `latest.json`을 준다. 이 요청은 `Authorization`을 보지 않고 시나리오의 요청 기록에도 들어가지 않는다. 받은 요청의 `User-Agent`와 `Accept`는 `GET /__mock/releases`로 본다.

Debug 앱의 업데이트 확인을 이 주소로 돌리려면 `TODOORAY_RELEASES_URL`이나 `TODOORAY_CONFIG` 파일의 `releasesURL`을 쓴다. `TODOORAY_CONFIG`를 쓰면서 둘 다 없으면 업데이트를 확인하지 않는다. `TODOORAY_VERSION`은 앱 버전을 고정한다.

## 메일: `mail/`

Dooray 메일 IMAP 클라이언트(`Sources/DooraySync/Mail/`)의 테스트 자료다. 주소, 이름, 제목, 본문은 모두 지어낸 것이다.

| 파일 | 내용 |
| --- | --- |
| `session-search.txt` | 로그인부터 로그아웃까지의 대화. EUC-KR 인코딩 낱말 제목(한 글자가 두 낱말에 나뉨), 리터럴 제목, 그룹 주소, 따옴표 이스케이프, 요청하지 않은 FETCH, `since`보다 오래된 메일에서 멈추기 |
| `session-collect.txt` | 목록 뒤에 최근 메일 본문을 `BODY.PEEK[]<0.262144>`로 받는다. 본문은 `multipart-attachment.eml` |
| `session-auth-failed.txt` | `LOGIN`에 `NO [AUTHENTICATIONFAILED]` |
| `session-many.txt` | 150통이 모두 `since` 뒤. 35통씩 네 번 받고 확인 범위가 불완전하다 |
| `session-stale.txt` | UIDVALIDITY가 바뀐 받은편지함 |
| `euckr-subject.eml` | EUC-KR 제목과 보낸 사람 이름, EUC-KR base64 본문 |
| `quoted-printable.eml` | UTF-8 quoted-printable 본문, 접힌 `Content-Type` |
| `html-only.eml` | HTML만 있는 메일. 스크립트, 스타일, 주석, 링크 주소는 본문에 남지 않는다 |
| `multipart-attachment.eml` | `multipart/mixed` 안의 `multipart/alternative`와 첨부 두 개 |
| `euckr-8bit.eml` | 인코딩 없이 8비트로 온 EUC-KR 본문(`ks_c_5601-1987`) |

대화 파일의 `S: `줄은 서버가 보내는 바이트이고 줄마다 CRLF가 붙는다. `C: `줄은 앱이 보내야 하는 명령 한 줄이다. 리터럴 `{n}`의 길이는 뒤따르는 `S: `줄을 CRLF로 이은 바이트 수다.

## Jev 판정: `briefing/jev/`

Jev 클라이언트(`Sources/Briefing/Jev/JevClient.swift`)의 응답 자료다. 모양은 TypeSafe OpenAPI(`POST /v1/systemone`)의 `SystemOneResponse`·`HTTPBadRequestError`와 같고, 확률과 토큰 수는 지어낸 것이다.

| 파일 | 내용 |
| --- | --- |
| `answer-asks-me.json` | `asks_me` 질문 하나의 Noul 답(0.97) |
| `answer-group.json` | 그룹 방 메시지에 물은 `asks_me`·`team`·`outage` 세 질문의 답 |
| `answer-missing.json` | 물은 질문의 답이 빠진 200 응답. 해석 실패가 된다 |
| `unknown-model.json` | 모델 ID가 틀렸을 때의 400 본문 |
| `virtual-cases.json` | spec #2 실측의 가상 사례 24건과 한국어 문구 확률(`ko`). 감시기 테스트가 놓침 0/10, 불필요한 실행 2/12를 확인한다 |
