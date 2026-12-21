#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct SummaryPanel: View {
    let analysis: RecapAnalysis
    @Environment(\.summaryAccess) private var token
    @State private var installed = false
    @State private var picking = false
    @State private var removing = false
    @State private var gemmaOpen = false
    @State private var cloudOpen = false
    @State private var message = ""
    @State private var text: String?
    @State private var source = "Session analysis · Calculated"
    @State private var action = Action.local

    private enum Action: Equatable {
        case idle, local, install(URL), remove, cloud
    }

    private var busy: Bool { action != .idle }

    var body: some View {
        Section(source) {
            Text(text ?? analysis.facts)
                .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
                    if case .success(let file) = result { action = .install(file) }
                    else { message = "Couldn’t open the file. Try again from Files." }
                }
                .confirmationDialog("Remove Gemma from this iPhone?", isPresented: $removing) {
                    Button("Remove model", role: .destructive) { action = .remove }
                }
                .task(id: action) { [action] in
                    if action != .cloud { await perform(action) }
                }
            if busy {
                ProgressView(action == .cloud ? "Asking OpenAI…" : action == .local ? "Checking on-device summary…" : "Updating Gemma…")
                    .font(.footnote)
            }
            if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
            DisclosureGroup("On-device Gemma", isExpanded: $gemmaOpen) {
                if installed {
                    Text("Gemma 3 270M · Installed on this iPhone").font(.footnote)
                    Button("Try Gemma again") { action = .local }.disabled(busy)
                    Button("Remove model", role: .destructive) { removing = true }.disabled(busy)
                } else {
                    Text("Import the 304 MB Gemma 3 270M IT model once to use it for summaries on this iPhone. Review and accept the publisher’s terms on Hugging Face before downloading.")
                        .font(.footnote)
                    Link("Model page and terms", destination: URL(string: "https://huggingface.co/litert-community/gemma-3-270m-it")!)
                    Text(Gemma.filename).font(.caption.monospaced()).textSelection(.enabled)
                    Button("Import from Files") { picking = true }.disabled(busy)
                }
            }
            if let service = CloudSummary.configured {
                DisclosureGroup("Summarize with OpenAI", isExpanded: $cloudOpen) {
                    if service.local || token != nil {
                        Text("Send this session’s type, duration and previous average through SaunaWise to OpenAI once. Notes, temperature, heart rate and profile stay out of the prompt.")
                            .font(.footnote)
                        Button("Send timing and summarize") {
                            // Only a tap may start a paid request. A List row
                            // disappearing and reappearing must never retry it.
                            guard !busy else { return }
                            action = .cloud
                            Task { await perform(.cloud) }
                        }.disabled(busy)
                    } else {
                        Text("Sign in to request a cloud summary. Local analysis works in guest mode.").font(.footnote)
                    }
                }
            }
        }
    }

    @MainActor private func perform(_ current: Action) async {
        guard current != .idle, !Task.isCancelled else { return }
        message = ""
        defer { if !Task.isCancelled { action = .idle } }
        do {
            switch current {
            case .cloud:
                guard let service = CloudSummary.configured else { return }
                let result = try await service.request(analysis, token: token)
                try Task.checkCancellation()
                text = result
                source = "AI summary · OpenAI"
                return
            case .install(let file): try await Gemma.shared.install(file)
            case .remove: try await Gemma.shared.remove()
            default: break
            }
            installed = await Gemma.shared.installed
            try Task.checkCancellation()
            text = nil
            source = "Session analysis · Calculated"
            if installed {
                let result = await analysis.summary { input in try await Gemma.shared.respond(input) }
                try Task.checkCancellation()
                if let result {
                    source = "AI summary · Gemma on device"
                    text = result
                } else {
                    message = "Gemma couldn’t produce a verified recap. Showing the calculated comparison."
                }
            } else if let result = await analysis.summary(), !Task.isCancelled {
                source = "AI summary · Apple on device"
                text = result
            }
        } catch is CancellationError {
            return
        } catch CloudSummary.Failure.signIn {
            message = "Sign in again to request a cloud summary."
        } catch CloudSummary.Failure.limited {
            message = "Wait a minute before requesting another summary."
        } catch Gemma.Failure.wrongFile {
            message = "The selected file doesn’t match the supported Gemma model. Check the filename and download."
        } catch {
            message = current == .cloud ? "Cloud summary unavailable. Your saved session is unchanged." :
                "Couldn’t update the model. Check the file and available storage."
        }
    }
}
#endif
