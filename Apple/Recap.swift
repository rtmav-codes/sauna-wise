import Foundation

struct RecapAnalysis: Hashable {
    let count: Int
    let mode: String
    let duration: String
    let seconds: Int
    let averageSeconds: Int?
    let comparison: String

    init(record: Session, history: [Session], format: (TimeInterval) -> String) {
        let previous = history.filter { $0.mode == record.mode && $0.id != record.id && $0.date < record.date }
        count = previous.count + 1
        mode = record.mode.rawValue.lowercased()
        duration = format(record.saved)
        seconds = Int(record.saved)
        guard !previous.isEmpty else {
            averageSeconds = nil
            comparison = "was your first recorded session in this mode."
            return
        }
        let mean = previous.reduce(0) { $0 + $1.saved } / Double(previous.count)
        averageSeconds = Int(mean)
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
}

#if os(iOS) || os(macOS)
struct SummarySection: Equatable {
    let heading: String?
    let text: String

    // Preserve line breaks within each section and keep unheaded paragraphs.
    static func parse(_ response: String) -> [Self] {
        response.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "\n", maxSplits: 1)
            guard let first = lines.first else { return nil }
            if lines.count == 2, first.count <= 64 {
                return Self(heading: String(first), text: String(lines[1]))
            }
            return Self(heading: nil, text: block)
        }
    }
}
#endif

#if os(iOS) || os(watchOS)
import SwiftUI

struct Recap: View {
    let record: Session
    let history: [Session]
    let done: () -> Void
    #if os(iOS)
    @EnvironmentObject private var recaps: RecapResults
    #endif

    var body: some View {
        let analysis = RecapAnalysis(record: record, history: history, format: clock)
        #if os(iOS)
        Section {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    SWModeBadge(mode: record.mode)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.mode.rawValue).font(.title3.bold())
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 32) { metrics }
                    VStack(alignment: .leading, spacing: 12) { metrics }
                }
                Divider()
                Text("Session \(analysis.count) in this mode")
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .swCard()
            .swCardRow()
        } header: {
            Text("Session complete").swEyebrow()
        }
        let snapshot = recaps.snapshot(for: record.id)
        Section {
            if let snapshot {
                RecapPulseView(pulse: snapshot.pulse)
                    .privacySensitive()
            } else {
                ProgressView("Loading heart rate…").tint(Color.swHeat)
            }
        } header: {
            Text("Heart rate").swEyebrow()
        }
        .listRowBackground(Color.swSurface)
        SummaryPanel(analysis: analysis, snapshot: snapshot) { recaps.retry += 1 }
        if !record.splits.isEmpty {
            Section("Stages") {
                ForEach(record.splits.indices, id: \.self) { index in
                    let start = index == 0 ? 0 : record.splits[index - 1]
                    let mode: Mode = index.isMultiple(of: 2) ? .sauna : .ice
                    LabeledContent {
                        Text(clock(record.splits[index] - start))
                            .font(.headline.monospacedDigit()).foregroundStyle(.primary)
                    } label: {
                        Label("\(index + 1) · \(mode.rawValue)", systemImage: mode.icon)
                            .foregroundStyle(mode.color)
                    }
                }
            }
            .listRowBackground(Color.swSurface)
        }
        Section {
            Button("Return to main menu", action: done)
                .buttonStyle(SWPrimaryButtonStyle())
                .swCardRow()
        }
        #else
        Section("Session complete") {
            WatchSessionSummary(record: record, isHistory: false)
                .watchRow()
            #if !TIMER_ONLY
            if let intervals = record.intervals {
                VStack(alignment: .leading, spacing: 8) {
                    SessionPulse(intervals: intervals)
                }
                .buttonStyle(WatchPillStyle(fill: .watchRaised, ink: .watchHeat))
                .watchCard()
                .watchRow()
            }
            #endif
        }
        if !record.splits.isEmpty {
            Section("Stages") {
                VStack(spacing: 8) {
                    ForEach(record.splits.indices, id: \.self) { index in
                        let start = index == 0 ? 0 : record.splits[index - 1]
                        let mode: Mode = index.isMultiple(of: 2) ? .sauna : .ice
                        if index != 0 { Divider() }
                        HStack(spacing: 4) {
                            Label(mode.rawValue, systemImage: mode.icon)
                                .foregroundStyle(mode.watchAccent)
                            Spacer(minLength: 0)
                            Text(clock(record.splits[index] - start))
                                .font(.headline.monospacedDigit())
                                .layoutPriority(1)
                        }
                        .font(.caption.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .accessibilityElement(children: .combine)
                    }
                }
                .watchCard()
                .watchRow()
            }
        }
        Section("Session analysis · Calculated") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Session \(analysis.count) in this mode")
                    .font(.footnote.bold().monospacedDigit())
                Text(analysis.facts)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .watchCard()
            .watchRow()
        }
        Button("Return to main menu", action: done)
            .buttonStyle(WatchPillStyle(fill: record.mode.watchAccent))
            .watchRow()
        #endif
    }

    #if os(iOS)
    @ViewBuilder private var metrics: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Duration").swEyebrow()
            Text(clock(record.saved))
                .font(.largeTitle.bold().monospacedDigit())
                .foregroundStyle(record.mode.color)
        }
        if !record.temperature.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Temperature").swEyebrow()
                Text(record.temperature).font(.largeTitle.bold().monospacedDigit())
            }
        }
    }
    #endif
}
#endif

#if os(watchOS)
struct WatchSessionSummary: View {
    let record: Session
    var isHistory = true

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Label(record.mode.rawValue, systemImage: record.mode.icon)
                    .font(.footnote.bold())
                    .foregroundStyle(record.mode.watchAccent)
                if isHistory {
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { metrics }
                VStack(alignment: .leading, spacing: 3) { metrics }
            }
            Text(record.date.formatted())
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
            if isHistory && !record.splits.isEmpty {
                Text(record.splits.count == 1 ? "1 stage" : "\(record.splits.count) stages")
                    .font(.caption2.bold().monospacedDigit())
            }
        }
        .multilineTextAlignment(.leading)
        .watchCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var metrics: some View {
        Text(clock(record.saved))
            .font(isHistory ? .title2.bold() : .largeTitle.bold())
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .foregroundStyle(.white)
        if !record.temperature.isEmpty {
            Label(record.temperature, systemImage: "thermometer.medium")
                .font(.footnote.bold().monospacedDigit())
                .foregroundStyle(record.mode.watchAccent)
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
            List {
                Section {
                    HStack(spacing: 12) {
                        SWModeBadge(mode: item.mode)
                        LabeledContent {
                            Text(clock(item.saved))
                                .font(.title2.bold().monospacedDigit())
                                .foregroundStyle(item.mode.color)
                        } label: {
                            Text(item.mode.rawValue).font(.headline)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)

                    TextField("How did it feel?", text: $caption, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityLabel("Caption")

                    photoControls
                } header: {
                    Text("Post preview").swEyebrow()
                }
                .listRowBackground(Color.swSurface)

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
                    Text("Audience · Local preview").swEyebrow()
                }
                .listRowBackground(Color.swSurface)
            }
            .swList()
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
                    .fontWeight(.semibold)
                    .tint(Color.swHeat)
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
