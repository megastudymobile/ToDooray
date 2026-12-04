# 브리핑 기능 구현 계획

> Author: JunyoungJung · 2026-12-02

## 무엇이 바뀌나

ToDooray에 Dooray·Slack 브리핑을 넣는다. 설계 근거는 dooray-slack-briefing 저장소와 캔버스 와이어프레임(14장)이다.

- 앱이 Dooray 업무·메신저(나중에 메일)를 직접 수집한다. Java CLI, Python, launchd는 쓰지 않는다.
- 판단은 사용자 계정의 `claude -p` 또는 `codex exec`가 하고, 답은 JSON 스키마로 받는다. Slack은 AI가 자기 커넥터로 읽는다.
- 일정·감지·체크포인트·알림·기록은 앱이 맡는다. 브리핑 창은 SwiftUI 버블로 그린다.
- 기존 브리핑 저장소의 파일(체크포인트, 감시 상태)과는 공유하지 않는다. 설정과 메모리만 처음 한 번 가져온다.

## 핵심 데이터 모양

```swift
// Sources/Briefing/Model.swift
struct Briefing: Codable, Identifiable {
    let id: UUID
    let kind: Kind                 // .realtime, .full
    let createdAt: Date
    let runner: RunnerName         // .claude, .codex
    let todos: [Todo]
    let handled: [Handled]         // 전체 브리핑만
    let digests: [Digest]          // 대화 요약, 전체 브리핑만
    let coverage: Coverage         // 확인 범위, 확인 못 한 소스, 다 읽지 못한 범위
    let memory: MemoryProposal?    // 전체 브리핑만. 앱이 규칙으로 검증한 뒤 반영
}

struct Todo: Codable, Identifiable {
    let refs: [ItemRef]            // 합친 건은 둘 이상. 체크포인트와 원문 링크의 근거
    let title: String
    let nextAction: String
    let due: String?               // 적혀 있을 때만. 추정하지 않음
    let dueAt: Date?               // due가 날짜를 분명히 가리킬 때만. 이 시각부터 기한 지남
    let place: String
    let receivedAt: Date
}

enum ItemRef: Codable, Hashable { // 출처가 곧 타입
    case task(postID: String)
    case comment(postID: String, commentID: String)
    case chat(roomID: String, messageID: String)
    case mail(uidValidity: String, uid: String)
    case slack(channelID: String, ts: String)
}

enum TranscriptEntry { case briefing(Briefing), failure(RunFailure), action(UserAction) }
enum UserAction { case done(ItemRef), notTodo(ItemRef), ruleSaved(String), askAnswered(MemoryAsk) }
```

- 이미 알린 ID 목록은 저장하지 않는다. 그날의 `Briefing.todos[].refs`에서 계산한다.
- 따로 저장하는 상태는 소스별·방별 마지막 확인 시각뿐이다(`BriefingCursor`).
- 원문 링크는 모델이 준 주소를 쓰지 않고 `ItemRef`로 앱이 만든다. Slack만 예외다.

## 진행 상황

2026-12-02 기준. 모두 `feature/dooray-briefing`에 병합했고 아직 푸시하지 않았다.

| PR | 상태 | 확인한 것 |
| --- | --- | --- |
| P1 | 병합 | 단위 테스트, e2e 5개, 두 탭 화면 이미지 |
| P2 | 병합 | 단위 테스트 39개(보관 기간 경계, 깨진 파일) |
| P3 | 병합 | 단위 테스트, e2e, 화면 이미지, 1년치 기록에서 창 열기 최대 195ms |
| P5 | 병합 | 시나리오 테스트, 개인 토큰으로 메신저 API 열림(실제 계정, 키 이름만 확인) |
| P4 | 병합 | 단위 테스트, 상태 7가지의 메뉴바·패널 줄. 실제 배너는 미확인: ad-hoc 서명 Debug 빌드는 권한 요청이 즉시 거부됨(`Notifications are not allowed for this application`). 이 Mac에 Developer ID 인증서가 없어 배포판 서명 빌드에서 확인 예정 |
| P8 | 병합 | 단위 테스트, 화면 이미지, 보관 기간 30→7일 실제 삭제 확인 |
| P11 | 병합 | Slack 확인 실행 4회. Codex는 ChatGPT 앱 커넥터로 Slack을 읽고 쓰기 도구까지 노출됨. 이 Mac의 claude.ai Slack 커넥터는 재인증 필요 |
| P6 | 병합 | 실행기 테스트, 실제 평가 4회 통과(claude opus medium 13~14초·회당 약 $0.34, codex 55초) |
| P12 | 브랜치 `briefing/p12-dooray-mail` | 단위 테스트(IMAP 대화 fixture 5개, MIME fixture 5개, 키체인 왕복, 메일 감시·입력·연결 탭 상태), e2e 6개, 화면 이미지(연결 탭 4상태, 브리핑 탭, 처음 켜기). 실제 계정: 연결, `[READ-ONLY]` 확인, 직전 퇴근 뒤 11통 검색, 본문 5통 해석(건수만 확인). 안 읽은 메일이 없어 본문 읽기 뒤 `\Seen` 유지는 미확인. Release 앱 15,012KB → 16,108KB(+1.1MB) |
| P7 | 브랜치 `briefing/p7-realtime-watch` | 단위 테스트(규칙 표 23개, 감시기 16개, 커서), e2e `watch-realtime`(60분 틱에서 브리핑 1건). 모의 서버 1시간 요청 수: 브리핑 끔 76, 켬 168(+92, 계획 식 +98 이내). 실제 계정과 앱 CPU는 미확인 |
| P10 | 브랜치 `briefing/p10-memory` | 단위 테스트(`memory.py` 테스트를 옮긴 표 테스트, 저장소·기존 메모리 가져오기, 답의 메모리 제안·실시간 무시·맥락, 버블·메모리 창 화면 모델), e2e 7개, 화면 이미지(확인 요청 버블, 판단 규칙 제안과 저장, 메모리 창, 설정 브리핑 탭). 실제 평가 claude opus medium: `eval/full.json` 1회 통과(19초·$0.40, 제안이 천예시를 물음), 판단 규칙 사례 `eval/rule.json` 1회 통과(25초·$0.25, 필수 보안 서약서·차량등록증은 남기고 선택 공지는 뺌). 실제 계정의 전체 브리핑 뒤 메모리 창은 미확인 |
| P9 | 브랜치 `briefing/p9-full-briefing` | 단위 테스트(일정 10개, 감시기 전체 브리핑 10개, 입력 표시), e2e `watch-full`(10:10 슬롯 전체 브리핑 1건, 뒤 실시간 틱은 새 요청만, `briefing full`). 모의 서버에서 전체 브리핑 1회 요청 +14건(채널 1, 방 기록 4, 이름 2, 업무 7). 실제 평가 `eval/full.json` claude opus medium 2회 통과(각 19초·약 $0.37). 실제 계정·Slack 포함 실행 시간과 실제 배너는 미확인 |

P10의 메모리는 기록과 같은 폴더의 `memory.json`(0600, 백업 제외) 하나이고, 앱 파일이 없을 때만 기존 `briefing-memory.json`을 한 번 가져온다. 규칙은 `memory.py`와 같다. 다른 점은 셋이다. AI 답의 제안은 이름별 객체 대신 배열이고 `source`는 앱의 이름(`chat` 등)도 받는다(Codex 스키마가 이름별 객체를 받지 못한다). 나를 가리는 이름에 Dooray 계정 이름을 더했다. 판단 규칙으로 뺀 건은 `coverage.notes`의 글 대신 `coverage.excluded`(규칙 번호, 요약)로 받아 없는 번호를 버린다. 확인 요청 버블은 오늘 화면에 확인 요청마다 하나씩, "할 일 아님" 뒤의 판단 규칙 제안은 카드 제목으로 만든 문장(AI를 부르지 않음)으로 창에만 보인다.

P9의 전체 브리핑은 일정 스케줄러를 따로 두지 않고 감시기의 분 단위 틱에서 차례를 본다(`FullSchedule`). 지금 이전의 가장 늦은 슬롯을 오늘 아직 돌지 않았으면 실행하므로 잠자기 뒤에 지나친 슬롯은 한 번만 보충하고, 업무 시간 밖과 지난 날은 보충하지 않는다. 하루 중에 주기를 바꾸거나 브리핑을 켜면 다음 슬롯을 기다리고, 앱을 다시 켜면 오늘 기록의 마지막 전체 브리핑과 비교한다. 답 스키마는 계획의 `schema/full.json` 대신 실시간과 같은 `schema/briefing.json`을 쓴다(처리한 일·대화 요약·확인 범위가 이미 있다).

P5에서 바뀌지 않은 방은 읽지 않도록 했다. 새 메시지가 있는 방은 1개, 10개 순서로 두 번 읽는다. P6에서 claude는 `--settings '{"disableAllHooks":true}' --disable-slash-commands`와 Slack 읽기 도구 허용으로 Slack 커넥터를 유지한다. P11에서 codex도 ChatGPT 앱의 Slack 커넥터로 Slack을 읽는 것을 확인했다. 다만 codex에서는 Slack 쓰기 도구를 명령줄로 숨기지 못해 지시문으로만 막는다.

## PR 순서와 의존 관계

| PR | 내용 | 기다리는 PR | 리뷰 필수 |
| --- | --- | --- | --- |
| P1 | 설정 창을 탭 세 개로 나누기 | 없음 | 예 |
| P2 | `Briefing` 타깃: 타입, 일정 계산, 기록 저장 | 없음 | 아니오 |
| P3 | 브리핑 창 (fixture로만 동작) | P2 | 예 |
| P4 | 알림, 메뉴바·패널 상태 | P3 | 예 |
| P5 | `DooraySync` 수집 확장 (메신저, 변경된 업무, 댓글) | 없음 | 아니오 |
| P6 | AI 실행기 (claude, codex) | P2 | 아니오 |
| P7 | 실시간 브리핑 (감지, 대기, 실행) | P4, P5, P6 | 예 |
| P8 | 설정 브리핑 탭, 요일별 시간, 처음 켜기 | P1, P2, P6 | 예 |
| P9 | 오늘 전체 브리핑 | P7, P8 | 예 |
| P10 | 메모리 | P9 | 예 |
| P11 | 연결 탭의 Slack 상태 확인 | P6, P8 | 예 |
| P12 | Dooray 메일 | P5, P8 | 예 |

P1, P2, P5는 서로 독립이라 trunk에서 함께 시작한다. P3와 P6는 P2 뒤에 함께 진행한다.

| PR | 건드리는 파일 |
| --- | --- |
| P1 | `Sources/ToDoorayApp/SettingsWindow.swift` |
| P2 | `Package.swift`, `Sources/Briefing/*`, `Tests/BriefingTests/*`, `fixtures/briefing/*` |
| P3 | `Sources/ToDoorayApp/Briefing/*View.swift`, `BriefingWindow.swift`, `DebugConsole.swift`, `ToDooray.swift` |
| P4 | `Sources/ToDoorayApp/Briefing/Notifier.swift`, `StatusItemController.swift`, `TitleLadder.swift`, `PanelView.swift`, `Presentation.swift`, `App/project.yml` |
| P5 | `Sources/DooraySync/*`, `Tests/DooraySyncTests/*`, `fixtures/scenarios/messenger-*`, `fixtures/scenarios/changed-*`, `docs/dooray-api.md` |
| P6 | `Sources/Briefing/Runner/*`, `Sources/Briefing/Prompts/*`, `Tests/BriefingTests/Runner*`, `tools/fake-runner/*` |
| P7 | `Sources/Briefing/Watch/*`, `Sources/ToDoorayApp/AppModel.swift`, `fixtures/rules/briefing-triggers.json`, `tools/e2e/run.py` |
| P8 | `Sources/ToDoorayApp/Settings*.swift`, `Sources/ToDoorayApp/Briefing/Onboarding*.swift` |
| P9 | `Sources/Briefing/Watch/FullSchedule.swift`, `Sources/Briefing/Prompts/full.md`, `AppModel.swift` |
| P10 | `Sources/Briefing/Memory/*`, `Sources/ToDoorayApp/Briefing/Memory*.swift` |
| P11 | `Sources/ToDoorayApp/SettingsWindow.swift`, `Sources/Briefing/Runner/SlackProbe.swift` |
| P12 | `Sources/DooraySync/Mail/*`, 연결 탭(`SettingsMail.swift`, `Briefing/MailConnection.swift`), `BriefingInput.mail`, `Watch/MailSource.swift` |

## 정한 것

2026-12-02에 정했다.

1. **브리핑 기록 보관.** 기본 30일이고, 사용자가 설정에서 오늘만 · 7일 · 30일 · 90일 · 1년 중에서 고른다. 기간을 줄이면 지난 기록을 바로 지운다. 파일은 `~/Library/Application Support/ToDooray/briefings/<날짜>.json` 하나에 하루치이고, 권한은 600, iCloud 백업에서 뺀다. 무기한은 두지 않는다. 회사 메시지 요약이 끝없이 쌓이기 때문이다. P2와 P8이 이 결정을 쓴다.
2. **기존 파이프라인과의 관계.** `~/.config/dooray/briefing.json`과 `briefing-memory.json`은 처음 켤 때 한 번 가져오고, 그 뒤로는 앱 파일만 쓴다. 기존 체크포인트와 감시 상태 파일은 읽지도 쓰지도 않는다. 기존 LaunchAgent(`net.megastudy.dooray-briefing.watch`)가 있으면 설정 창에 "같은 건을 두 번 알릴 수 있음" 안내와 끄는 명령을 보여 준다. P8과 P10이 이 결정을 쓴다.
3. **메일 구현 방식.** 처음에는 Apple의 `swift-nio-imap`과 `swift-nio-transport-services`를 쓰려 했으나 P12 첫 상자에서 바꿨다. `swift-nio-imap`의 최신 태그가 0.5.0(2026-11-13)이라 정식 버전이 아니고, README가 아직 운영 환경용이 아니라고 적고 있으며, macOS 15 이상을 요구해 macOS 14 앱에 넣을 수 없다(`swift-nio-transport-services`는 1.28.0, 둘 다 Apache-2.0). 그래서 Network.framework의 `NWConnection`(TLS 1.2 이상) 위에 필요한 명령만 쓰는 작은 IMAP 클라이언트를 직접 만들었다: `LOGIN`, `EXAMINE`, `UID SEARCH SINCE`, `UID FETCH`(`UID INTERNALDATE FLAGS ENVELOPE`, `BODY.PEEK[]<0.262144>`), `LOGOUT`. 리터럴과 중첩 괄호는 응답을 리터럴까지 포함해 떼어 낸 뒤 값 나무로 읽어 처리하고, 저장한 응답 fixture로 확인한다. 메일 본문의 MIME 해석(문자 집합, quoted-printable, base64, 인코딩된 제목)은 앱이 직접 한다. 받은편지함은 `EXAMINE`으로 읽기 전용으로 열고, 본문은 `BODY.PEEK`로 읽어 읽음 상태를 바꾸지 않는다. 외부 의존성은 없다. P12가 이 결정을 쓴다.

## P1 · 설정 창 탭 분리

- [ ] 의존: 없음
- [ ] 파일: `SettingsWindow.swift`
- [ ] 변경: 지금 한 폼을 "연결 / 표시할 업무 / 브리핑" 탭으로 나눈다. 연결 탭에 기존 토큰·주소·로그인 시 실행, 표시할 업무 탭에 기존 필터를 옮긴다. 브리핑 탭은 아직 비어 있으므로 숨긴다.
- [ ] 결과: 동작은 그대로이고 창이 짧아진다.
- [ ] 검증(단위): `make test` 통과.
- [ ] 검증(실제): `make e2e` 통과. 디버그 콘솔 `settings`로 창을 열고 `screencapture -l`로 두 탭을 찍어 와이어프레임 6번 상단과 비교한다.
- [ ] 검증(성능): 해당 없음.

## P2 · Briefing 타깃

- [ ] 의존: 없음. 정한 것 1.
- [ ] 파일: `Package.swift`(새 타깃 `Briefing`, `DooraySync`에만 의존), `Sources/Briefing/Model.swift`, `Schedule.swift`, `BriefingStore.swift`, `Retention.swift`, `Tests/BriefingTests/*`, `fixtures/briefing/*.json`
- [ ] 변경: 위 데이터 모양, `settings.py`를 옮긴 `WorkHours`(요일별 시각, `isWorkTime`, `previousWorkEnd`, `fullRunTimes(on:)`), 날짜별 JSON 저장, 보관 기간 `enum Retention { case today, days7, days30, days90, year1 }`(기본 `days30`)과 정리, 날짜 목록만 읽는 `availableDays()`, `reportedRefs(on:)` 계산. 창은 보고 있는 날짜의 파일만 읽는다.
- [ ] 결과: UI 없이 테스트로만 보인다.
- [ ] 검증(단위): `settings.py`의 동작을 표 기반 fixture(`fixtures/briefing/schedule.json`)로 옮겨 Swift 테스트로 돌린다. 요일별 다른 시각, 금요일 조기 퇴근, 근무일 없음 거절을 포함한다. 저장소는 임시 폴더에서 쓰기·읽기·권한 600을 확인하고, 보관 기간마다 경계 날짜(30일이면 30일 전 남김, 31일 전 삭제)와 기간을 줄였을 때의 즉시 삭제를 확인한다.
- [ ] 검증(실제): 해당 없음(UI 없음).
- [ ] 검증(성능): 해당 없음.

## P3 · 브리핑 창

- [ ] 의존: P2
- [ ] 파일: `Sources/ToDoorayApp/Briefing/BriefingWindow.swift`, `TranscriptView.swift`, `BubbleView.swift`, `TodoCardView.swift`, `EmptyStateView.swift`, `DebugConsole.swift`, `ToDooray.swift`
- [ ] 변경: 와이어프레임 2·3·4·8·9·10번. 날짜 이동, "전체 / 미처리만", 접힌 이전 전체 브리핑, "여기부터 새 브리핑", 카드의 처리함·할 일 아님·되돌리기(앱 안 표시만), 빈 상태 세 가지. 데이터는 `BriefingStore`에서만 읽는다.
- [ ] 결과: 디버그 콘솔로 fixture를 넣으면 창에 버블이 쌓인다.
- [ ] 검증(단위): 화면 모델 함수(`TranscriptModel.make(entries:filter:now:)`)를 fixture로 테스트한다. 미처리만 필터, 전날 미처리 넘김, 합친 카드, 기한 지남 정렬.
- [ ] 검증(실제): 콘솔 명령 `briefing load fixtures/briefing/day-basic.json` → `briefing open` → `screencapture -l`. 통과 조건은 와이어프레임 2·3·9번과 같은 구획이 보이고, "처리함"을 누르면 카드가 회색 한 줄로 바뀌는 것.
- [ ] 검증(성능): 1년치 날짜 파일(근무일 250개)과 하루 브리핑 15개·할 일 60건 fixture로 창을 열고 날짜를 이동하고 스크롤한다. trunk 기준값 없음. 창 열기와 날짜 이동이 각각 300ms를 넘거나, 스크롤 중 메인 스레드 멈춤이 100ms를 넘으면 실패. Instruments의 SwiftUI 템플릿으로 잰다.

## P4 · 알림, 메뉴바·패널 상태

- [ ] 의존: P3
- [ ] 파일: `Notifier.swift`(신규), `StatusItemController.swift`, `TitleLadder.swift`, `PanelView.swift`, `Presentation.swift`, `App/project.yml`
- [ ] 변경: `UNUserNotificationCenter`, 권한은 브리핑을 켤 때만 요청, `willPresent` 구현, 알림을 누르면 해당 버블로 이동. 와이어프레임 7번의 상태 일곱 가지와 패널 브리핑 줄. 메뉴바가 좁을 때 "새 요청 2"를 점 하나로 줄이는 단계를 `TitleLadder`에 추가.
- [ ] 결과: 콘솔에서 브리핑을 넣으면 Mac 알림이 뜨고, 누르면 창이 그 위치로 열린다.
- [ ] 첫 상자: ad-hoc 서명 Debug 빌드에서 알림 권한과 표시가 되는지 먼저 확인한다. 안 되면 Debug 빌드에도 개발 인증서 서명을 넣는다.
- [ ] 검증(단위): 상태 → 제목·패널 줄 매핑을 표 기반으로 테스트한다. 실패 알림은 연속 실패의 첫 번째만 보내는 규칙 포함.
- [ ] 검증(실제): 콘솔 `briefing notify fixtures/briefing/realtime-two.json` 뒤 알림 센터에 한 건이 쌓이는지, 알림을 누르면 창이 열리고 해당 버블이 보이는지 확인한다.
- [ ] 검증(성능): 해당 없음.

## P5 · DooraySync 수집 확장

- [ ] 의존: 없음
- [ ] 파일: `Wire.swift`(엔드포인트 추가), `DoorayClient.swift` 또는 새 `BriefingCollector.swift`, `Domain.swift`, 시나리오 fixture, `docs/dooray-api.md`
- [ ] 변경: `collect_dooray.py`의 `chat`, `task` 모드를 옮긴다. 메신저는 방 목록과 방별 최근 메시지(1·10·50개 단계, `hasMore`로 누락 판정), 보낸 사람 이름 조회. 업무는 내가 속한 프로젝트에서 `updatedAt` 이후 바뀐 업무, 내 역할(to·cc·from, 그룹 포함), 새 업무의 본문 앞부분, 업무별 최근 댓글 20개. 결과에 `coverage`, `gaps`, `faults`, `errors`를 담는다. 기존 429 대기와 동시 4개 제한을 그대로 쓴다.
- [ ] 결과: `fetchChanges(since: BriefingCursor) -> Collected`.
- [ ] 첫 상자: 앱 토큰으로 `/messenger/v1/channels`가 200을 주는지 실제 계정에서 한 번 확인한다. CLI는 같은 토큰을 쓰므로 될 것으로 추정한다.
- [ ] 검증(단위): 새 시나리오 `messenger-basic`, `messenger-gap`, `changed-tasks`, `comment-limit`, `messenger-forbidden`을 추가하고 `expected.json`과 비교한다.
- [ ] 검증(실제): 모의 서버로 e2e에 수집 명령(`collect`)을 추가해 결과 JSON을 비교한다. 실제 계정에서 업무 시간 안에 한 번 돌려 `collect_dooray.py chat`, `task`와 건수를 대조한다.
- [ ] 검증(성능): 요청 수. 기준값은 trunk의 5분 동기화 1회 요청 수(모의 서버 `/__mock/requests`로 잰다). 메신저 감지 1회는 방 목록 1 + 바뀐 방 수를 넘으면 실패, 업무 수집 1회는 프로젝트 수 × (1 + 페이지) + 관련 업무 수 × 2를 넘으면 실패.

## P6 · AI 실행기

- [ ] 의존: P2
- [ ] 파일: `Sources/Briefing/Runner/Runner.swift`, `ClaudeRunner.swift`, `CodexRunner.swift`, `LoginStatus.swift`, `Sources/Briefing/Prompts/common.md`, `realtime.md`, `schema/*.json`, `tools/fake-runner/fake-runner.sh`
- [ ] 변경: 실행 파일 찾기(환경 변수 → ChatGPT 앱 안 codex → PATH → 알려진 위치), `claude auth status`·`codex login status`로 로그인 상태, `Process`로 실행(표준 입력에 수집 결과 전달 후 닫기, 전용 작업 폴더, 10분 넘으면 프로세스 그룹 종료), 30초 안에 실패하면 모델·추론 강도를 빼고 한 번 더 실행, 출력 JSON을 경계에서 한 번 파싱해 `Briefing`으로 변환. Claude는 `--permission-mode dontAsk`, 허용 도구는 Slack 읽기 도구만. 지시문은 기존 `공통 규칙.md`·`실시간 브리핑.md`에서 조회 명령을 빼고 "주어진 JSON에서 고르고 스키마로 답하라"로 고쳐 앱 리소스로 넣는다.
- [ ] 결과: `run(.realtime, input: Collected) async -> Result<Briefing, RunFailure>`.
- [ ] 첫 상자: 두 가지를 실행해서 정한다. (1) `claude -p`와 `codex exec`가 표준 입력으로 큰 프롬프트(200KB)를 받는지. 인자로 넘기면 macOS 인자 한도에 걸릴 수 있다. (2) 전용 작업 폴더에서 실행해도 Claude의 Slack 커넥터가 살아 있는지.
- [ ] 검증(단위): 가짜 실행기 스크립트로 성공, 빈 출력, 스키마 위반, 시간 초과, 빠른 실패 후 재실행을 테스트한다. 기존 `briefing/eval/cases/basic.json`을 fixture로 옮겨 스키마 파싱까지 확인한다.
- [ ] 검증(실제): 실제 계정으로 `basic` 사례를 claude opus medium으로 3회 실행한다. 통과 조건은 3회 모두 `expect.todo`의 ID가 `refs`에 있고 `expect.not_todo`의 ID가 없는 것. codex 기본 모델로 1회 같은 조건.
- [ ] 검증(성능): 실행 시간. 기준값은 기존 저장소의 측정(opus medium 85~120초). 같은 사례에서 150초를 넘으면 실패.

## P7 · 실시간 브리핑

- [ ] 의존: P4, P5, P6
- [ ] 파일: `Sources/Briefing/Watch/Triggers.swift`, `Watcher.swift`, `BriefingCursor.swift`, `AppModel.swift`, `fixtures/rules/briefing-triggers.json`, `tools/e2e/run.py`
- [ ] 변경: `watch_dooray.py`의 `chat_rule`, `task_rule`을 순수 함수로 옮긴다. 기존 분 단위 heartbeat에서 메신저는 1분마다, 업무는 10분마다 감지하고, 대기 목록이 있고 5분이 지났으면 실행한다. 처음 본 방은 기준 시각만 기록한다. 결과를 저장하고 알림을 보낸다. 잠자기 중에는 멈추고 깨어난 뒤 이어 간다.
- [ ] 결과: 브리핑을 켜 두면 새 요청이 들어온 뒤 몇 분 안에 알림과 버블이 생긴다.
- [ ] 검증(단위): `briefing-triggers.json`에 1:1 메시지, 내 이름 언급, 긴급 낱말, 봇 메시지, 내 메시지, 새 배정, 참조만 된 업무를 넣고 표 기반으로 테스트한다. 대기·쿨다운·실패 재시도는 가짜 시계로 테스트한다.
- [ ] 검증(실제): 모의 서버에 "1분 뒤 새 메시지가 생기는" 시나리오와 가짜 실행기를 붙여 e2e로 돌린다. 통과 조건은 새 메시지 뒤 6분 안에 콘솔에 `briefing` 상태 줄이 찍히고 알림이 한 건인 것. 실제 계정에서 동료에게 1:1 메시지를 받아 한 번 확인한다.
- [ ] 검증(성능): 업무 시간 1시간 동안 Dooray 요청 수와 앱 CPU. 기준값은 trunk에서 같은 1시간(5분 동기화만). 요청 수가 기준값 + 60(방 목록) + 새 메시지가 있는 방 수 × 2 + 처음 보는 보낸 사람 수 + 업무 수집 6회분을 넘거나, 유휴 CPU 평균이 1%를 넘으면 실패.

## P8 · 설정 브리핑 탭, 요일별 시간, 처음 켜기

- [ ] 의존: P1, P2, P6. 정한 것 1, 2.
- [ ] 파일: `SettingsWindow.swift`, `SettingsStore.swift`, `Sources/ToDoorayApp/Briefing/OnboardingView.swift`, `HoursSheet.swift`
- [ ] 변경: 와이어프레임 5·11·12번. AI 계정과 모델, 업무 시간, 주기, 실시간 감시, 알림 방식, 보관 기간(기본 30일, 다섯 가지 중 선택, 줄이면 "n일 전 기록이 지워집니다" 확인). 처음 켜기의 사내 정책 확인 체크. 기존 `~/.config/dooray/briefing.json`이 있으면 값을 채워 넣고, 기존 LaunchAgent가 있으면 안내를 띄운다.
- [ ] 결과: 사용자가 설정 창에서 브리핑을 켜고 끈다.
- [ ] 검증(단위): 설정 초안 검증(퇴근이 출근보다 늦음, 근무일 하나 이상)과 기존 JSON 가져오기를 fixture로 테스트한다.
- [ ] 검증(실제): Debug 빌드에서 처음 켜기를 끝까지 진행하고, 요일별 시간을 바꾸면 미리 보기의 실행 시각이 바뀌는지 확인한다. 캡처를 와이어프레임 5·11·12번과 비교한다.
- [ ] 검증(성능): 해당 없음.

## P9 · 오늘 전체 브리핑

- [ ] 의존: P7, P8
- [ ] 파일: `FullSchedule.swift`, `Prompts/full.md`, `schema/full.json`, `AppModel.swift`
- [ ] 변경: 요일별 실행 시각에 하루 전체 범위로 수집하고 실행한다. 이미 알린 건은 "이전에 알림", 처음은 "신규". 처리한 일, 대화 요약, 확인 범위. 깨어났을 때 지나친 실행은 업무 시간 안일 때 한 번만 보충한다. 실시간 실행과 겹치면 하나씩 차례로 돈다.
- [ ] 결과: 와이어프레임 3번이 실제 데이터로 나온다.
- [ ] 검증(단위): 일정 계산과 보충 실행을 가짜 시계로 테스트한다. 실시간과 전체가 동시에 예정되면 하나만 실행되는지 확인한다.
- [ ] 검증(실제): 가짜 실행기 e2e와 실제 계정 1회. 통과 조건은 미처리·처리·대화 요약·확인 범위 네 구획이 모두 있고, 같은 건이 바로 뒤 실시간 브리핑에서 다시 알려지지 않는 것.
- [ ] 검증(성능): 실행 시간. 기준값은 기존 무인 실행 측정(6분 22초, Slack 포함). 같은 날 데이터로 7분을 넘으면 실패.

## P10 · 메모리

- [ ] 의존: P9. 정한 것 2.
- [ ] 파일: `Sources/Briefing/Memory/*`, `Sources/ToDoorayApp/Briefing/MemoryWindow.swift`, 버블 뷰
- [ ] 변경: `memory.py`의 규칙을 옮긴다(직접 입력은 브리핑이 바꾸지 못함, 칸 제한, 비밀 낱말 거절, 한 번에 10개, 확인 요청 3개씩 20개까지). 전체 브리핑 응답의 `memory` 제안을 앱이 검증해 반영한다. 확인 요청 버블에서 바로 답하기, "할 일 아님" 뒤 판단 규칙 제안. 와이어프레임 4·13번. 기존 `briefing-memory.json`을 한 번 가져온다.
- [ ] 결과: 사용자가 버블과 메모리 창에서 메모리를 보고 고친다.
- [ ] 검증(단위): `memory.py`의 테스트 사례를 fixture로 옮겨 같은 결과가 나오는지 비교한다.
- [ ] 검증(실제): 실제 전체 브리핑 1회 뒤 메모리 창에 "브리핑 기록" 항목이 생기고, 확인 요청 버블에서 답하면 "직접 입력"으로 바뀌는지 확인한다.
- [ ] 검증(성능): 해당 없음.

## P11 · Slack 상태 확인

- [ ] 의존: P6, P8
- [ ] 파일: `SettingsWindow.swift`, `SlackProbe.swift`
- [ ] 변경: 와이어프레임 6번의 Slack 구획. "지금 확인"은 선택한 실행기로 채널 목록을 읽기 전용으로 한 번 조회한다. 브리핑 결과의 `coverage`에 Slack 실패가 있으면 상태를 "인증 필요"로 바꾼다.
- [ ] 첫 상자: `codex exec`에서 Slack을 읽을 수 있는지 확인한다. 안 되면 Codex 실행기에서는 Slack을 "지원하지 않음"으로 표시한다.
- [ ] 검증(실제): Slack 연결이 있을 때와 끊었을 때 상태 표시가 바뀌는지 확인한다.
- [ ] 검증(성능): 해당 없음.

## P12 · Dooray 메일

- [ ] 의존: P5, P8. 정한 것 3.
- [ ] 파일: `Sources/DooraySync/Mail/MailClient.swift`, `IMAPSession.swift`, `IMAPResponse.swift`, `NetworkLink.swift`, `MIMEText.swift`, `MailPasswordStore.swift`, `Tests/DooraySyncTests/Mail*`, `fixtures/mail/*`, 연결 탭. 외부 패키지는 쓰지 않는다(정한 것 3)
- [ ] 변경: 와이어프레임 6번 메일 구획과 14번의 메일 인증 실패. IMAP 비밀번호는 키체인에만 저장한다. 연결 확인, `EXAMINE INBOX`, 직전 근무일 퇴근 이후 `UID SEARCH`, 제목·보낸 사람·받은 시각, 직접 대응이 필요한 메일만 `BODY.PEEK`로 본문 2,800자까지. HTML 본문은 보이는 글자만 남기고 링크 주소는 버린다. 메일 ID는 기존과 같은 `UIDVALIDITY:UID`.
- [ ] 첫 상자: 두 패키지의 최신 태그와 라이선스, 앱 크기 증가를 확인한다. 정식 버전이 아니거나 앱이 5MB 넘게 커지면 계획을 다시 검토한다.
- [ ] 검증(단위): 저장해 둔 IMAP 응답과 MIME 메일(EUC-KR 제목, quoted-printable 본문, HTML만 있는 메일, 첨부가 섞인 multipart)을 fixture로 파싱한다.
- [ ] 검증(실제): 실제 계정에서 연결 확인 뒤 메일 한 통을 읽고, Dooray 메일 웹에서 그 메일이 여전히 읽지 않음인지 확인한다. 같은 날 `collect_dooray.py mail`과 건수를 대조한다.
- [ ] 검증(성능): 앱 크기와 첫 실행 시간. 기준값은 P11까지 합친 trunk의 Release 앱 크기와 실행부터 메뉴바 표시까지의 시간. 크기 5MB, 실행 시간 200ms 넘게 늘면 실패.

## 아직 확인하지 않은 것

- 앱 토큰으로 메신저 API가 열리는지 (P5 첫 상자)
- 큰 프롬프트를 표준 입력으로 넘기는 방식, 전용 작업 폴더에서의 Slack 커넥터 (P6 첫 상자)
- ad-hoc 서명 Debug 빌드의 알림 (P4 첫 상자)
- 1분 감지가 Dooray 요청 제한에 걸리는지. 기존 감시와 같은 주기이지만 앱의 5분 동기화가 더해진다 (P7 성능 상자). 모의 서버에서는 시간당 +92건(채널 목록 60, 바뀐 방 읽기 4, 이름 1, 업무 수집 5회 25, 새 업무 댓글·본문 2)이었다. 실제 계정의 429 여부는 아직 모른다
