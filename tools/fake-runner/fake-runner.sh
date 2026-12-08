#!/bin/sh
# Author: JunyoungJung · 2026-12-02
#
# Runner 테스트에서 `claude`와 `codex` 대신 쓰는 가짜 실행기. 받은 명령줄의 실행기처럼 답한다.
# `exec ...`이면 Codex(답을 `-o` 파일에 씀), 그 밖에는 Claude(`stream-json`처럼 한 줄에 사건 하나씩
# 쓰고, 마지막 줄에 `structured_output`이 든 결과 객체를 씀)다.
#
#   FAKE_RUNNER_MODE       success | empty | invalid | sleep | fallback | fail   (기본 success)
#                          fallback은 모델·추론 강도 옵션이 있으면 바로 실패하고, 없으면 success처럼 답한다.
#   FAKE_RUNNER_ANSWER     success가 출력할 답 JSON 파일
#   FAKE_RUNNER_FULL_ANSWER 입력이 오늘 전체 브리핑(`"kind":"full"`)일 때 대신 출력할 답 JSON 파일. 없으면
#                          FAKE_RUNNER_ANSWER를 쓴다.
#   FAKE_RUNNER_LOG        폴더. 호출마다 인자를 `args`에 한 줄씩 덧붙이고(끝에 `--` 줄), 표준 입력을
#                          `stdin`에 복사한다. sleep은 자기 자식 프로세스의 pid를 `child.pid`에 쓴다.
#   FAKE_RUNNER_LOGGED_IN  yes | no. `auth status`와 `login status`의 답(기본 yes)
#   FAKE_RUNNER_SLACK_CALLS success에서 답하기 전에 Slack 도구를 부른 것처럼 알리는 횟수(기본 0). 그 뒤에
#                          답을 내는 도구 호출(Claude)이나 답 메시지(Codex)를 알린다.
#   FAKE_RUNNER_STEP_SECONDS 위의 알림 사이마다 기다리는 초(기본 0). 진행 표시를 화면으로 볼 때 쓴다.
#   app-server 명령의 FAKE_RUNNER_MODE: catalog-error는 모델 목록 요청을 거부한다.
set -u

case "${1:-} ${2:-}" in
"app-server --listen")
    [ "${3:-}" = stdio:// ] || exit 2
    IFS= read -r request && case "$request" in *'"method":"initialize"'*) ;; *) exit 2 ;; esac
    printf '%s\n' '{"id":0,"result":{}}'
    IFS= read -r request && case "$request" in *'"method":"initialized"'*) ;; *) exit 2 ;; esac
    IFS= read -r request && case "$request" in *'"method":"model/list"'*) ;; *) exit 2 ;; esac
    if [ "${FAKE_RUNNER_MODE:-}" = catalog-error ]; then
        printf '%s\n' '{"id":1,"error":{"code":-32603,"message":"Catalog unavailable"}}'
    else
        printf '%s\n' '{"method":"news","params":{}}' \
            '{"id":1,"result":{"data":[{"model":"model-a"},{"model":"hidden","hidden":true},{"model":"--invalid"}],"nextCursor":"next"}}'
        IFS= read -r request && case "$request" in *'"cursor":"next"'*) ;; *) exit 2 ;; esac
        printf '%s\n' '{"id":2,"result":{"data":[{"model":"model-a"},{"model":"model-b"}],"nextCursor":null}}'
    fi
    # App Server는 클라이언트가 표준 입력을 닫을 때까지 연결을 유지한다.
    cat >/dev/null
    exit 0
    ;;
"auth status")
    if [ "${FAKE_RUNNER_LOGGED_IN:-yes}" = yes ]; then
        echo '{"loggedIn":true,"authMethod":"claude.ai","email":"someone@example.test","orgName":"Example","subscriptionType":"pro"}'
        exit 0
    fi
    echo '{"loggedIn":false,"authMethod":"none"}'
    exit 1
    ;;
"login status")
    if [ "${FAKE_RUNNER_LOGGED_IN:-yes}" = yes ]; then
        echo "Logged in using ChatGPT" >&2
        exit 0
    fi
    echo "Not logged in" >&2
    exit 1
    ;;
esac

style=claude
[ "${1:-}" = exec ] && style=codex
answer_file=""
has_model=no
previous=""
for argument in "$@"; do
    [ "$previous" = "-o" ] && answer_file=$argument
    case "$argument" in
    --model | -m | --effort | model_reasoning_effort=*) has_model=yes ;;
    esac
    previous=$argument
done

stdin_copy=$(mktemp "${TMPDIR:-/tmp}/fake-runner.XXXXXX")
trap 'rm -f "$stdin_copy"' EXIT
cat >"$stdin_copy"
if [ -n "${FAKE_RUNNER_LOG:-}" ]; then
    printf '%s\n' "$@" -- >>"$FAKE_RUNNER_LOG/args"
    cp "$stdin_copy" "$FAKE_RUNNER_LOG/stdin"
fi
answer=${FAKE_RUNNER_ANSWER:-}
if [ -n "${FAKE_RUNNER_FULL_ANSWER:-}" ] && grep -q '"kind":"full"' "$stdin_copy"; then
    answer=$FAKE_RUNNER_FULL_ANSWER
fi

mode=${FAKE_RUNNER_MODE:-success}
if [ "$mode" = fallback ]; then
    if [ "$has_model" = yes ]; then
        echo "error: unknown model" >&2
        exit 1
    fi
    mode=success
fi

case "$mode" in
fail)
    echo "error: something broke" >&2
    exit 3
    ;;
sleep)
    sleep 30 &
    [ -n "${FAKE_RUNNER_LOG:-}" ] && echo $! >"$FAKE_RUNNER_LOG/child.pid"
    wait
    exit 0
    ;;
empty) payload="" ;;
invalid) payload='{"todos":"not a list","handled":[],"digests":[],"coverage":{"slack":{"status":"notRequested","messages":0,"reason":null},"notes":[]}}' ;;
*) payload=$(cat "$answer") ;;
esac

# stream-json의 결과 객체는 한 줄이다. JSON 문자열 안에는 줄바꿈이 없으므로 줄바꿈을 지워도 된다.
[ "$style" = claude ] && payload=$(printf '%s' "$payload" | tr -d '\n')

# 실행기가 일하는 동안 내는 진행 사건.
step_seconds=${FAKE_RUNNER_STEP_SECONDS:-0}
[ "$style" = claude ] && printf '%s\n' '{"type":"system","subtype":"init"}'
if [ "$mode" = success ]; then
    calls=${FAKE_RUNNER_SLACK_CALLS:-0}
    while [ "$calls" -gt 0 ]; do
        sleep "$step_seconds"
        if [ "$style" = codex ]; then
            printf '%s\n' '{"type":"item.completed","item":{"id":"item_1","type":"mcp_tool_call","server":"codex_apps","tool":"slack_search","status":"completed"}}'
        else
            printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"mcp__claude_ai_Slack__slack_search_public","input":{}}]}}'
        fi
        calls=$((calls - 1))
    done
    if [ -n "${FAKE_RUNNER_SLACK_CALLS:-}" ]; then
        sleep "$step_seconds"
        if [ "$style" = codex ]; then
            printf '%s\n' '{"type":"item.completed","item":{"id":"item_2","type":"agent_message","text":""}}'
        else
            printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"StructuredOutput","input":{}}]}}'
        fi
        sleep "$step_seconds"
    fi
fi

if [ "$style" = codex ]; then
    printf '%s' "$payload" >"$answer_file"
    printf '%s\n' '{"type":"turn.completed"}'
elif [ -z "$payload" ]; then
    echo '{"type":"result","subtype":"success","is_error":false,"result":"","structured_output":null}'
else
    printf '{"type":"result","subtype":"success","is_error":false,"total_cost_usd":0.25,"structured_output":%s}\n' "$payload"
fi
