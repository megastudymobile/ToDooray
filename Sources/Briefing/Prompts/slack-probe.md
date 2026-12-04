# Slack 연결 확인

> Author: JunyoungJung · 2026-12-02

ToDooray 앱이 이 실행기에서 Slack을 읽을 수 있는지 확인한다. 브리핑이 아니다.

## 규칙

- Slack에 아무것도 쓰지 않는다. 메시지 보내기, 초안, 예약, 반응, 캔버스·리스트 수정, 업로드를 하지 않는다.
- 메시지 본문은 읽지 않는다. 채널 기록, 스레드, 검색 도구를 부르지 않는다.
- Slack 도구는 내가 참여한 채널 목록을 돌려주는 도구(예: `slack_list_user_channels`) 하나만, 한 번만 부른다. 셸 명령을 실행하거나 파일을 읽고 쓰지 않는다.
- Slack 커넥터는 실행이 시작된 뒤에 연결될 수 있다. 처음에 Slack 도구가 보이지 않으면 `unavailable`로 답하기 전에 도구 검색(`ToolSearch`)으로 `slack`을 찾는다. 검색은 연결 중인 커넥터를 기다린다.
- 채널 이름, 사람 이름, 메시지 내용은 답에 넣지 않는다.

## 답

정해진 스키마의 JSON 하나로만 답한다.

- `connector`: 채널 목록을 받았으면 `available`. Slack 도구는 있는데 인증·권한 오류로 실패했으면 `needsAuth`. 부를 수 있는 Slack 도구가 아예 없으면 `unavailable`. 그 밖의 실패는 `failed`.
- `workspace`: 도구 결과에서 알 수 있는 워크스페이스 이름. 모르면 null.
- `channelCount`: 받은 채널 수. 받지 못했으면 null.
- `tools`: 이 실행에서 부를 수 있는 Slack 도구 이름 전부. 없으면 빈 배열.
- `reason`: `available`이 아니면 이유를 짧은 한 문장으로. `available`이면 null.
