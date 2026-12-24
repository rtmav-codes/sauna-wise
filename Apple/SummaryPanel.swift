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
        Section {
            Text(text ?? analysis.facts)
                .font(.body.monospacedDigit())
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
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
                    .tint(Color.swHeat)
            }
            if !message.isEmpty {
                Label(message, systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !busy && text == nil {
                Button("Retry on-device summary") { action = .local }
            }
            DisclosureGroup("On-device Gemma", isExpanded: $gemmaOpen) {
                if installed {
                    Label("Gemma 3 270M · Installed on this iPhone", systemImage: "checkmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Try Gemma again") { action = .local }.disabled(busy)
                    Button("Remove model", role: .destructive) { removing = true }.disabled(busy)
                } else {
                    Text("Import the 304 MB Gemma 3 270M IT model once to use it for summaries on this iPhone. Review and accept the publisher’s terms on Hugging Face before downloading.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Link("Model page and terms", destination: URL(string: "https://huggingface.co/litert-community/gemma-3-270m-it")!)
                    Text(Gemma.filename).font(.caption.monospaced()).textSelection(.enabled)
                    Button("Import from Files") { picking = true }.disabled(busy)
                }
            }
            .font(.subheadline.weight(.medium))
            if let service = CloudSummary.configured {
                DisclosureGroup("Summarize with OpenAI", isExpanded: $cloudOpen) {
                    if service.local || token != nil {
                        Text("Send this session’s type, duration and previous average through SaunaWise to OpenAI once. Notes, temperature, heart rate and profile stay out of the prompt.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Send timing and summarize") {
                            // Only a tap may start a paid request. A List row
                            // disappearing and reappearing must never retry it.
                            guard !busy else { return }
                            action = .cloud
                            Task { await perform(.cloud) }
                        }.disabled(busy)
                    } else {
                        Text("Sign in again to request a cloud summary. Local analysis is still available.").font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline.weight(.medium))
            } else {
                Text("Cloud summaries aren’t configured for this login. Try on-device AI or contact support.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text(source).swEyebrow()
        }
        .listRowBackground(Color.swSurface)
    }

    @MainActor private func perform(_ current: Action) async {
        guard current != .idle, !Task.isCancelled else { return }
        message = ""
        defer { if !Task.isCancelled { action = .idle } }
        do {
            switch current {
            case .cloud:
                guard let service = CloudSummary.configured else { throw CloudSummary.Failure.unconfigured }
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
            let result = await analysis.localSummary(gemmaInstalled: installed, gemma: {
                try await Gemma.shared.respond($0)
            })
            try Task.checkCancellation()
            switch result {
            case .gemma(let summary):
                source = "AI summary · Gemma on device"
                text = summary
            case .apple(let summary):
                source = "AI summary · Apple on device"
                text = summary
                if installed { message = "Gemma couldn’t produce a verified recap. Apple generated it on this iPhone." }
            case nil:
                source = "Session analysis · Calculated"
                text = nil
                message = installed
                    ? "On-device AI couldn’t produce a verified recap. Try again or reinstall Gemma."
                    : "On-device AI is unavailable. Import Gemma to generate a recap offline."
                if CloudSummary.configured != nil { message += " You can also choose Summarize with OpenAI." }
            }
        } catch is CancellationError {
            return
        } catch let failure as CloudSummary.Failure {
            message = failure.message
        } catch Gemma.Failure.wrongFile {
            message = "The selected file doesn’t match the supported Gemma model. Check the filename and download."
        } catch {
            message = current == .cloud ? CloudSummary.Failure.unavailable.message :
                "Couldn’t update the model. Check the file and available storage."
        }
    }
}
#endif
