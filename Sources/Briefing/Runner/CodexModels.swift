// Author: JunyoungJung · 2026-12-03
import Foundation

extension Runner {
    /// Codex가 현재 연결에서 모델 선택기에 노출하는 이름. 조회에 실패하면 nil이다.
    public func codexModels() async -> [String]? {
        guard let executable = RunnerKind.codex.executable(environment: environment, home: home),
              let work = try? prepareDirectories().work
        else { return nil }

        let request = ChildProcess.Request(
            executable: executable, arguments: ["app-server", "--listen", "stdio://"],
            environment: childEnvironment(executable: executable), directory: work,
            input: Data(), timeout: min(timeout, .seconds(20))
        )
        let exit = await ChildProcess.run(request) { input, output in
            var connection = CodexModelConnection(input: input, output: output)
            let models = try? connection.list()
            return models.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        }
        guard case .exited(0, let output, _) = exit else { return nil }
        return try? JSONDecoder().decode([String].self, from: output)
    }
}

/// Codex App Server의 표준 입출력은 한 줄에 JSON 메시지 하나를 보낸다.
private struct CodexModelConnection {
    let input: FileHandle
    let output: FileHandle
    private var buffer = Data()
    private var remainingBytes = 1 << 20

    private struct Initialized: Decodable {}
    private struct Page: Decodable {
        struct Model: Decodable {
            let model: String
            let hidden: Bool?
        }
        let data: [Model]
        let nextCursor: String?
    }

    private struct Response<Value: Decodable>: Decodable {
        let id: Int
        let result: Value?
    }

    private enum ExchangeError: Error { case missingResult, incompleteResponse, repeatedCursor }

    init(input: FileHandle, output: FileHandle) {
        self.input = input
        self.output = output
    }

    mutating func list() throws -> [String] {
        try send("initialize", id: 0, params: ["clientInfo": ["name": "todooray", "version": "1.0.0"]])
        let _: Initialized = try receive(id: 0)
        try send("initialized")

        var models: [String] = []
        var seenModels = Set<String>()
        var seenCursors = Set<String>()
        var cursor: String?
        var id = 1
        repeat {
            var params: [String: Any] = ["includeHidden": false]
            params["cursor"] = cursor
            try send("model/list", id: id, params: params)
            let page: Page = try receive(id: id)
            for entry in page.data where entry.hidden != true && !entry.model.isEmpty {
                guard RealtimeSettings.isValidModelName(entry.model) else { continue }
                if seenModels.insert(entry.model).inserted { models.append(entry.model) }
            }
            cursor = page.nextCursor
            if let cursor, !seenCursors.insert(cursor).inserted { throw ExchangeError.repeatedCursor }
            id += 1
        } while cursor != nil
        return models
    }

    private func send(_ method: String, id: Int? = nil, params: [String: Any] = [:]) throws {
        var message: [String: Any] = ["method": method, "params": params]
        message["id"] = id
        var line = try JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
        line.append(0x0A)
        try input.write(contentsOf: line)
    }

    private mutating func receive<Value: Decodable>(id: Int) throws -> Value {
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[..<newline]
                buffer.removeSubrange(...newline)
                guard let response = try? JSONDecoder().decode(Response<Value>.self, from: line),
                      response.id == id else { continue }
                guard let result = response.result else { throw ExchangeError.missingResult }
                return result
            }
            // App Server는 다음 요청까지 파이프를 열어 둔다. 지금 도착한 데이터만 읽는다.
            let chunk = output.availableData
            guard !chunk.isEmpty, chunk.count <= remainingBytes else { throw ExchangeError.incompleteResponse }
            remainingBytes -= chunk.count
            buffer.append(chunk)
        }
    }
}
