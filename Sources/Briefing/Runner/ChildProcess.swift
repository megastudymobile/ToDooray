// Author: JunyoungJung · 2026-12-02
import Darwin
import Foundation

/// 명령 하나를 자기만의 프로세스 그룹에서 실행한다. 시간 초과나 작업 취소 때 그 명령이 띄운
/// 자식 프로세스까지 한꺼번에 끝내기 위해서다. Foundation의 `Process`는 프로세스 그룹을 만들지
/// 못하므로 `posix_spawn`을 직접 쓴다.
///
/// 기본 실행은 표준 입력에 `input`을 다 쓴 뒤 닫는다. 응답을 기다린 뒤 다음 요청을 보내야 하는
/// 명령도 같은 취소와 시간 제한을 쓴다. 표준 오류는 실행기가 프롬프트를 되풀이할 수 있어 짧게 자른다.
enum ChildProcess {
    struct Request: Sendable {
        let executable: String
        let arguments: [String]
        let environment: [String: String]
        let directory: URL
        let input: Data
        let timeout: Duration
        var outputLimit = 16 << 20
        var errorLimit = 64 << 10
        /// 표준 출력을 한 줄 읽을 때마다 부른다. 줄바꿈은 빼고 넘긴다. 읽는 스레드에서 부르므로
        /// 오래 걸리는 일은 하지 않는다. `outputLimit`과 관계없이 모든 줄을 받는다.
        var onOutputLine: (@Sendable (Data) -> Void)?
    }

    enum Exit: Sendable, Equatable {
        /// `status`는 종료 코드다. 시그널로 끝났으면 128 + 시그널 번호다.
        case exited(status: Int32, output: Data, error: Data)
        case timedOut
        case cancelled
        /// `posix_spawn`이 이 errno로 실패했다. 예: ENOENT.
        case launchFailed(Int32)
    }

    static func run(
        _ request: Request,
        exchange: (@Sendable (_ input: FileHandle, _ output: FileHandle) -> Data)? = nil
    ) async -> Exit {
        let pid: pid_t
        let pipes: Pipes
        switch spawn(request) {
        case .success(let started):
            (pid, pipes) = started
        case .failure(let failure):
            return .launchFailed(failure.code)
        }

        async let outputData = onThread {
            if let exchange {
                let input = FileHandle(fileDescriptor: pipes.input, closeOnDealloc: false)
                let output = FileHandle(fileDescriptor: pipes.output, closeOnDealloc: false)
                let response = exchange(input, output)
                try? input.close()
                // 표준 입력을 닫아 종료를 요청한 뒤, 남은 출력은 끝까지 읽어 버린다.
                _ = readAll(pipes.output, limit: 0)
                return response
            }
            DispatchQueue.global().async { writeAll(request.input, to: pipes.input) }
            return readAll(pipes.output, limit: request.outputLimit, onLine: request.onOutputLine)
        }
        async let errorData = onThread { readAll(pipes.error, limit: request.errorLimit) }

        enum Event { case exited(Int32), timedOut, timerStopped }
        let event: Event = await withTaskCancellationHandler {
            await withTaskGroup(of: Event.self) { group in
                group.addTask { .exited(await onThread { waitForExit(pid) }) }
                group.addTask {
                    do {
                        try await Task.sleep(for: request.timeout)
                        return .timedOut
                    } catch {
                        return .timerStopped
                    }
                }
                var result = Event.timerStopped
                while let next = await group.next() {
                    switch next {
                    case .exited:
                        // 시간 초과로 죽인 뒤 돌아온 종료는 시간 초과로 둔다.
                        if case .timedOut = result {} else { result = next }
                        group.cancelAll()
                    case .timedOut:
                        result = .timedOut
                        killpg(pid, SIGKILL)
                    case .timerStopped:
                        break
                    }
                }
                return result
            }
        } onCancel: {
            killpg(pid, SIGKILL)
        }

        // 명령이 그룹에 남긴 프로세스도 끝낸다. 남은 프로세스가 파이프를 쥐고 있으면 읽기가 끝나지 않는다.
        killpg(pid, SIGKILL)
        let output = await outputData
        let error = await errorData

        if Task.isCancelled { return .cancelled }
        switch event {
        case .timedOut: return .timedOut
        case .exited(let status): return .exited(status: status, output: output, error: error)
        case .timerStopped: return .cancelled
        }
    }

    // MARK: - 실행

    private struct Pipes: Sendable {
        let input: Int32
        let output: Int32
        let error: Int32
    }

    private struct SpawnFailure: Error {
        let code: Int32
    }

    private static func spawn(_ request: Request) -> Result<(pid_t, Pipes), SpawnFailure> {
        var inputPipe: [Int32] = [-1, -1]
        var outputPipe: [Int32] = [-1, -1]
        var errorPipe: [Int32] = [-1, -1]
        guard pipe(&inputPipe) == 0 else { return .failure(SpawnFailure(code: errno)) }
        guard pipe(&outputPipe) == 0 else {
            let code = errno
            inputPipe.forEach { close($0) }
            return .failure(SpawnFailure(code: code))
        }
        guard pipe(&errorPipe) == 0 else {
            let code = errno
            (inputPipe + outputPipe).forEach { close($0) }
            return .failure(SpawnFailure(code: code))
        }
        let childEnds = [inputPipe[0], outputPipe[1], errorPipe[1]]
        let parentEnds = [inputPipe[1], outputPipe[0], errorPipe[0]]

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, inputPipe[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, outputPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, errorPipe[1], STDERR_FILENO)
        posix_spawn_file_actions_addchdir_np(&actions, request.directory.path)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // 자식이 이끄는 새 그룹을 만들고, 표준 입출력 세 개만 물려준다.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var defaultSignals = sigset_t()
        sigemptyset(&defaultSignals)
        sigaddset(&defaultSignals, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)

        let argv = ([request.executable] + request.arguments).map { strdup($0) } + [nil]
        let envp = request.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }

        var pid: pid_t = 0
        let code = posix_spawn(&pid, request.executable, &actions, &attributes, argv, envp)
        childEnds.forEach { close($0) }
        guard code == 0 else {
            parentEnds.forEach { close($0) }
            return .failure(SpawnFailure(code: code))
        }
        // 실행기가 입력을 다 읽기 전에 끝나도 SIGPIPE로 앱이 죽지 않게 한다.
        _ = fcntl(inputPipe[1], F_SETNOSIGPIPE, 1)
        return .success((pid, Pipes(input: inputPipe[1], output: outputPipe[0], error: errorPipe[0])))
    }

    // MARK: - 막히는 작업

    /// 막히는 작업을 Dispatch 스레드에서 돌린다. 10분 걸리는 읽기가 Swift 동시성의 적은 작업
    /// 스레드를 붙잡지 않게 하기 위해서다.
    private static func onThread<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: work()) }
        }
    }

    private static func waitForExit(_ pid: pid_t) -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        // WIFEXITED·WEXITSTATUS·WTERMSIG는 매크로라 Swift에서 쓸 수 없어 직접 푼다.
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) {
        defer { close(descriptor) }
        data.withUnsafeBytes { buffer in
            guard var pointer = buffer.baseAddress else { return }
            var remaining = buffer.count
            while remaining > 0 {
                let written = write(descriptor, pointer, remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    return
                }
                pointer += written
                remaining -= written
            }
        }
    }

    /// 파일 끝까지 읽고 앞에서부터 `limit` 바이트까지만 남긴다. `onLine`이 있으면 읽는 대로 줄마다
    /// 부르고, 끝에 줄바꿈 없이 남은 글도 한 줄로 넘긴다.
    private static func readAll(_ descriptor: Int32, limit: Int, onLine: (@Sendable (Data) -> Void)? = nil) -> Data {
        defer { close(descriptor) }
        var kept = Data()
        var unfinishedLine = Data()
        var buffer = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                break
            }
            if count == 0 { break }
            if kept.count < limit {
                kept.append(contentsOf: buffer[0..<min(count, limit - kept.count)])
            }
            if let onLine {
                unfinishedLine.append(contentsOf: buffer[0..<count])
                while let newline = unfinishedLine.firstIndex(of: UInt8(ascii: "\n")) {
                    let line = unfinishedLine[unfinishedLine.startIndex..<newline]
                    if !line.isEmpty { onLine(Data(line)) }
                    unfinishedLine.removeSubrange(unfinishedLine.startIndex...newline)
                }
            }
        }
        if let onLine, !unfinishedLine.isEmpty { onLine(unfinishedLine) }
        return kept
    }
}
