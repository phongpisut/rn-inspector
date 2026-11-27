import Foundation

/// Minimal Chrome DevTools Protocol client over Metro's inspector proxy.
@MainActor
final class CDPClient {
    typealias Message = [String: Any]

    var onEvent: ((String, Message) -> Void)?
    var onClose: ((String?) -> Void)?

    private let session = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private var nextID = 1
    private var pending: [Int: (Message) -> Void] = [:]

    func connect(url: URL, origin: String) {
        var request = URLRequest(url: url)
        // Metro's inspector proxy returns 401 unless the Origin is allowed.
        request.setValue(origin, forHTTPHeaderField: "Origin")
        let t = session.webSocketTask(with: request)
        t.maximumMessageSize = 64 << 20
        task = t
        t.resume()
        receiveLoop()
    }

    func close() {
        let t = task
        task = nil
        t?.cancel(with: .goingAway, reason: nil)
        failAllPending()
    }

    @discardableResult
    func send(_ method: String, _ params: Message = [:]) async -> Message {
        guard let task else { return ["error": ["message": "Not connected"]] }
        let id = nextID
        nextID += 1
        let payload: Message = ["id": id, "method": method, "params": params]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else {
            return ["error": ["message": "Could not encode request"]]
        }
        return await withCheckedContinuation { continuation in
            pending[id] = { continuation.resume(returning: $0) }
            task.send(.string(text)) { [weak self] error in
                guard let error else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.pending.removeValue(forKey: id)?(["error": ["message": error.localizedDescription]])
                    }
                }
            }
        }
    }

    private func receiveLoop() {
        guard let task else { return }
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.task === task else { return }
                    switch result {
                    case .failure(let error):
                        self.finish(error.localizedDescription)
                    case .success(let message):
                        let data: Data?
                        switch message {
                        case .string(let s): data = s.data(using: .utf8)
                        case .data(let d): data = d
                        @unknown default: data = nil
                        }
                        if let data, let obj = try? JSONSerialization.jsonObject(with: data) as? Message {
                            self.dispatch(obj)
                        }
                        self.receiveLoop()
                    }
                }
            }
        }
    }

    private func dispatch(_ obj: Message) {
        if let id = obj["id"] as? Int {
            pending.removeValue(forKey: id)?(obj)
        } else if let method = obj["method"] as? String {
            onEvent?(method, obj["params"] as? Message ?? [:])
        }
    }

    private func finish(_ reason: String?) {
        guard task != nil else { return }
        task = nil
        failAllPending()
        onClose?(reason)
    }

    private func failAllPending() {
        let callbacks = pending
        pending.removeAll()
        callbacks.values.forEach { $0(["error": ["message": "Connection closed"]]) }
    }
}
