#!/usr/bin/env python3
"""End to end: the real Debug bundle against the mock server, once per scenario tagged "e2e".

Each run starts tools/mock-dooray/server.py on a free loopback port, launches the binary
inside the bundle with its debug console on stdin and stdout, and checks what the app
prints against the scenario's expected.json, the same file the unit tests use.
A scenario in FILTERS also gets each of its task filters through the console, and the run
checks which tasks stay visible, the counts, and that the change sent no request. A scenario in
CHOICES also checks the settings list: every project including one with no task, a filter
that picks only that project, and the on-demand milestone load with its cache. A scenario in
UPDATES also checks how the update check ends for the version the app is pinned at. A scenario in
EDITS also changes tasks the way the panel's right-click menu does: it moves a due date and undoes
it, hits a due someone else moved, completes a task with a comment, and is refused completing
another. The run checks the list, the card text and every request body the mock server received.

A scenario in WATCH runs the realtime briefing instead: the console's `briefing tick` moves the
frozen clock one minute at a time, so an hour of polling takes seconds. The AI is
tools/fake-runner/fake-runner.sh. The scenario runs twice, once with briefings off (the trunk
baseline: only the five-minute task sync) and once on, and the run prints the request counts.
With briefings on, the full briefing ("오늘 전체 브리핑") is on too. `seedFull` stores a full briefing
that already ran today, so the hour starts with no catch-up run; `fullAt` names the slot the hour
crosses, and the run checks that one full briefing fires there and the realtime ticks after it
announce only what arrived later.

The app gets a fake token through TODOORAY_CONFIG, which keeps its settings in memory, so
a run never reads or writes the Keychain or the saved addresses. The same file points the
update check at the mock server's fake release, so a run never calls GitHub.

Usage: run.py --app build/Build/Products/Debug/ToDooray.app [--scenario basic]
"""
import argparse
import json
import os
import queue
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from collections import Counter
from datetime import datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCENARIOS = ROOT / "fixtures" / "scenarios"
SERVER = ROOT / "tools" / "mock-dooray" / "server.py"
SETTLED = {"loaded", "failed", "authFailed"}
MENU_BAR_TITLES = {
    "basic": "디자인 리뷰 반영",
    "rate-limited": "디자인 리뷰 반영",
    "empty": "할 일 없음",
    "unauthorized": "토큰 확인",
    "server-error": "",
}
BASIC_PROJECTS = {
    "3000000000000000001": {"code": "FE"},
    "3000000000000000002": {"code": "APP", "milestones": {
        "picked": {"7000000000000000001": "v1.0.0"}, "withoutMilestone": False}},
}
FILTERS = {
    "basic": [
        {
            "filter": {"projects": BASIC_PROJECTS},
            "visibleIDs": ["5000000000000000001", "5000000000000000004", "5000000000000000005", "5000000000000000003"],
            "hiddenCount": 5,
        },
        {
            "filter": {"directOnly": True},
            "visibleIDs": ["5000000000000000001", "5000000000000000004", "5000000000000000007", "5000000000000000005",
                           "5000000000000000008", "5000000000000000011", "5000000000000000009", "5000000000000000010"],
            "hiddenCount": 1,
        },
        {
            "filter": {"projects": BASIC_PROJECTS, "directOnly": True},
            "visibleIDs": ["5000000000000000001", "5000000000000000004", "5000000000000000005"],
            "hiddenCount": 6,
        },
    ],
}

CHOICES = {
    "basic": {
        "codes": ["APP", "FE", "OPS", "ADMIN"],
        "emptyProject": "3000000000000000004",
        "hiddenCount": 9,
        "milestoneProject": "3000000000000000002",
        "milestones": ["v1.0.0", "v1.0.1", "v1.1.0"],
    },
}

# 업무 고치기. 시각은 scenario.json의 now(2026-11-19 목 12:00 서울) 기준이다.
EDITS = {
    "basic": {
        "move": {"id": "5000000000000000001", "path": "/project/v1/projects/3000000000000000001/posts/5000000000000000001",
                 "preset": "tomorrow", "due": "2026-11-20T09:00:00Z", "sent": "2026-11-20T18:00:00+09:00",
                 "original": "2026-11-18T09:00:00Z", "restored": "2026-11-18T18:00:00+09:00",
                 "message": "FE-1203 마감을 옮겼어요 · 11월 20일 (금) 18:00"},
        "conflict": {"id": "5000000000000000005", "path": "/project/v1/projects/3000000000000000002/posts/5000000000000000005",
                     "message": "APP-91 마감을 바꾸지 못했어요 · 다른 사람이 먼저 마감을 바꿨어요"},
        "complete": {"id": "5000000000000000004", "path": "/project/v1/projects/3000000000000000002/posts/5000000000000000004",
                     "comment": "배포로 해결", "message": "APP-88 업무를 완료했어요"},
        "refused": {"id": "5000000000000000009", "path": "/project/v1/projects/3000000000000000003/posts/5000000000000000009",
                    "message": "OPS-12 완료로 바꾸지 못했어요 · 이 업무를 고칠 권한이 없어요"},
    },
}

MOCK_DMG = "https://github.com/megastudymobile/ToDooray/releases/download/v9.9.9/ToDooray-9.9.9.dmg"
UNREACHABLE_RELEASES = "http://127.0.0.1:9/releases/latest"
UPDATES = {
    "basic": {"version": "1.0.0", "update": {"kind": "available", "version": "9.9.9", "downloadURL": MOCK_DMG}},
    "empty": {"version": "9.9.9", "update": {"kind": "upToDate"}},
    "rate-limited": {"version": "1.0.0", "releases": UNREACHABLE_RELEASES, "update": {"kind": "unknown"}},
}
DEFAULT_VERSION = "1.0.0"

FAKE_RUNNER = ROOT / "tools" / "fake-runner" / "fake-runner.sh"
WATCH = {
    "watch-realtime": {
        "start": "2026-12-02T10:00:00+09:00",
        "ticks": 60,
        "answer": ROOT / "fixtures" / "briefing" / "answers" / "watch-realtime.json",
        "refs": ["chat:2000000000000000901:2100000000000000901", "task:5000000000000000901"],
        "deliveredAt": "2026-12-02T10:10:00+09:00",
        # 바뀐 방(1:1, 그룹), 이름을 처음 조회하는 보낸 사람(이동료, 박팀장), 프로젝트, 업무 확인 주기(분).
        "changedRooms": 2,
        "newSenders": 2,
        "projects": 4,
        "taskPollMinutes": 10,
        # 오늘 09:30 전체 브리핑은 이미 돌았다. 다음 슬롯(11:30)은 이 한 시간 뒤다.
        "seedFull": "2026-12-02T09:36:00+09:00",
    },
    "watch-full": {
        "start": "2026-12-02T10:00:00+09:00",
        "ticks": 40,
        "answer": ROOT / "fixtures" / "briefing" / "answers" / "watch-full-realtime.json",
        "fullAnswer": ROOT / "fixtures" / "briefing" / "answers" / "watch-full.json",
        # 수요일 업무 시작을 08:10으로 옮겨 슬롯을 08:10, 10:10, 12:10으로 만든다.
        "settings": {"workHours": {"days": {day: {"start": "08:10", "end": "18:30"} for day in ["mon", "tue", "wed", "thu", "fri"]}}},
        "seedFull": "2026-12-02T08:16:00+09:00",
        "fullAt": "2026-12-02T10:10:00+09:00",
        "fullRefs": ["chat:2000000000000000901:2100000000000000901", "task:5000000000000000901"],
        "refs": ["chat:2000000000000000902:2100000000000000911"],
        "deliveredAt": "2026-12-02T10:30:00+09:00",
        # 한 시간 뒤에 콘솔의 `briefing full`(브리핑 창의 "지금 브리핑")로 전체 브리핑을 한 번 더 돌린다.
        "fullNow": True,
    },
}


class Failure(Exception):
    pass


class MockServer:
    def __init__(self, scenario: Path):
        self.process = subprocess.Popen(
            [sys.executable, str(SERVER), "--scenario", str(scenario), "--port", "0"],
            stdout=subprocess.PIPE, text=True)
        self.port = int(self.process.stdout.readline().split()[1])

    def get(self, path):
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}{path}", timeout=5) as response:
            return json.load(response)

    def stop(self):
        self.process.terminate()
        self.process.wait(timeout=5)


class App:
    def __init__(self, bundle: Path, env: dict, stderr):
        self.process = subprocess.Popen(
            [str(bundle / "Contents" / "MacOS" / "ToDooray")],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr, text=True, env=env)
        self.lines = []
        self.events = queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.process.stdout:
            self.lines.append(line)
            self.events.put(json.loads(line))

    def send(self, command):
        self.process.stdin.write(command + "\n")
        self.process.stdin.flush()

    def wait_for(self, description, predicate, timeout):
        deadline = time.monotonic() + timeout
        last = None
        while True:
            try:
                last = self.events.get(timeout=max(deadline - time.monotonic(), 0.01))
            except queue.Empty:
                raise Failure(f"timed out waiting for {description}; last event: {json.dumps(last, ensure_ascii=False)}")
            if predicate(last):
                return last

    def ask(self, command, event_type, timeout=5):
        self.send(command)
        return self.wait_for(f"the reply to '{command}'", lambda event: event["type"] == event_type, timeout)

    def quit(self):
        self.send("quit")
        return self.process.wait(timeout=5)

    def kill(self):
        if self.process.poll() is None:
            self.process.kill()
            self.process.wait()


def expect(condition, message):
    if not condition:
        raise Failure(message)


def check(app, server, name, expected):
    state = app.wait_for("the first sync to settle",
                         lambda event: event["type"] == "state" and event["kind"] in SETTLED, timeout=30)

    if "tasks" in expected:
        expect(state["kind"] == "loaded", f"kind is {state['kind']}, expected loaded")
        agenda = [{key: row[key] for key in ("id", "key", "urgency", "state")} for row in state["agenda"]]
        expect(agenda == expected["tasks"],
               "agenda differs from expected.json:\n" + json.dumps(agenda, ensure_ascii=False, indent=2))
        expect(state["header"]["openCount"] == len(expected["tasks"]), "header count is not the open count")
    else:
        kind = "authFailed" if expected["error"] == "unauthorized" else "failed"
        expect(state["kind"] == kind, f"kind is {state['kind']}, expected {kind}")
        if kind == "failed":
            expect(state["error"] == expected["error"], f"error is {state['error']}, expected {expected['error']}")

    title = MENU_BAR_TITLES[name]
    expect(state["menuBar"]["full"] == title, f"menu bar title is {state['menuBar']['full']!r}, expected {title!r}")

    served = Counter(request["path"] for request in server.get("/__mock/requests"))
    for path, count in expected.get("requestCounts", {}).items():
        expect(served[path] == count, f"{served[path]} requests to {path}, expected {count}")
    expect(server.get("/__mock/unmatched") == [], "the app sent a request no route matches")

    # macOS hides a status item when the menu bar is full. The app cannot prevent that, so
    # the check is that it either stays on screen or has fallen back all the way to the icon.
    deadline = time.monotonic() + 5
    while not (state["menuBar"]["onScreen"] or state["menuBar"]["form"] == "iconOnly"):
        expect(time.monotonic() < deadline, "the status item is neither on screen nor reduced to its icon")
        time.sleep(0.3)
        state = app.ask("state", "state")
    placement = "status item on screen" if state["menuBar"]["onScreen"] else "status item hidden by macOS"
    update = check_update(app, server, UPDATES[name]) if name in UPDATES else None

    panel = app.ask("open", "panel")
    expect(panel["open"] and panel["windowNumber"] > 0, "the panel did not open")
    expect(panel["frame"][2] == 400 and panel["frame"][3] > 0, f"panel frame is {panel['frame']}")
    expect(app.ask("state", "state")["panel"]["open"], "state does not report the open panel")
    expect(not app.ask("close", "panel")["open"], "the panel did not close")

    for case in FILTERS.get(name, []):
        check_filter(app, server, state, case)
    if name in CHOICES:
        check_choices(app, server, CHOICES[name])
    edits = check_edits(app, server, EDITS[name]) if name in EDITS else None

    expect(app.quit() == 0, "the app did not exit cleanly")
    summary = f"{state['kind']}, {len(state['agenda'])} tasks, title {title!r}, {placement}"
    if edits:
        summary += f", {edits}"
    return f"{summary}, update {update}" if update else summary


def check_update(app, server, case):
    app.send("state")
    update = app.wait_for("the first update check to end",
                          lambda event: event["type"] == "state" and event["update"]["checked"], timeout=20)["update"]
    expect(update["current"] == case["version"], f"current version is {update['current']}, expected {case['version']}")
    for key in ("kind", "version", "downloadURL"):
        expected = case["update"].get(key)
        expect(update.get(key) == expected, f"update {key} is {update.get(key)!r}, expected {expected!r}")
    served = server.get("/__mock/releases")
    if "releases" in case:
        expect(served == [], f"the mock release was asked for though the app points elsewhere: {served}")
    else:
        asked = [{"userAgent": f"ToDooray/{case['version']}", "accept": "application/vnd.github+json"}]
        expect(served == asked, f"release requests were {served}, expected {asked}")
    return update["kind"]


def check_filter(app, server, unfiltered, case):
    requests = len(server.get("/__mock/requests"))
    expect(app.ask("filter " + json.dumps(case["filter"]), "ok")["type"] == "ok", "the filter command failed")
    state = app.ask("state", "state")
    expect(state["visibleIDs"] == case["visibleIDs"], f"visible ids are {state['visibleIDs']}")
    expect(state["header"]["openCount"] == len(case["visibleIDs"]), f"header count is {state['header']['openCount']}")
    expect(state["hiddenCount"] == case["hiddenCount"], f"hidden count is {state['hiddenCount']}")
    expect(state["filter"].get("directOnly", False) == case["filter"].get("directOnly", False),
           f"state reports directOnly as {state['filter'].get('directOnly')}")
    expect(len(state["agenda"]) == len(unfiltered["agenda"]), "the filter changed the agenda")
    expect(app.ask("open", "panel")["open"], "the panel did not open with a filter on")
    expect(not app.ask("close", "panel")["open"], "the panel did not close")

    expect(app.ask("filter null", "ok")["type"] == "ok", "filter null failed")
    state = app.ask("state", "state")
    expect(state.get("hiddenCount") is None, "hiddenCount stays after the filter is cleared")
    expect(state["visibleIDs"] == [row["id"] for row in unfiltered["agenda"]], "clearing the filter did not show every task")
    expect(state["header"]["openCount"] == unfiltered["header"]["openCount"], "header count did not come back")
    expect(len(server.get("/__mock/requests")) == requests, "changing the filter sent a request")


def check_choices(app, server, case):
    choices = app.ask("choices", "choices")["projects"]
    expect([project["code"] for project in choices] == case["codes"], f"choices are {[p['code'] for p in choices]}")
    empty = next(project for project in choices if project["id"] == case["emptyProject"])
    expect(empty["taskCount"] == 0, f"the project with no task counts {empty['taskCount']}")
    expect(empty["milestoneLoad"].get("state") is None, "milestones loaded before anyone asked")

    requests = len(server.get("/__mock/requests"))
    only_empty = {"projects": {empty["id"]: {"code": empty["code"]}}}
    expect(app.ask("filter " + json.dumps(only_empty), "ok")["type"] == "ok", "the filter command failed")
    state = app.ask("state", "state")
    expect(state["visibleIDs"] == [], f"visible ids are {state['visibleIDs']}")
    expect(state["header"]["openCount"] == 0, f"header count is {state['header']['openCount']}")
    expect(state["hiddenCount"] == case["hiddenCount"], f"hidden count is {state['hiddenCount']}")
    expect(app.ask("filter null", "ok")["type"] == "ok", "filter null failed")
    expect(len(server.get("/__mock/requests")) == requests, "changing the filter sent a request")

    project = case["milestoneProject"]
    path = f"/project/v1/projects/{project}/milestones"
    app.send(f"milestones {project}")
    replies = [app.ask(f"milestones {project}", "milestones")]
    replies.append(app.wait_for("the second milestones reply", lambda event: event["type"] == "milestones", 5))
    for reply in replies:
        expect(reply["load"].get("state") == "loaded", f"milestone load is {reply['load']}")
        names = [milestone["name"] for milestone in reply["milestones"]]
        expect(names == case["milestones"], f"milestones are {names}")
    pages = [request for request in server.get("/__mock/requests") if request["path"] == path]
    expect(len(pages) == 2, f"{len(pages)} milestone requests; two loads should share one two-page fetch")
    expect(server.get("/__mock/unmatched") == [], "the milestone load sent a request no route matches")

    listed = next(p for p in app.ask("choices", "choices")["projects"] if p["id"] == project)
    expect(listed["milestoneLoad"].get("state") == "loaded", f"choices show the load as {listed['milestoneLoad']}")
    names = [milestone["name"] for milestone in listed["milestones"]]
    expect(names == case["milestones"] + ["단계 없음"], f"choices list milestones {names}")


def answer(app, command, timeout=10):
    """A command that replies with either ok or error, such as the task edits."""
    app.send(command)
    return app.wait_for(f"the reply to '{command}'", lambda event: event["type"] in ("ok", "error"), timeout)


def check_edits(app, server, case):
    def sent_since(start):
        return server.get("/__mock/requests")[start:]

    def due_of(task_id):
        rows = [row for row in app.ask("state", "state")["agenda"] if row["id"] == task_id]
        return rows[0].get("due") if rows else "gone"

    # 마감 바꾸기: 다시 읽고, 다른 필드를 그대로 채워 보내고, 다시 읽어 확인한다.
    move = case["move"]
    start = len(server.get("/__mock/requests"))
    reply = answer(app, f"due {move['id']} {move['preset']}")
    expect(reply == {"type": "ok", "message": move["message"]}, f"moving the due replied {reply}")
    expect(due_of(move["id"]) == move["due"], f"the list shows due {due_of(move['id'])}")
    calls = sent_since(start)
    expect([(c["method"], c["path"]) for c in calls] == [("GET", move["path"]), ("PUT", move["path"]), ("GET", move["path"])],
           f"moving the due sent {[(c['method'], c['path']) for c in calls]}")
    body = calls[1]["body"]
    expect(body["dueDate"] == move["sent"] and body["dueDateFlag"] is True, f"the PUT sent due {body['dueDate']}")
    expect(body["subject"] == "결제 모듈 오류 수정" and body["version"] == 3 and body["priority"] == "high",
           f"the PUT did not keep the other fields: {body}")
    # 값이 없는 마일스톤은 키를 빼고 보낸다.
    expect(body["body"]["content"].startswith("결제 실패") and "milestoneId" not in body and body["tagIds"] == [],
           f"the PUT did not keep the body, milestone or tags: {body}")
    expect(body["users"]["to"] == [{"type": "member", "member": {"organizationMemberId": "1000000000000000001"}}],
           f"the PUT sent assignees {body['users']['to']}")
    expect(len(body["users"]["cc"]) == 1, f"the PUT sent cc {body['users']['cc']}")
    state = app.ask("state", "state")
    expect(state["edit"]["kind"] == "finished", f"the card is {state['edit']}")

    start = len(server.get("/__mock/requests"))
    reply = answer(app, "undo")
    expect(reply == {"type": "ok", "message": "FE-1203 마감을 되돌렸어요"}, f"undo replied {reply}")
    expect(due_of(move["id"]) == move["original"], f"undo left due {due_of(move['id'])}")
    puts = [c for c in sent_since(start) if c["method"] == "PUT"]
    expect(len(puts) == 1 and puts[0]["body"]["dueDate"] == move["restored"] and puts[0]["body"]["version"] == 4,
           f"undo sent {[c.get('body', {}).get('dueDate') for c in puts]}")
    expect(answer(app, "undo")["type"] == "error", "a restored due could be undone again")

    # 다른 사람이 먼저 마감을 옮겼으면 보내지 않는다.
    conflict = case["conflict"]
    start = len(server.get("/__mock/requests"))
    reply = answer(app, f"due {conflict['id']} monday")
    expect(reply == {"type": "error", "message": conflict["message"]}, f"the conflict replied {reply}")
    calls = sent_since(start)
    expect([c["method"] for c in calls] == ["GET"], f"the conflict sent {[(c['method'], c['path']) for c in calls]}")

    # 댓글을 남기고 완료하면 목록에서 빠진다.
    complete = case["complete"]
    start = len(server.get("/__mock/requests"))
    reply = answer(app, f"done {complete['id']} {complete['comment']}")
    expect(reply == {"type": "ok", "message": complete["message"]}, f"completing replied {reply}")
    expect(due_of(complete["id"]) == "gone", "the completed task stays in the list")
    calls = sent_since(start)
    expect([(c["method"], c["path"]) for c in calls] == [("POST", complete["path"] + "/logs"), ("POST", complete["path"] + "/set-done")],
           f"completing sent {[(c['method'], c['path']) for c in calls]}")
    expect(calls[0]["body"] == {"body": {"mimeType": "text/x-markdown", "content": complete["comment"]}}, f"the comment was {calls[0]['body']}")
    expect("body" not in calls[1], "set-done sent a body")

    # 완료를 거절하면 목록에 남는다.
    refused = case["refused"]
    reply = answer(app, f"done {refused['id']}")
    expect(reply == {"type": "error", "message": refused["message"]}, f"the refused completion replied {reply}")
    expect(due_of(refused["id"]) != "gone", "the refused task left the list")

    # "날짜 고르기…"는 알럿 창으로 뜬다. 알럿이 떠 있어도 앱은 계속 응답하고 패널은 열려 있다.
    panel = app.ask("open", "panel")
    expect(panel["open"], "the panel did not open")
    alert = app.ask(f"edit pick {move['id']}", "window")
    expect(alert["windowNumber"] is not None, "the date alert did not open")
    shown = [window["windowNumber"] for window in app.ask("windows", "windows")["windows"]]
    expect(alert["windowNumber"] in shown and panel["windowNumber"] in shown, "the alert or the panel is not on screen")
    expect(answer(app, "edit cancel")["type"] == "ok", "edit cancel failed")
    shown = [window["windowNumber"] for window in app.ask("windows", "windows")["windows"]]
    expect(alert["windowNumber"] not in shown, "the date alert stayed after cancel")
    expect(app.ask("state", "state").get("edit") is None, "cancelling the alert left a card")
    expect(not app.ask("close", "panel")["open"], "the panel did not close")

    # 패널 안 카드는 패널을 다시 열면 치운다.
    expect(answer(app, f"edit done {move['id']}")["type"] == "ok", "edit done failed")
    expect(app.ask("state", "state")["edit"]["kind"] == "confirmingDone", "the done card did not open")
    expect(app.ask("open", "panel")["open"], "the panel did not open")
    expect(app.ask("state", "state").get("edit") is None, "opening the panel kept an old card")
    expect(not app.ask("close", "panel")["open"], "the panel did not close")
    expect(server.get("/__mock/unmatched") == [], "an edit sent a request no route matches")
    return "edits: move, undo, conflict, complete, refused"


def run(bundle: Path, directory: Path, spec: dict) -> str:
    expected = json.loads((directory / spec["expect"]).read_text(encoding="utf-8"))
    server = MockServer(directory)
    app = None
    with tempfile.TemporaryDirectory() as work:
        config = Path(work) / "config.json"
        config.write_text(json.dumps({
            "apiBase": f"http://127.0.0.1:{server.port}",
            "webBase": "https://example.dooray.com",
            "token": spec["token"],
            "releasesURL": f"http://127.0.0.1:{server.port}/releases/latest",
        }))
        update = UPDATES.get(directory.name, {})
        env = dict(os.environ, TODOORAY_CONSOLE="1", TODOORAY_CONFIG=str(config),
                   TODOORAY_NOW=spec["now"], TZ=spec["timeZone"],
                   TODOORAY_VERSION=update.get("version", DEFAULT_VERSION))
        env.pop("TODOORAY_RELEASES_URL", None)
        if "releases" in update:
            env["TODOORAY_RELEASES_URL"] = update["releases"]
        try:
            with open(Path(work) / "stderr.log", "w+") as stderr:
                app = App(bundle, env, stderr)
                summary = check(app, server, directory.name, expected)
                stderr.seek(0)
                output = "".join(app.lines) + stderr.read()
                expect(spec["token"] not in output, "the token appears in the app's output")
                return summary
        finally:
            if app:
                app.kill()
            server.stop()


def request_kind(path):
    """Groups a request path for the counts table."""
    parts = path.strip("/").split("/")
    if parts[:3] == ["messenger", "v1", "channels"]:
        return "channels" if len(parts) == 3 else "channelLogs"
    if parts[:3] == ["common", "v1", "members"]:
        return "membersMe" if parts[3] == "me" else "memberName"
    if parts[:3] == ["project", "v1", "projects"]:
        if len(parts) == 3:
            return "projects"
        tail = parts[4:]
        if tail == ["posts"]:
            return "posts"
        if tail[:1] == ["posts"] and tail[-1:] == ["logs"]:
            return "comments"
        if tail[:1] == ["posts"]:
            return "postDetail"
        return tail[0] if tail else "project"
    return path


def run_watch_once(bundle: Path, directory: Path, spec: dict, case: dict, briefing_on: bool) -> dict:
    """Runs the hour of ticks once and returns what happened."""
    server = MockServer(directory)
    app = None
    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        config = work / "config.json"
        settings = {"realtime": {"enabled": briefing_on, "runner": "claude"}, "slack": {"enabled": False}}
        settings.update(case.get("settings", {}))
        briefing = {"enabled": briefing_on, "onboarded": briefing_on, "settings": settings}
        if "seedFull" in case:
            seed_full(work / "briefings", case["seedFull"])
        config.write_text(json.dumps({
            "apiBase": f"http://127.0.0.1:{server.port}",
            "webBase": "https://example.dooray.com",
            "token": spec["token"],
            "briefing": briefing,
        }))
        runner_log = work / "runner-log"
        runner_log.mkdir()
        env = dict(os.environ, TODOORAY_CONSOLE="1", TODOORAY_CONFIG=str(config), TODOORAY_NOW=case["start"],
                   TZ=spec["timeZone"], TODOORAY_VERSION=DEFAULT_VERSION, TODOORAY_BRIEFINGS=str(work / "briefings"),
                   TODOORAY_CLAUDE=str(FAKE_RUNNER), FAKE_RUNNER_MODE="success",
                   FAKE_RUNNER_ANSWER=str(case["answer"]), FAKE_RUNNER_LOG=str(runner_log))
        if "fullAnswer" in case:
            env["FAKE_RUNNER_FULL_ANSWER"] = str(case["fullAnswer"])
        env.pop("TODOORAY_RELEASES_URL", None)
        try:
            with open(work / "stderr.log", "w+") as stderr:
                app = App(bundle, env, stderr)
                state = app.wait_for("the first sync to settle",
                                     lambda event: event["type"] == "state" and event["kind"] in SETTLED, timeout=30)
                expect(state["kind"] == "loaded", f"kind is {state['kind']}, expected loaded")
                start = datetime.fromisoformat(case["start"])
                ticks = []
                served = []
                for minute in range(case["ticks"]):
                    at = (start + timedelta(minutes=minute)).isoformat()
                    began = time.monotonic()
                    ticks.append(app.ask(f"briefing tick {at}", "tick", timeout=30))
                    ticks[-1]["elapsed"] = time.monotonic() - began
                    # 틱마다 그때까지 모의 서버가 받은 요청 수. 틱 하나의 요청을 세는 데 쓴다.
                    served.append(len(server.get("/__mock/requests")))
                full_now = app.ask("briefing full", "ok", timeout=30) if case.get("fullNow") else None
                watch = app.ask("briefing watch", "watch")
                requests = server.get("/__mock/requests")
                expect(server.get("/__mock/unmatched") == [], "the app sent a request no route matches")
                if briefing_on:
                    check_panel_keeps_tab(app)
                expect(app.quit() == 0, "the app did not exit cleanly")
                stderr.seek(0)
                output = "".join(app.lines) + stderr.read()
                expect(spec["token"] not in output, "the token appears in the app's output")
            events = [json.loads(line) for line in app.lines]
            briefings = []
            for day_file in sorted((work / "briefings").glob("????-??-??.json")):
                briefings += json.loads(day_file.read_text())["briefings"]
            # 미리 넣어 둔 전체 브리핑은 이 실행이 만든 것이 아니다.
            briefings = [briefing for briefing in briefings if briefing["id"].lower() != SEEDED_FULL_ID]
            args = (runner_log / "args").read_text() if (runner_log / "args").exists() else ""
            return {
                "requests": requests,
                "events": [event for event in events if event["type"] == "watchEvent"],
                "briefings": briefings,
                "runnerCalls": sum(1 for line in args.splitlines() if line == "--"),
                "watch": watch,
                "ticks": ticks,
                "served": served,
                "fullNow": full_now,
                "slowestTick": max(tick["elapsed"] for tick in ticks),
            }
        finally:
            if app:
                app.kill()
            server.stop()


SEEDED_FULL_ID = "00000000-0000-0000-0000-00000000f011"


def check_panel_keeps_tab(app):
    """패널은 닫았다가 다시 열어도 마지막에 보던 탭으로 연다. 처음에는 업무 탭이다.
    두 탭은 패널 크기가 같아, 탭을 바꿔도 패널이 커지거나 줄지 않는다."""
    tasks = app.ask("open", "panel")
    expect(tasks["tab"] == "tasks", "the panel did not first open on the tasks tab")
    app.ask("briefing open", "briefing", timeout=10)
    briefing = app.ask("state", "state")["panel"]
    expect(briefing["tab"] == "briefing", "briefing open did not show the briefing tab")
    # 위치는 메뉴바 항목을 따라간다. 브리핑 탭에 들어가 읽음 처리되면 메뉴바 제목 폭이 바뀌어 x가 움직일 수 있다.
    expect(briefing["frame"][2:] == tasks["frame"][2:], f"the panel size changed with the tab: {tasks['frame']} → {briefing['frame']}")
    expect(not app.ask("close", "panel")["open"], "the panel did not close")
    expect(app.ask("open", "panel")["tab"] == "briefing", "reopening the panel left the briefing tab")
    expect(not app.ask("close", "panel")["open"], "the panel did not close")


def seed_full(directory: Path, created_at: str):
    """Stores a full briefing with nothing to do at `created_at`, as if today's earlier slot ran."""
    directory.mkdir(parents=True, exist_ok=True)
    record = {
        "version": 1, "day": created_at[:10], "actions": [],
        "briefings": [{
            "id": SEEDED_FULL_ID, "kind": "full", "createdAt": created_at, "runner": "claude",
            "todos": [], "handled": [], "digests": [],
            "coverage": {"checked": {}, "unavailable": {}, "partial": []},
        }],
    }
    (directory / f"{created_at[:10]}.json").write_text(json.dumps(record))


def tick_requests(run: dict, index: int) -> list:
    """The requests the mock server got during tick `index`."""
    begin = run["served"][index - 1] if index > 0 else 0
    return run["requests"][begin:run["served"][index]]


def run_watch(bundle: Path, directory: Path, spec: dict) -> str:
    case = WATCH[directory.name]
    if "fullAt" in case:
        return run_watch_full(bundle, directory, spec, case)
    off = run_watch_once(bundle, directory, spec, case, briefing_on=False)
    expect(off["events"] == [], f"the watcher acted while briefings were off: {off['events']}")
    expect(off["briefings"] == [], "a briefing was stored while briefings were off")
    on = run_watch_once(bundle, directory, spec, case, briefing_on=True)

    delivered = [event for event in on["events"] if event["event"] == "delivered"]
    started = [event for event in on["events"] if event["event"] == "runStarted"]
    expect(len(started) == 1 and len(delivered) == 1,
           f"{len(started)} runs and {len(delivered)} deliveries, expected one each: {on['events']}")
    expect(sorted(delivered[0]["refs"]) == sorted(case["refs"]), f"delivered refs are {delivered[0]['refs']}")
    delivered_at = datetime.fromisoformat(delivered[0]["at"].replace("Z", "+00:00"))
    expect(delivered_at == datetime.fromisoformat(case["deliveredAt"]),
           f"delivered at {delivered[0]['at']}, expected {case['deliveredAt']}")
    expect(on["runnerCalls"] == 1, f"the fake runner ran {on['runnerCalls']} times")
    expect(len(on["briefings"]) == 1, f"{len(on['briefings'])} briefings stored, expected one")
    stored = sorted(ref for todo in on["briefings"][0]["todos"] for ref in todo["refs"])
    expect(stored == sorted(case["refs"]), f"the stored briefing names {stored}")
    expect(on["watch"]["phase"] == "idle" and on["watch"]["pending"] == 0, f"the watcher ended as {on['watch']}")
    failed = [event for event in on["events"] if event["event"] == "failed"]
    expect(failed == [], f"the watcher reported failures: {failed}")

    off_counts = Counter(request_kind(request["path"]) for request in off["requests"])
    on_counts = Counter(request_kind(request["path"]) for request in on["requests"])
    extra = len(on["requests"]) - len(off["requests"])
    task_polls = (case["ticks"] - 1) // case["taskPollMinutes"]
    # 업무 수집 1회: 프로젝트 목록 1 + 프로젝트마다 바뀐 업무 1페이지, 그리고 관련 업무마다 댓글·본문 2.
    task_budget = (task_polls + 1) * (1 + case["projects"]) + 2
    budget = case["ticks"] + case["changedRooms"] * 2 + case["newSenders"] + task_budget
    expect(extra <= budget, f"{extra} requests over the baseline, budget {budget}")
    table = {kind: f"{off_counts.get(kind, 0)}→{on_counts.get(kind, 0)}" for kind in sorted(set(off_counts) | set(on_counts))}
    print(f"      requests by kind (off→on): {json.dumps(table, ensure_ascii=False)}", flush=True)
    return (f"one briefing at {case['deliveredAt'][11:16]} with {len(stored)} refs; requests {len(off['requests'])} off, "
            f"{len(on['requests'])} on (+{extra}, budget +{budget}); slowest tick {on['slowestTick']:.2f}s")


def run_watch_full(bundle: Path, directory: Path, spec: dict, case: dict) -> str:
    off = run_watch_once(bundle, directory, spec, case, briefing_on=False)
    expect(off["events"] == [], f"the watcher acted while briefings were off: {off['events']}")
    expect(off["briefings"] == [], "a briefing was stored while briefings were off")
    expect(off["fullNow"] == {"type": "ok", "accepted": False}, f"`briefing full` with briefings off answered {off['fullNow']}")
    on = run_watch_once(bundle, directory, spec, case, briefing_on=True)
    expect(on["fullNow"] == {"type": "ok", "accepted": True}, f"`briefing full` answered {on['fullNow']}")

    def when(text):
        return datetime.fromisoformat(text.replace("Z", "+00:00"))

    full_at = datetime.fromisoformat(case["fullAt"])
    started = [event for event in on["events"] if event["event"] == "fullStarted"]
    expect(len(started) == 2, f"{len(started)} full runs, expected the scheduled one and `briefing full`: {on['events']}")
    expect("slot" not in started[1], f"`briefing full` started for a slot: {started[1]}")
    expect(when(started[0]["at"]) == full_at and when(started[0]["slot"]) == full_at,
           f"the full run started at {started[0]['at']} for slot {started[0].get('slot')}, expected {case['fullAt']}")
    index = next(i for i, tick in enumerate(on["ticks"]) if when(tick["at"]) == full_at)
    expect(on["ticks"][index]["started"] == ["full"], f"the {case['fullAt'][11:16]} tick started {on['ticks'][index]['started']}")

    delivered = [event for event in on["events"] if event["event"] == "delivered"]
    expect([event["kind"] for event in delivered] == ["full", "realtime", "full"],
           f"deliveries {[(event['kind'], event['at']) for event in delivered]}, expected full, realtime, then `briefing full`")
    full, realtime, _ = delivered
    expect(when(full["at"]) == full_at, f"the full briefing was stored at {full['at']}")
    expect(sorted(full["refs"]) == sorted(case["fullRefs"]), f"the full briefing names {full['refs']}")
    expect(full["digests"] > 0, "the full briefing has no digests")
    expect(when(realtime["at"]) == datetime.fromisoformat(case["deliveredAt"]),
           f"the realtime briefing came at {realtime['at']}, expected {case['deliveredAt']}")
    expect(sorted(realtime["refs"]) == sorted(case["refs"]), f"the realtime briefing names {realtime['refs']}")
    repeated = set(realtime["refs"]) & set(case["fullRefs"])
    expect(not repeated, f"the realtime briefing announced again {repeated}")
    expect(on["runnerCalls"] == 3, f"the fake runner ran {on['runnerCalls']} times, expected two full runs and one realtime run")
    expect([briefing["kind"] for briefing in on["briefings"]] == ["full", "realtime", "full"],
           f"stored {[briefing['kind'] for briefing in on['briefings']]}")
    failed = [event for event in on["events"] if event["event"] == "failed"]
    expect(failed == [], f"the watcher reported failures: {failed}")
    expect(on["watch"]["phase"] == "idle" and on["watch"]["pending"] == 0, f"the watcher ended as {on['watch']}")
    last_tick = when(on["ticks"][-1]["at"])
    expect(when(on["watch"]["lastFullAt"]) == last_tick, f"lastFullAt is {on['watch']['lastFullAt']}, expected the `briefing full` run")

    # 전체 브리핑 틱의 요청: 같은 틱의 꺼짐 실행(작업 목록 동기화만)보다 늘어난 수.
    full_requests = tick_requests(on, index)
    full_extra = len(full_requests) - len(tick_requests(off, index))
    kinds = Counter(request_kind(request["path"]) for request in full_requests)
    expect(full_extra <= 20, f"the full run sent {full_extra} requests over the baseline")
    print(f"      full-run tick requests by kind: {json.dumps(dict(sorted(kinds.items())), ensure_ascii=False)}", flush=True)
    extra = len(on["requests"]) - len(off["requests"])
    return (f"one full briefing at {case['fullAt'][11:16]} ({len(full['refs'])} refs, +{full_extra} requests in that tick), "
            f"then one realtime briefing at {case['deliveredAt'][11:16]} with only the later request, then `briefing full`; "
            f"requests {len(off['requests'])} off, {len(on['requests'])} on (+{extra}); slowest tick {on['slowestTick']:.2f}s")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--scenario")
    args = parser.parse_args()
    if not (args.app / "Contents" / "MacOS" / "ToDooray").exists():
        print(f"no app bundle at {args.app}; run `make app` first", file=sys.stderr)
        return 2

    failed = 0
    ran = 0
    for directory in sorted(path for path in SCENARIOS.iterdir() if (path / "scenario.json").exists()):
        spec = json.loads((directory / "scenario.json").read_text(encoding="utf-8"))
        if args.scenario not in (None, directory.name) or (not args.scenario and "e2e" not in spec["tags"]):
            continue
        ran += 1
        try:
            summary = run_watch(args.app, directory, spec) if directory.name in WATCH else run(args.app, directory, spec)
            print(f"ok    {directory.name}: {summary}", flush=True)
        except (Failure, subprocess.TimeoutExpired) as failure:
            failed += 1
            print(f"FAIL  {directory.name}: {failure}", flush=True)
    print(f"e2e: {ran - failed} passed, {failed} failed")
    return 1 if failed or not ran else 0


if __name__ == "__main__":
    sys.exit(main())
