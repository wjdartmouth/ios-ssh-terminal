import BerthCore
import Citadel
import Foundation
import NIOCore
import NIOSSH

/// Bridges Citadel's PTY closure to the session actor.
///
/// `TTYStdinWriter` and `TTYOutput` stay on the `withPTY` task. Commands cross
/// that boundary through a stream. `PTYHandles` is unchecked because those
/// Citadel types are not `Sendable`, while a NIO channel is safe for the single
/// pump task that touches it.
actor CitadelChannel: SSHChannel {
    nonisolated let output: AsyncThrowingStream<Data, Error>

    private let outputContinuation: AsyncThrowingStream<Data, Error>.Continuation
    private var commands: AsyncStream<Command>.Continuation?
    private var ready: CheckedContinuation<Void, Error>?
    private var isReady = false
    private var didFinish = false
    private var didFinishOutput = false
    private var pumpTask: Task<Void, Never>?
    private var closeClient: (@Sendable () async -> Void)?
    private var columns = 80
    private var rows = 24
    private var pixelWidth = 0
    private var pixelHeight = 0
    private var pendingReplies: [Reply] = []

    init() {
        let pair = AsyncThrowingStream<Data, Error>.makeStream()
        output = pair.stream
        outputContinuation = pair.continuation
    }

    func attach(_ task: Task<Void, Never>, closeClient: @escaping @Sendable () async -> Void) {
        pumpTask = task
        self.closeClient = closeClient
    }

    func waitUntilReady() async throws {
        if isReady { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if isReady {
                continuation.resume()
            } else {
                ready = continuation
            }
        }
    }

    func pump(inbound: TTYOutput, outbound: TTYStdinWriter) async throws {
        let handles = PTYHandles(inbound: inbound, outbound: outbound)
        let (stream, continuation) = AsyncStream<Command>.makeStream()
        commands = continuation
        markReady()

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                do {
                    for try await event in handles.inbound {
                        let data = Self.bytes(from: event)
                        if !data.isEmpty {
                            await self.emit(data)
                        }
                    }
                } catch {
                    await self.failOutput(error)
                }
            }
            group.addTask {
                for await command in stream {
                    switch command {
                    case .write(let data, let reply):
                        do {
                            var buffer = ByteBufferAllocator().buffer(capacity: data.count)
                            buffer.writeBytes(data)
                            try await handles.outbound.write(buffer)
                            reply.succeed()
                        } catch {
                            reply.fail(error)
                            throw error
                        }
                    case .resize(let columns, let rows, let pixelWidth, let pixelHeight, let reply):
                        do {
                            try await handles.outbound.changeSize(
                                cols: columns,
                                rows: rows,
                                pixelWidth: pixelWidth,
                                pixelHeight: pixelHeight
                            )
                            reply.succeed()
                        } catch {
                            reply.fail(error)
                            throw error
                        }
                    case .stop:
                        return
                    }
                }
            }
            try await group.next()
            group.cancelAll()
        }
    }

    func write(_ data: Data) async throws {
        try await enqueue { reply in
            .write(data, reply)
        }
    }

    func resize(columns: Int, rows: Int, pixelWidth: Int, pixelHeight: Int) async throws {
        self.columns = columns
        self.rows = rows
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        try await enqueue { reply in
            .resize(columns, rows, pixelWidth, pixelHeight, reply)
        }
    }

    func probeKeepAlive() async throws {
        try await resize(
            columns: columns,
            rows: rows,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight
        )
    }

    func close() async {
        let replies = pendingReplies
        pendingReplies.removeAll()
        for reply in replies {
            reply.fail(SSHTransportError.remoteClosed)
        }
        commands?.yield(.stop)
        commands?.finish()
        pumpTask?.cancel()
        finish(nil)
        await closeSSHClient()
    }

    func finish(_ error: Error?) {
        guard !didFinish else { return }
        didFinish = true
        endOutput(error)
        if let error {
            ready?.resume(throwing: error)
        } else {
            ready?.resume()
        }
        ready = nil
        let replies = pendingReplies
        pendingReplies.removeAll()
        for reply in replies {
            reply.fail(error ?? SSHTransportError.remoteClosed)
        }
        commands?.finish()
    }

    private func enqueue(_ make: (Reply) -> Command) async throws {
        guard !didFinish, commands != nil else { throw SSHTransportError.remoteClosed }
        let reply = Reply()
        pendingReplies.append(reply)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            reply.continuation = continuation
            self.commands?.yield(make(reply))
        }
        pendingReplies.removeAll { $0 === reply }
    }

    private func closeSSHClient() async {
        let closer = closeClient
        closeClient = nil
        await closer?()
    }

    private func markReady() {
        isReady = true
        ready?.resume()
        ready = nil
    }

    private func emit(_ data: Data) {
        guard !didFinishOutput else { return }
        outputContinuation.yield(data)
    }

    private func failOutput(_ error: Error) {
        endOutput(error)
    }

    private func endOutput(_ error: Error?) {
        guard !didFinishOutput else { return }
        didFinishOutput = true
        if let error {
            outputContinuation.finish(throwing: error)
        } else {
            outputContinuation.finish()
        }
    }

    private static func bytes(from event: ExecCommandOutput) -> Data {
        switch event {
        case .stdout(let buffer), .stderr(let buffer):
            return Data(buffer.readableBytesView)
        }
    }

    private enum Command: Sendable {
        case write(Data, Reply)
        case resize(Int, Int, Int, Int, Reply)
        case stop
    }
}

private final class Reply: @unchecked Sendable {
    var continuation: CheckedContinuation<Void, Error>?
    private var resumed = false

    func succeed() {
        guard !resumed else { return }
        resumed = true
        continuation?.resume()
        continuation = nil
    }

    func fail(_ error: Error) {
        guard !resumed else { return }
        resumed = true
        continuation?.resume(throwing: error)
        continuation = nil
    }
}

private struct PTYHandles: @unchecked Sendable {
    var inbound: TTYOutput
    var outbound: TTYStdinWriter
}

final class SSHClientBox: @unchecked Sendable {
    let client: SSHClient

    init(_ client: SSHClient) {
        self.client = client
    }

    func close() async {
        try? await client.close()
    }
}
