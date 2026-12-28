import SwiftUI
import WatchKit

struct SignUpView: View {
    @EnvironmentObject private var model: Model
    @State private var name = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 10) {
            Text("WristTalk").font(.headline)
            TextField("Your name", text: $name)
            Button("Start") {
                busy = true
                Task {
                    await model.signUp(name: name)
                    busy = false
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || busy)
        }
        .problemAlert()
    }
}

struct FriendsView: View {
    @EnvironmentObject private var model: Model

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.friends) { friend in
                    NavigationLink(friend.name, value: friend)
                        .swipeActions {
                            Button("Remove", role: .destructive) {
                                Task { await model.remove(friend) }
                            }
                        }
                }
                NavigationLink {
                    AddFriendView()
                } label: {
                    Label("Add friend", systemImage: "person.badge.plus")
                }
            }
            .navigationTitle("WristTalk")
            .navigationDestination(for: Friend.self) { TalkView(friend: $0) }
        }
        .problemAlert()
    }
}

struct AddFriendView: View {
    @EnvironmentObject private var model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Your code").font(.caption).foregroundStyle(.secondary)
                Text(model.code).font(.title3.monospacedDigit().bold())
                TextField("Friend's code", text: $code)
                Button("Add") {
                    Task {
                        let digits = code.filter(\.isNumber)
                        if await model.addFriend(code: digits) { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(code.isEmpty)
            }
        }
    }
}

struct TalkView: View {
    @EnvironmentObject private var model: Model
    let friend: Friend

    @GestureState private var pressing = false
    @State private var startedAt: Date?
    @State private var micAllowed = true
    @State private var status = ""

    private var label: String {
        if startedAt != nil { return "Release to send" }
        if let name = model.nowPlaying { return "\(name) is talking" }
        if !micAllowed { return "Allow the microphone in Settings" }
        return status.isEmpty ? "Hold to talk" : status
    }

    var body: some View {
        VStack(spacing: 8) {
            Circle()
                .fill(startedAt == nil ? Color.orange : Color.red)
                .overlay {
                    Image(systemName: startedAt == nil ? "mic.fill" : "waveform")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.black)
                }
                .scaleEffect(pressing ? 0.92 : 1)
                .animation(.easeOut(duration: 0.15), value: pressing)
                // GestureState also resets when the system cancels the touch.
                .gesture(DragGesture(minimumDistance: 0).updating($pressing) { _, state, _ in state = true })
                .accessibilityLabel("Hold to talk")
            Text(label)
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .navigationTitle(friend.name)
        .task { micAllowed = await model.audio.askForMicrophone() }
        .onChange(of: pressing) { _, isDown in
            if isDown { start() } else { stop() }
        }
        .onDisappear { stop() }
    }

    private func start() {
        guard micAllowed, startedAt == nil else { return }
        do {
            try model.audio.startRecording()
            startedAt = Date()
            WKInterfaceDevice.current().play(.start)
        } catch {
            status = "Couldn't record"
        }
    }

    private func stop() {
        guard let began = startedAt else { return }
        startedAt = nil
        guard let file = model.audio.stopRecording(after: Date().timeIntervalSince(began)) else {
            status = "Hold longer to talk"
            return
        }
        status = "Sending…"
        Task {
            let sent = await model.send(file, to: friend)
            status = sent ? "Sent" : "Not sent"
            WKInterfaceDevice.current().play(sent ? .success : .failure)
        }
    }
}

private extension View {
    func problemAlert() -> some View { modifier(ProblemAlert()) }
}

private struct ProblemAlert: ViewModifier {
    @EnvironmentObject private var model: Model

    func body(content: Content) -> some View {
        content.alert("Something went wrong", isPresented: Binding(
            get: { model.problem != nil },
            set: { if !$0 { model.problem = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
    }
}
