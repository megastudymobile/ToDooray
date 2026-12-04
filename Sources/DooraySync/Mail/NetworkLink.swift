// Author: JunyoungJung · 2026-12-02
import Foundation
import Network
import os

/// Network.framework의 TLS 연결. 서버 인증서와 호스트 이름은 시스템이 확인한다. TLS 1.2 이상만 쓴다.
///
/// 연결과 응답 하나마다 `timeout`을 둔다. 시간이 지나면 연결을 끊어 기다리던 쪽을 깨운다. 작업이
/// 취소돼도 연결을 끊는다.
final class NetworkLink: IMAPLink {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "ToDooray.mail.imap")
    private let timeout: Duration

    private init(connection: NWConnection, timeout: Duration) {
        self.connection = connection
        self.timeout = timeout
    }

    static func open(host: String, port: Int, timeout: Duration) async throws(MailError) -> NetworkLink {
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { throw .unreachable }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = Int(timeout.components.seconds)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: NWParameters(tls: tls, tcp: tcp))
        let link = NetworkLink(connection: connection, timeout: timeout)
        try await link.start()
        return link
    }

    private func start() async throws(MailError) {
        let connection = connection
        let result: Result<Void, MailError> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let once = Once(continuation)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        once.resume(.success(()))
                    case .waiting, .failed, .cancelled:
                        // waiting은 주소를 찾지 못했거나 연결이 거부됐거나 네트워크가 없을 때다. 기다리지 않고
                        // 실패로 본다. TLS 인증서 오류도 failed로 온다.
                        if once.resume(.failure(.unreachable)) { connection.cancel() }
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout.seconds) {
                    if once.resume(.failure(.unreachable)) { connection.cancel() }
                }
            }
        } onCancel: {
            connection.cancel()
        }
        if Task.isCancelled { throw .cancelled }
        try result.get()
    }

    func send(_ bytes: [UInt8]) async throws(MailError) {
        let connection = connection
        let result: Result<Void, MailError> = await withCheckedContinuation { continuation in
            connection.send(content: Data(bytes), completion: .contentProcessed { error in
                continuation.resume(returning: error == nil ? .success(()) : .failure(.unreachable))
            })
        }
        if Task.isCancelled { throw .cancelled }
        try result.get()
    }

    func receive() async throws(MailError) -> [UInt8] {
        let connection = connection
        let result: Result<[UInt8], MailError> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let once = Once(continuation)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                    if let data, !data.isEmpty {
                        once.resume(.success([UInt8](data)))
                    } else if error != nil {
                        once.resume(.failure(.unreachable))
                    } else {
                        // 데이터 없이 끝났다: 서버가 연결을 닫았다.
                        _ = isComplete
                        once.resume(.success([]))
                    }
                }
                queue.asyncAfter(deadline: .now() + timeout.seconds) {
                    if once.resume(.failure(.timedOut)) { connection.cancel() }
                }
            }
        } onCancel: {
            connection.cancel()
        }
        if Task.isCancelled { throw .cancelled }
        return try result.get()
    }

    func close() async {
        connection.cancel()
    }
}

/// 연속(continuation)을 한 번만 깨운다. 연결 상태, 응답, 시간 초과가 서로 먼저 깨우려 하기 때문이다.
private final class Once<Value: Sendable>: Sendable {
    private let state: OSAllocatedUnfairLock<CheckedContinuation<Result<Value, MailError>, Never>?>

    init(_ continuation: CheckedContinuation<Result<Value, MailError>, Never>) {
        state = OSAllocatedUnfairLock(initialState: continuation)
    }

    /// 처음 부른 쪽이면 깨우고 true.
    @discardableResult
    func resume(_ result: Result<Value, MailError>) -> Bool {
        let continuation = state.withLock { current in
            defer { current = nil }
            return current
        }
        continuation?.resume(returning: result)
        return continuation != nil
    }
}

private extension Duration {
    /// `DispatchTime`에 더할 초.
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
