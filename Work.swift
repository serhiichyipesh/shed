import SwiftUI

// Several things can be deleted, installed and updated at once. Each shows on its own row how it is doing.

enum Stage { case working, done }

/// Things that change the same files, or use the same package manager, take turns. Everything else runs at the same time.
struct Job { let lane: String, run: @Sendable () -> String? }

@MainActor
final class Lanes {
    private var queues: [String: DispatchQueue] = [:]

    func run(_ job: Job) async -> String? {
        let queue = queues[job.lane] ?? DispatchQueue(label: job.lane)
        queues[job.lane] = queue
        return await withCheckedContinuation { go in queue.async { go.resume(returning: job.run()) } }
    }
}

extension Install {
    /// "Claude in some-project" belongs to Claude.
    var app: String { owner.components(separatedBy: " in ")[0] }
    var lane: String { switch owner { case "Homebrew", "npm": owner; case "App", "Own installer": path ?? owner; default: app } }
}

extension Harness.Package {
    var lane: String { if case .npm = self { "npm" } else { "Homebrew" } }
}

/// What went wrong. One for the whole app, so it is seen even when you are on another page by then.
@MainActor @Observable
final class Notice {
    static let shared = Notice()
    var text: String?
    func add(_ errors: [String]) { if !errors.isEmpty { text = ([text].compactMap { $0 } + errors).joined(separator: "\n") } }
}

/// Long enough to see that it worked.
func showDone() async { try? await Task.sleep(for: .seconds(0.9)) }

/// Takes the place of a row's buttons.
struct StageView: View {
    let stage: Stage
    var body: some View {
        Group {
            if stage == .working { ProgressView().controlSize(.small).accessibilityLabel("Working") }
            else { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green).transition(.scale.combined(with: .opacity)).accessibilityLabel("Done") }
        }
        .frame(width: 28, height: 28)
    }
}
