import Foundation

struct Friend: Codable, Identifiable, Hashable {
    let id: String
    let name: String
}

struct Message: Codable, Identifiable {
    let id: String
    let from: String
    let name: String
}

struct ServerError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

/// Settings passed in by the simulator test. Always nil in the released app.
private func testSetting(_ name: String) -> String? {
    #if DEBUG
    return ProcessInfo.processInfo.environment[name]
    #else
    return nil
    #endif
}

@MainActor
final class Model: ObservableObject {
    static let shared = Model()

    @Published private(set) var token = testSetting("TEST_TOKEN")
        ?? UserDefaults.standard.string(forKey: "token") ?? ""
    @Published private(set) var code = ""
    @Published private(set) var friends: [Friend] = []
    @Published private(set) var nowPlaying: String?
    @Published var problem: String?

    let audio = AudioBox()
    private var isPlaying = false
    private var played: Set<String> = []

    private struct Registration: Codable { let token: String }
    private struct Me: Codable { let code: String; let friends: [Friend] }
    private struct Failure: Codable { let error: String }

    // MARK: Actions

    func signUp(name: String) async {
        await attempt {
            let data = try await self.call("POST", "register", json: ["name": name])
            let token = try JSONDecoder().decode(Registration.self, from: data).token
            UserDefaults.standard.set(token, forKey: "token")
            self.token = token
            AppDelegate.askForNotifications()
            await self.refresh()
        }
    }

    func addFriend(code: String) async -> Bool {
        await attempt {
            _ = try await self.call("POST", "friends", json: ["code": code])
            await self.refresh()
        }
    }

    func remove(_ friend: Friend) async {
        await attempt {
            _ = try await self.call("DELETE", "friends/\(friend.id)")
            await self.refresh()
        }
    }

    func send(_ file: URL, to friend: Friend) async -> Bool {
        defer { try? FileManager.default.removeItem(at: file) }
        return await attempt {
            let data = try Data(contentsOf: file)
            _ = try await self.call("POST", "messages/\(friend.id)", body: data)
        }
    }

    func sendPushToken(_ hex: String) async {
        guard !token.isEmpty else { return }
        _ = try? await call("POST", "device", json: ["pushToken": hex])
    }

    func refresh() async {
        guard !token.isEmpty else { return }
        do {
            let me = try JSONDecoder().decode(Me.self, from: try await call("GET", "me"))
            code = me.code
            if friends != me.friends { friends = me.friends }
            let waiting = try JSONDecoder().decode([Message].self, from: try await call("GET", "messages"))
            await play(waiting)
        } catch let error as ServerError where error.status == 401 {
            // The server no longer knows this watch, so start again.
            UserDefaults.standard.removeObject(forKey: "token")
            token = ""
        } catch {
            // Usually a brief network drop. The next check tries again.
        }
    }

    // MARK: Playing

    private func play(_ messages: [Message]) async {
        guard !isPlaying else { return }
        isPlaying = true
        defer { isPlaying = false; nowPlaying = nil }
        for message in messages {
            if audio.isRecording { return }
            if !played.contains(message.id) {
                guard let data = try? await call("GET", "messages/\(message.id)") else { continue }
                if audio.isRecording { return }
                nowPlaying = message.name
                // If talking interrupts it, keep the message and play it again later.
                guard await audio.play(data) else { return }
                played.insert(message.id)
            }
            _ = try? await call("DELETE", "messages/\(message.id)")
        }
    }

    // MARK: Network

    @discardableResult
    private func attempt(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    private func call(_ method: String, _ path: String,
                      json: [String: String]? = nil, body: Data? = nil) async throws -> Data {
        let host = Bundle.main.object(forInfoDictionaryKey: "ServerHost") as? String ?? ""
        let server = testSetting("TEST_SERVER") ?? "https://\(host)"
        guard let url = URL(string: "\(server)/\(path)") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.httpBody = try JSONEncoder().encode(json)
        } else {
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw ServerError(status: status, message: message ?? "Server problem (\(status))")
        }
        return data
    }
}
