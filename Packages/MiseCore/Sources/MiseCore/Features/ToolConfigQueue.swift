import Foundation

/// mise checks that the global config stayed unchanged throughout an install.
/// Admit consecutive installs together, but never let them pass a pending global switch.
@MainActor final class ToolConfigQueue {
    enum Operation { case install, switchGlobal }

    private struct Request {
        let id: UUID
        let operation: Operation
        let continuation: CheckedContinuation<Void, Error>
    }

    private var pending: [Request] = []
    private var installs = 0
    private var switching = false

    func run(_ operation: Operation, onWait: () -> Void, perform: () async throws -> Void) async throws {
        try Task.checkCancellation()
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.append(Request(id: id, operation: operation, continuation: continuation))
                admit()
                if pending.last?.id == id { onWait() }
            }
        } onCancel: {
            Task { @MainActor in
                guard let index = self.pending.firstIndex(where: { $0.id == id }) else { return }
                self.pending.remove(at: index).continuation.resume(throwing: CancellationError())
                self.admit()
            }
        }
        defer {
            switch operation {
            case .install: installs -= 1
            case .switchGlobal: switching = false
            }
            admit()
        }
        try Task.checkCancellation()
        try await perform()
    }

    private func admit() {
        while !switching, let next = pending.first {
            switch next.operation {
            case .install: installs += 1
            case .switchGlobal:
                guard installs == 0 else { return }
                switching = true
            }
            pending.removeFirst().continuation.resume()
        }
    }
}
