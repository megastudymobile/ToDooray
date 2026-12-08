# Dooray API 규격

ToDooray가 쓰는 Dooray 공식 API와 업무 선별 규칙을 적는다. macOS 앱과 이후의 Windows 앱이 이 문서와 `fixtures/`를 같은 기준으로 쓴다.

근거는 두 가지다. 호출 형식은 `@bifos/dooray-cli` 0.33.1의 소스에서 확인했다. 응답 필드는 2026-11-19에 실제 계정으로 받은 업무 241건의 구조에서 확인했다.

브리핑 수집의 호출 형식은 dooray-slack-briefing 저장소의 Kotlin CLI(`DoorayHttpClient.kt`, `DoorayServicesClient.kt`)에서 확인했다. 메신저 응답, 업무 댓글, 업무 본문의 구조는 2026-12-02에 같은 CLI의 개인 API 토큰으로 실제 계정을 읽어 키 이름과 값의 형식만 확인했다. 값은 보지 않았다. 메신저 API는 개인 API 토큰으로 열린다.

## 공통

- 기본 주소는 `https://api.dooray.com`이다. 공공 테넌트는 주소가 다르므로 설정에서 바꿀 수 있어야 한다.
- 모든 요청에 `Authorization: dooray-api {개인 API 토큰}` 헤더를 붙인다.
- 응답은 `{ "header": { "isSuccessful": bool, "resultCode": int, "resultMessage": string }, "result": ..., "totalCount": int }` 형태다. `header.isSuccessful`이 `true`가 아니면 실패로 처리한다.
- 목록은 `page`(0부터)와 `size`(최대 100)로 나눠 받는다. 받은 개수가 `totalCount`에 닿을 때까지 `page`를 올린다.
- 쿼리 값의 `+`는 `%2B`로 보낸다. 그대로 보내면 서버가 공백으로 읽어 `+09:00` 같은 시간대가 깨진다.
- 호출 한도를 넘으면 HTTP 429가 온다. 한도 수치는 확인하지 못했다. 동시 요청 수를 제한하고 429에는 간격을 늘려 다시 시도한다.
- HTTP 401은 토큰이 틀렸거나 만료됐다는 뜻이다.

## 호출

| 목적 | 요청 |
| --- | --- |
| 내 멤버 ID | `GET /common/v1/members/me` |
| 내가 속한 프로젝트 | `GET /project/v1/projects?member=me&page=&size=` |
| 프로젝트의 워크플로우 | `GET /project/v1/projects/{projectId}/workflows` |
| 프로젝트의 단계 | `GET /project/v1/projects/{projectId}/milestones?page=&size=` |
| 프로젝트의 내 담당 업무 | `GET /project/v1/projects/{projectId}/posts?toMemberIds={내 ID}&postWorkflowClasses=registered,working&page=&size=` |
| 멤버 이름 | `GET /common/v1/members/{memberId}` |
| 내 메신저 대화방 | `GET /messenger/v1/channels` |
| 대화방의 최근 메시지 | `GET /messenger/v1/channels/{channelId}/logs?size=` |
| 프로젝트의 바뀐 업무 | `GET /project/v1/projects/{projectId}/posts?order=-postUpdatedAt&updatedAt={기준 시각}&page=&size=` |
| 업무의 최근 댓글 | `GET /project/v1/projects/{projectId}/posts/{postId}/logs?order=-createdAt&page=0&size=20` |
| 업무 본문 | `GET /project/v1/projects/{projectId}/posts/{postId}` |

전 프로젝트의 업무를 한 번에 주는 호출은 CLI에 없다. 프로젝트마다 한 번씩 부른다.

단계 목록은 동기화 때 부르지 않는다. 사용자가 설정에서 그 프로젝트의 단계를 볼 때만 부른다.

## 쓰는 필드

`members/me`의 `result`에서는 `id`만 쓴다.

프로젝트 항목에서는 `id`와 `code`를 쓴다.

단계 항목에서는 `id`와 `name`을 쓴다. 둘은 반드시 있어야 한다. CLI가 읽는 필드는 이 둘뿐이고, 그 밖의 모양은 공개 API에서 확인하지 못했다. 그래서 닫힌 단계는 다음처럼 너그럽게 거른다.

- `status`가 문자열 `closed`이면 뺀다.
- `closedAt`이 있고 `null`이 아니면 뺀다. 값의 형식은 보지 않는다.
- 둘 다 없거나 모르는 값이거나 읽을 수 없으면 남긴다.

워크플로우 항목에서는 `id`, `name`, `class`를 쓴다. `class`는 `backlog`, `registered`, `working`, `closed` 중 하나다.

업무 항목에서 쓰는 필드는 다음과 같다.

| 필드 | 설명 |
| --- | --- |
| `id` | 업무 ID. 숫자로 된 문자열이다. |
| `subject` | 제목 |
| `project.id`, `project.code` | 프로젝트 |
| `milestone.id`, `milestone.name` | 단계(마일스톤). 단계가 없으면 필드가 없다. 필터에만 쓴다. |
| `number` | 프로젝트 안의 업무 번호. 정수다. |
| `priority` | `highest`, `high`, `normal`, `low`, `none` |
| `dueDate` | 마감 시각. UTC ISO 8601 문자열이다. 마감이 없으면 필드가 없다. |
| `workflowClass` | 업무 전체의 상태 분류 |
| `updatedAt` | 마지막 수정 시각 |
| `users.to[]` | 담당자 목록. 아래 참고. |

담당자 항목은 `type`에 따라 모양이 다르다.

- `type`이 `member`이면 `member.organizationMemberId`와 `workflow.id`가 있다.
- `type`이 `group`이면 `group.members[]`의 각 항목에 `organizationMemberId`와 `workflowId`가 있다.

## 업무 선별 규칙

Dooray는 담당자마다 상태를 따로 가진다. 업무 전체는 진행 중인데 내 몫은 끝난 경우가 있다. 그래서 "내 담당 미완료"는 내 담당자 항목의 상태로 판정한다.

1. `users.to[]`에서 내 멤버 ID가 든 항목을 찾는다. `member` 항목을 먼저 보고, 없으면 `group.members[]`를 본다.
2. 그 항목의 워크플로우 ID를 프로젝트의 워크플로우 목록에서 찾아 `class`를 얻는다.
3. `class`가 `registered`나 `working`이면 보여준다. `backlog`와 `closed`는 제외한다.
4. 내 항목이나 워크플로우를 찾지 못하면 업무의 `workflowClass`로 같은 판정을 한다.

서버의 `postWorkflowClasses` 필터는 전송량을 줄이는 용도다. 판정은 항상 위 규칙으로 클라이언트에서 한다.

## 긴급도와 정렬

긴급도는 `dueDate`와 사용자의 현지 날짜로 계산한다.

| 긴급도 | 조건 |
| --- | --- |
| 마감 지남 | `dueDate`가 현재 시각보다 이르다. |
| 오늘 마감 | `dueDate`가 오늘 안이고 아직 지나지 않았다. |
| 예정 | `dueDate`가 내일 이후다. |
| 마감 없음 | `dueDate`가 없다. |

목록은 위 표의 순서로 정렬한다. 같은 긴급도 안에서는 마감이 이른 업무가 먼저다. 마감이 없는 업무는 우선순위가 높은 것, 그다음 최근에 수정한 것 순이다.

## 구현 세부 규칙

위 규칙이 정하지 않은 부분을 여기서 정한다. 두 앱이 같은 응답에서 같은 목록을 내기 위해서다. 항목마다 확인에 쓰는 `fixtures/` 파일을 적는다.

### 정렬 동률

다음 기준을 차례로 적용한다. 앞 기준이 같을 때만 다음 기준을 본다.

1. 긴급도. 마감 지남, 오늘 마감, 예정, 마감 없음 순이다.
2. `dueDate`가 이른 순. 마감이 있는 업무에만 적용한다.
3. 우선순위가 높은 순. `highest`, `high`, `normal`, `low`, `none` 순이다.
4. `updatedAt`이 최근인 순.
5. `id`가 작은 순. 숫자로 비교한다. 자릿수가 적은 쪽이 먼저고, 자릿수가 같으면 문자열 순이다.

`fixtures/rules/ordering.json`으로 확인한다.

### 페이지 받기

다음 중 하나에 해당하면 멈춘다.

- 받은 개수가 `totalCount`에 닿았다.
- 빈 페이지가 왔다.
- 100페이지를 받았다.

`totalCount`가 없는 응답이면 `size`보다 적게 온 페이지에서 멈춘다. 읽는 사이에 항목이 페이지 사이로 밀릴 수 있으므로 `id`로 중복을 없앤다.

`fixtures/scenarios/paging`, `basic`의 단계 목록으로 확인한다.

### 동시 요청과 429

- 프로젝트는 한 번에 네 개까지 처리한다. 한 프로젝트 안의 호출은 하나씩 차례로 보낸다.
- 429를 받으면 `Retry-After` 헤더의 초만큼 기다린다. 헤더가 없으면 1초, 2초, 4초, 8초를 차례로 기다린다.
- 재시도는 네 번까지다. 다섯 번째 응답도 429면 동기화를 실패로 끝낸다.
- 한 요청이 기다리는 동안에는 같은 동기화의 다른 요청도 기다린다.

`fixtures/scenarios/rate-limited`, `rate-limited-exhausted`, `many-projects`로 확인한다.

### 실패 처리

프로젝트의 워크플로우 호출이나 업무 호출이 403 또는 404를 주면 그 프로젝트만 건너뛴다. 건너뛴 프로젝트는 동기화 결과의 프로젝트 목록에도 넣지 않는다. 업무가 없어도 건너뛰지 않은 프로젝트는 모두 넣는다.

그 밖의 실패는 동기화 전체의 실패다. 401, 재시도 뒤에도 남은 429, 5xx, 네트워크 오류, 규격과 다른 본문이 여기에 든다. 이때 앱은 이전 목록을 지우지 않고, 갱신하지 못했다는 표시와 함께 보여준다. 일부가 빠졌는데 온전해 보이는 목록이 오래된 목록보다 나쁘기 때문이다.

단계 목록 호출은 동기화의 일부가 아니므로 403과 404도 건너뛰지 않고 그 호출의 실패로 돌려준다. 429 대기와 오류 종류는 다른 호출과 같다.

`fixtures/scenarios/project-forbidden`, `server-error`, `api-failure`, `unauthorized`로 확인한다.

### 모르는 값

- 워크플로우의 `class`가 네 값 밖이면 워크플로우를 찾지 못한 것으로 본다. 선별 규칙 4를 적용한다.
- `priority`가 다섯 값 밖이면 `none`으로 본다.
- `users.to[]` 항목의 `type`이 `member`도 `group`도 아니면 무시한다. `emailUser`가 그런 예다.
- 보여줄 업무의 `dueDate`를 읽을 수 없으면 오류다. 마감 없음으로 바꾸지 않는다. 마감을 숨기는 것보다 실패가 낫다.

`fixtures/rules/selection.json`, `fixtures/scenarios/malformed-due-date`, `malformed-post`로 확인한다.

### 직접 지정

선별 규칙을 통과한 업무마다 나에게 직접 지정됐는지를 정한다. 그룹을 통해서만 내게 온 업무를 숨기는 필터가 쓴다.

- `users.to[]`에 내 멤버 ID가 든 `member` 항목이 있으면 직접 지정이다. 내가 든 `group` 항목이 함께 있어도 그렇다.
- 내가 `group.members[]`에만 들어 있으면 직접 지정이 아니다.
- 내 항목을 찾지 못해 선별 규칙 4로 보이는 업무도 직접 지정이 아니다.

직접 지정 여부는 업무를 보여줄지 정하지 않는다. 내 상태는 선별 규칙 1–4로만 정한다.

`fixtures/rules/selection.json`의 `direct`, `fixtures/scenarios/basic`으로 확인한다.

### 워크플로우 캐시

프로젝트의 워크플로우 목록은 받은 뒤 6시간까지 다시 쓴다. 캐시한 목록에 내 담당자 항목의 워크플로우 ID가 없으면 그 프로젝트의 목록을 한 번 다시 받고 나서 선별 규칙을 적용한다. 방금 받은 목록에 없을 때는 다시 받지 않는다.

`fixtures/scenarios/workflow-cache-miss`로 확인한다.

### 하루의 경계

"오늘"은 사용자 시스템 시간대의 달력 날짜다. `현재 시각 <= dueDate < 내일 0시`이면 오늘 마감이다. `dueDate`가 현재 시각과 같으면 마감 지남이 아니라 오늘 마감이다.

`fixtures/rules/urgency.json`으로 확인한다.

## 브리핑 수집

브리핑은 메신저와 바뀐 업무를 따로 수집한다. `DoorayClient.scanMessenger`와 `scanTaskChanges`가 맡고, dooray-slack-briefing의 `collect_dooray.py` `chat`, `task` 모드를 옮긴 것이다. 내 멤버 ID, 이름 캐시, 429 대기를 동기화와 같이 쓴다.

동기화와 달리 수집은 전부가 아니면 실패가 아니다. 401과 취소만 수집 전체를 끝낸다. 방 하나, 프로젝트 하나, 업무 하나의 실패는 결과에 기록하고 나머지를 계속 읽는다. 브리핑은 확인하지 못한 범위를 사용자에게 알려야 하기 때문이다. 동시 요청은 방이나 프로젝트나 업무 네 개까지이고, 그 안의 호출은 차례로 보낸다.

`fixtures/scenarios/messenger-*`, `changed-tasks*`, `comment-limit`으로 확인한다.

### 메신저에서 쓰는 필드

대화방 목록은 페이지 없이 한 번에 온다. `result[]`에서 다음을 쓴다.

| 필드 | 설명 |
| --- | --- |
| `id` | 대화방 ID. 숫자로 된 문자열이다. |
| `type` | `direct`는 1:1, `private`는 그룹 대화방이다. 그 밖의 값은 기타로 본다. |
| `title` | 대화방 이름. 1:1 방은 대개 빈 문자열이다. |
| `status`, `displayed`, `archivedAt` | 대화방 상태. 아래 규칙으로 거른다. |
| `updatedAt` | 대화방의 마지막 변경 시각 |
| `me.member.organizationMemberId` | 이 방에서의 내 멤버 ID |

메시지 응답은 `result[]`와 같은 높이에 `hasMore`가 있다. `true`이면 더 오래된 메시지가 남아 있다. `result[]`는 최근 메시지가 먼저다. 메시지에서는 `id`, `sentAt`, `text`, `sender.type`, `sender.member.organizationMemberId`를 쓴다. `sender`가 없는 메시지도 온다. 첨부, 반응, 스레드 필드는 읽지 않는다.

멤버 이름 응답에서는 `result.name`만 쓴다.

### 메신저 수집 규칙

1. `archivedAt`이 비어 있지 않거나, `displayed`가 `false`이거나, `status`가 `normal`이 아닌 방은 뺀다. `status`가 없으면 `normal`로 본다.
2. 방마다 기준 시각을 정한다. 지난 수집에서 끝까지 확인한 시각이 있으면 그것이고, 없으면 호출자가 준 기본 기준 시각이다. 범위는 `기준 시각 <= sentAt <= 지금`이다.
3. 방의 `updatedAt`이 기준 시각보다 이르면 읽지 않고 확인한 것으로 친다. 새 메시지가 있을 수 없기 때문이다. 수집기는 모든 방을 읽었지만, 이 규칙이 없으면 1분 감지마다 방 수만큼 요청이 나간다.
4. 나머지 방은 최근 메시지 1개를 읽는다. 범위 안의 메시지, 지금보다 늦은 메시지, `sentAt`을 읽을 수 없는 메시지가 하나도 없으면 확인한 것으로 친다.
5. 그렇지 않고 `hasMore`가 `true`이면 10개, 50개 순으로 다시 읽는다. `hasMore`가 `false`가 되거나 기준 시각보다 이른 메시지가 보이면 멈춘다. 50개를 읽어도 둘 다 아니면 누락 가능(`gaps`)으로 센다.
6. 방에 `me`가 없으면 본인 식별 실패(`unidentified`)로 세고 그 방의 메시지는 넘기지 않는다.
7. 범위 안이고 `id`가 있고 `text`가 공백만이 아닌 메시지를 넘긴다. `sender.type`이 `member`이면 보낸 사람 ID가 있어야 하고, 내 ID와 같으면 내 메시지로 표시한다. 그 밖의 보낸 사람은 봇으로 보고, 긴급 낱말(`장애`, `긴급`, `서비스 중단`, `오류 발생`, `incident`, `critical`)이 든 메시지만 넘긴다. 대소문자를 구분한다.
8. 읽은 메시지 중에 `sentAt`을 읽을 수 없는 것이 있으면 누락 가능으로 하나 더 센다.
9. 누락 가능이 아닌 방만 지금 시각으로 확인한 것으로 친다. 확인하지 못한 방은 다음 수집이 같은 기준 시각부터 다시 읽는다.

방은 `updatedAt`이 최근인 순으로 처리하고, 결과의 메시지도 그 순서다. 방 안의 메시지는 오래된 순이다. 메시지 본문은 그대로 두고 950자까지만 넘긴다. 방 이름은 100자까지다.

로그 호출이 401이 아닌 이유로 실패하면 조회 실패(`faults`)로 세고 그 방을 확인하지 않는다. 403, 404, 5xx, 재시도 뒤에도 남은 429, 네트워크 오류, 규격과 다른 본문이 모두 여기에 든다. 대화방 목록 호출의 실패는 수집 전체의 실패다.

요청 수는 대화방 목록 1, 바뀐 방마다 1–3, 처음 보는 보낸 사람마다 1이다.

### 바뀐 업무에서 쓰는 필드

프로젝트 목록은 동기화와 같은 호출이다. 수집기는 `state=active&type=public`을 붙였지만 앱은 동기화와 같은 프로젝트를 본다. 바뀐 업무 목록은 내 담당 업무 목록과 같은 업무 항목에 다음 필드를 더 쓴다.

| 필드 | 설명 |
| --- | --- |
| `createdAt` | 등록 시각. 반드시 있어야 한다. |
| `closed` | 업무 전체가 닫혔는지 |
| `workflow.name` | 업무 전체의 워크플로우 이름 |
| `users.from` | 등록자 항목. `users.to[]`와 같은 모양이다. |
| `users.cc[]` | 참조자 목록. `users.to[]`와 같은 모양이다. |
| `member.name`, `group.members[].name` | 담당자·참조자·등록자 이름. 없거나 `null`일 수 있다. |

`id`, `subject`, `project`, `number`, `createdAt`이 없는 업무가 있으면 그 페이지를 실패로 본다. `updatedAt`을 읽을 수 없는 업무는 건너뛴다. `dueDate`를 읽을 수 없으면 마감 없음으로 넘긴다. 동기화의 규칙과 다른 점이다. 브리핑은 업무를 보여 주는 목록이 아니고, 한 업무 때문에 수집 전체를 실패로 만들지 않는다.

`updatedAt` 쿼리는 기준 시각을 시간대가 붙은 ISO 8601 초 단위(`2026-12-02T09:00:00+09:00`)로 보낸다. 서버는 이 필터를 날짜 단위로만 적용한다고 수집기에 적혀 있어, 받은 뒤 실제 수정 시각으로 다시 거른다. 목록은 `order=-postUpdatedAt`이면 최근 수정이 먼저다. 실제 계정의 프로젝트 세 곳에서 이 순서를 확인했다.

댓글 목록의 `result[]`에서는 `id`, `type`, `createdAt`, `creator.member.organizationMemberId`, `creator.member.name`, `body.content`를 쓴다. CLI 타입에 따르면 `type`은 `comment`나 `event`이고, `comment`만 쓴다. 실제 계정에서 본 댓글은 `creator.member.name`이 모두 `null`이었다. 업무 본문 응답에서는 `result.body.content`만 쓴다. `body.mimeType`은 `text/html`이거나 `text/x-markdown`이다.

### 바뀐 업무 수집 규칙

1. 프로젝트 목록을 페이지 받기 규칙으로 읽는다. 실패하면 `projectsFailed`, 100페이지에서 끊기면 `projectLimit`을 기록한다.
2. 프로젝트마다 바뀐 업무를 최대 5페이지까지 읽는다. 페이지 받기 규칙으로 멈추고, 페이지의 마지막 업무가 기준 시각보다 일찍 수정됐어도 멈춘다. 5페이지를 읽고도 남으면 `postLimit`, 페이지 호출이 실패하면 그때까지 읽은 업무를 두고 `postsFailed`를 기록한다.
3. `id`로 중복을 없애고 `기준 시각 <= updatedAt <= 지금`인 업무만 본다.
4. 내 역할을 정한다. `users.to[]`에 있으면 담당, `users.cc[]`에 있으면 참조, `users.from`에 있으면 등록자다. `member`와 `group.members[]`를 모두 본다. 역할이 하나라도 있으면 관련 업무다.
5. 관련 없는 업무 중에 `createdAt`이 기준 시각 이후인 것은 다른 새 업무로 제목과 등록자만 넘긴다.
6. 관련 업무마다 최근 댓글 20개를 읽는다. 실패하면 `commentsFailed`를 기록하고 그 업무의 본문도 읽지 않는다. 20개가 모두 기준 시각 이후인데 `totalCount`가 더 크면 `commentLimit`을 기록한다.
7. 기준 시각 이후에 등록된 관련 업무는 본문을 읽는다. 실패하면 `postFailed`를 기록한다.
8. 댓글은 `type`이 `comment`이고 범위 안인 것만 오래된 순으로 넘긴다. 작성자 ID가 내 ID와 같으면 내 댓글로 표시한다.

업무는 `updatedAt`이 최근인 순, 다른 새 업무는 `createdAt`이 최근인 순이다. 제목은 관련 업무 200자, 다른 새 업무 150자까지, 워크플로우 이름은 50자까지다.

401이 아닌 실패는 위의 기록으로 남기고 수집을 계속한다. 내 멤버 ID 호출의 실패는 수집 전체의 실패다.

요청 수는 내 멤버 ID 1(클라이언트마다 처음 한 번), 프로젝트 목록 페이지 수, 프로젝트마다 바뀐 업무 1–5페이지, 관련 업무마다 1–2, 처음 보는 작성자마다 1이다.

### 이름

메시지와 댓글에는 대개 멤버 ID만 있다. 응답에 이름이 들어 있으면 그 이름을 기억하고, 없으면 수집이 끝날 무렵 모르는 ID만 모아 한 번씩 조회한다. 기억한 이름은 클라이언트가 살아 있는 동안 다시 쓴다. 조회에 실패한 이름은 빈 문자열로 넘기고 기억하지 않아, 다음 수집이 다시 조회한다. 이름은 100자까지다. 등록자가 `emailUser`이면 `emailUser.name`을 쓴다.

### 본문을 글자로 바꾸기

업무 본문과 댓글은 HTML이거나 Markdown이다. 둘 다 같은 방법으로 한 줄짜리 글자로 바꾼다.

1. `<`로 시작해 `>`로 끝나는 태그를 공백으로 바꾼다.
2. `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, `&nbsp;`와 숫자 문자 참조를 글자로 바꾼다. 모르는 이름은 그대로 둔다. 수집기는 이 단계가 없었다.
3. 이어진 공백을 한 칸으로 줄이고 앞뒤 공백을 지운다.
4. 본문은 700자, 댓글은 500자까지 자른다. 글자 수는 Swift의 `Character` 단위다.

`ScanWireTests`의 `plainTextMatchesTheCollector`로 확인한다.

## 업무 고치기

패널의 우클릭 메뉴가 업무의 마감을 바꾸고 업무를 완료로 바꾼다. 앱이 Dooray에 쓰는 곳은 이것뿐이다. 호출 형식은 dooray-slack-briefing 저장소의 Kotlin CLI 0.7.0(`DoorayHttpClient.kt`, `UpdateProjectPostTool.kt`, `ScheduleService.kt`)에서 확인했다. 마감 바꾸기는 2026-12-08에 실제 계정에서 담당자가 그룹인 업무로 확인했다. 처음에는 빈 키를 `null`로 적고 그룹 객체를 구성원 목록까지 통째로 보내 400을 받았고, 아래 형식으로 고친 뒤 반영됐다. 완료와 댓글은 실제 계정으로 보내 보지 않았다.

| 목적 | 요청 |
| --- | --- |
| 업무 수정 | `PUT /project/v1/projects/{projectId}/posts/{postId}` |
| 업무 완료 | `POST /project/v1/projects/{projectId}/posts/{postId}/set-done`. 본문이 없다 |
| 댓글 남기기 | `POST /project/v1/projects/{projectId}/posts/{postId}/logs` |

본문은 JSON이고 `Content-Type: application/json`을 붙인다. 응답은 `header.isSuccessful`만 본다.

### 마감 바꾸기

업무 수정은 업무 전체를 바꾼다. 그래서 마감 하나를 바꿀 때도 다음 순서를 지킨다.

1. `GET /project/v1/projects/{projectId}/posts/{postId}`로 업무를 다시 읽는다.
2. 읽은 `dueDate`가 패널이 보던 마감과 다르면 멈춘다(`conflict`). 다른 사람이 먼저 고쳤다.
3. 읽은 값을 그대로 채우고 마감만 바꿔 `PUT`으로 보낸다.
4. 다시 읽어 `dueDate`가 보낸 마감과 같은지 본다. 다르면 실패로 본다(`notApplied`).

`PUT` 본문은 CLI와 같은 필드를 쓴다. CLI처럼 값이 없는 키는 보내지 않고, 마감을 없앨 때만 `dueDate`를 `null`로 적는다. Dooray가 400과 함께 `header.resultMessage`를 주면 그 이유를 실패 카드에 그대로 보여 준다.

| 필드 | 값 |
| --- | --- |
| `users.to`, `users.cc` | 읽은 항목마다 `type`과 대상을 가리키는 값만 적는다. `member`는 `organizationMemberId`, `group`은 `projectMemberGroupId`, `emailUser`는 `emailAddress`와 `name`이다. 그룹의 구성원 목록(`members`)과 사람마다 다른 상태(`workflow`)는 보내지 않는다. 가리키는 값이 없는 항목이 있으면 담당자를 잃을 수 있으므로 보내지 않는다 |
| `subject`, `body`, `startedAt`, `priority`, `estimatedDays` | 읽은 값. `priority`가 없으면 `none` |
| `milestoneId` | 읽은 `milestone.id`. 없으면 키를 뺀다 |
| `tagIds` | 읽은 `tags[].id` |
| `version` | 읽은 값. Dooray의 조건부 갱신에 쓴다. 업무에 없으면 키를 뺀다 |
| `dueDate` | 새 마감. 내 시간대의 오프셋을 붙인 ISO 8601(`2026-12-11T18:00:00+09:00`). 마감을 없애면 `null` |
| `dueDateFlag` | 마감이 있으면 `true`, 없으면 `false` |

`dueDateFlag`의 뜻은 공개 문서로 확인하지 못했다. 받은 업무에서 마감이 있는 업무만 `true`였으므로 그렇게 보낸다. 다시 읽기(4번)가 서버가 다르게 해석한 경우를 잡는다.

메뉴의 날짜는 오늘을 기준으로 고른다. 원래 마감의 시각을 그대로 두고, 마감이 없던 업무는 18시로 한다.

### 완료

완료는 내 담당자 상태만이 아니라 모든 담당자의 상태를 완료로 바꾼다. 그래서 패널은 확인을 받고 보낸다. 댓글을 적으면 먼저 남기고, 댓글을 남기지 못하면 완료하지 않는다. 댓글 본문은 `{ "body": { "mimeType": "text/x-markdown", "content": "…" } }`이다.

### 목록 반영

성공하면 다음 동기화를 기다리지 않고 목록을 고친다. 바꾼 마감은 그 업무에 바로 적용하고, 완료한 업무는 목록에서 뺀다. 고치기가 끝나기 전에 시작한 동기화의 결과는 고치기 전의 목록일 수 있으므로 버리고 다시 받는다.

## 업무 웹 주소

`https://{테넌트}.dooray.com/task/{projectId}/{postId}` 형식이다. 테넌트 주소는 API로 얻지 못하므로 설정에서 받는다.
