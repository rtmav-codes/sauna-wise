import Foundation
#if (os(iOS) || os(macOS)) && canImport(FoundationModels)
import FoundationModels
#endif

struct RecapAnalysis: Equatable {
    let count: Int
    let mode: String
    let duration: String
    let comparison: String

    init(record: Session, history: [Session], format: (TimeInterval) -> String) {
        let previous = history.filter { $0.mode == record.mode && $0.id != record.id && $0.date < record.date }
        count = previous.count + 1
        mode = record.mode.rawValue.lowercased()
        duration = format(record.saved)
        guard !previous.isEmpty else {
            comparison = "was your first recorded session in this mode."
            return
        }
        let mean = previous.reduce(0) { $0 + $1.saved } / Double(previous.count)
        // Use the same whole seconds as the displayed clocks, even across minute boundaries.
        let difference = Int(record.saved) - Int(mean)
        if difference == 0 {
            comparison = "matched your previous average."
        } else {
            let direction = difference > 0 ? "longer" : "shorter"
            comparison = "was \(format(Double(abs(difference)))) \(direction) than your previous average of \(format(mean))."
        }
    }

    var facts: String {
        count == 1 ? "This is your first recorded \(mode) session." : "Your session " + comparison
    }

    private static func onDevice(_ input: String) async throws -> String? {
        #if (os(iOS) || os(macOS)) && canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            let model = SystemLanguageModel.default
            guard model.availability == .available else { return nil }
            let instructions = """
            Combine the two facts into one short English sentence addressed to the user as “you”. Keep the mode name, all mm:ss times in order and the comparison as written. Return just the sentence without adding advice or health claims.
            """
            let session = LanguageModelSession(model: model, instructions: instructions)
            return try await session.respond(to: input, options: GenerationOptions(temperature: 0)).content
        }
        #endif
        return nil
    }

    func summary(using respond: (String) async throws -> String? = Self.onDevice) async -> String? {
        let input = "Your \(mode) session lasted \(duration). It \(comparison)"
        guard !Task.isCancelled, let raw = try? await respond(input), !Task.isCancelled else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 200, text.wholeMatch(of: #/[A-Za-z][A-Za-z0-9 ,:]*\.?/#) != nil else { return nil }

        // The model may join the facts, but it must preserve the times and comparison.
        func timing(_ value: String) -> [Substring] {
            value.lowercased().matches(of: #/[0-9:]+|\b(?:longer|shorter|average)\b/#).map(\.output)
        }
        func words(_ value: String) -> Set<Substring> {
            Set(value.lowercased().matches(of: #/[a-z]+/#).map(\.output))
        }
        let allowed = words(input + " a an the and as at for with in which you completed lasting marking making")
        let output = words(text)
        guard text.lowercased().contains(mode), timing(text) == timing(input),
              !output.isDisjoint(with: ["first", "matched", "longer", "shorter"]),
              output.isSubset(of: allowed) else { return nil }
        return text
    }
}

#if os(iOS) || os(watchOS)
import SwiftUI

struct Recap: View {
    let record: Session
    let history: [Session]
    let done: () -> Void
    @State private var generated: (analysis: RecapAnalysis, text: String)?

    var body: some View {
        let analysis = RecapAnalysis(record: record, history: history, format: clock)
        let summary = generated?.analysis == analysis ? generated?.text : nil
        Section("Session complete") {
            Label(record.mode.rawValue, systemImage: record.mode.icon).foregroundStyle(record.mode.color)
            Label(clock(record.saved), systemImage: "timer").font(.title2.monospacedDigit())
            Label("Session \(analysis.count) in this mode", systemImage: "chart.bar.fill")
            if let intervals = record.intervals { SessionPulse(intervals: intervals) }
            if !record.temperature.isEmpty { Label(record.temperature, systemImage: "thermometer.medium") }
            ForEach(record.splits.indices, id: \.self) { i in
                let start = i == 0 ? 0 : record.splits[i-1]
                Label(clock(record.splits[i]-start), systemImage: i.isMultiple(of: 2) ? "flame.fill" : "snowflake")
            }
        }
        Section(summary == nil ? "Session analysis · Calculated" : "AI summary · On device") {
            Text(summary ?? analysis.facts)
                .task(id: analysis) {
                    guard summary == nil, let text = await analysis.summary(), !Task.isCancelled else { return }
                    generated = (analysis, text)
                }
            Button("Return to main menu", action: done)
        }
    }
}
#endif

#if os(iOS)
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import UIKit

struct WorkoutComposer: View {
    private let item: Session
    private let publish: (String, String, Data?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var caption = ""
    @State private var visibility = "followers"
    @State private var selection: PhotosPickerItem?
    @State private var photo: Data?
    @State private var photoFailed = false
    @State private var published = false

    init(item: Session, publish: @escaping (String, String, Data?) -> Void) {
        self.item = item
        self.publish = publish
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: item.mode.icon)
                            .font(.title2)
                            .foregroundStyle(item.mode.color)
                            .frame(width: 50, height: 50)
                            .background(item.mode.color.opacity(0.14), in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.mode.rawValue).font(.headline)
                            Label(clock(item.saved), systemImage: "timer")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)

                    TextField("How did it feel?", text: $caption, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityLabel("Caption")

                    photoControls
                } header: {
                    Text("Post preview")
                }

                Section {
                    Picker("Audience", selection: $visibility) {
                        Text("Followers").tag("followers")
                        Text("Public").tag("public")
                    }
                    .pickerStyle(.segmented)
                    Label("This post stays on this device. Both audiences are simulated. No one else can see it.",
                          systemImage: "iphone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("Audience · Local preview")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("New workout post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Publish") {
                        guard !published, selection == nil else { return }
                        published = true
                        publish(caption.trimmingCharacters(in: .whitespacesAndNewlines), visibility, photo)
                        dismiss()
                    }
                    .disabled(selection != nil || published)
                }
            }
            .task(id: selection) {
                guard let selected = selection else { return }
                photoFailed = false
                let data = await Self.preparePhoto(selected)
                guard !Task.isCancelled, selected == selection else { return }
                if let data {
                    photo = data
                } else {
                    photoFailed = true
                }
                selection = nil
            }
        }
    }

    @ViewBuilder private var photoControls: some View {
        if let photo, let image = UIImage(data: photo) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Attached photo")
        }
        if selection != nil {
            HStack {
                ProgressView("Preparing photo…")
                Spacer()
                Button("Cancel") { selection = nil }
                    .buttonStyle(.borderless)
            }
        } else {
            PhotosPicker(selection: $selection, matching: .images) {
                Label(photo == nil ? "Add photo" : "Change photo", systemImage: "photo")
            }
            if photo != nil {
                Button("Remove photo", systemImage: "trash", role: .destructive) {
                    photo = nil
                    photoFailed = false
                }
            }
            if photoFailed {
                Label("Couldn’t load that photo. Try another image.", systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private nonisolated static func preparePhoto(_ selected: PhotosPickerItem) async -> Data? {
        guard let data = try? await selected.loadTransferable(type: Data.self),
              !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        // Encode the oriented pixels without copying the original photo's location metadata.
        let output = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
#endif
