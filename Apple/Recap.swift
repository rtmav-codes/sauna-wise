import SwiftUI
#if os(iOS)
import FoundationModels
#endif

struct Recap: View {
    let record: Session
    let history: [Session]
    let done: () -> Void
    @State private var summary: String?

    var body: some View {
        let prior = history.filter { $0.mode == record.mode && $0.id != record.id }
        let mean = prior.reduce(0) { $0 + $1.saved } / Double(max(1, prior.count))
        let facts = prior.isEmpty ? "Your first recorded session in this mode." :
            "Compared with your previous average of " + clock(mean) + ", this session was " +
            (Int(mean) == Int(record.saved) ? "the same length." : clock(abs(record.saved - mean)) + (record.saved > mean ? " longer." : " shorter."))
        Section("Session complete") {
            Label(record.mode.rawValue, systemImage: record.mode.icon).foregroundStyle(record.mode.color)
            Label(clock(record.saved), systemImage: "timer").font(.title2.monospacedDigit())
            Label("\(prior.count + 1) sessions in this mode", systemImage: "chart.bar.fill")
            if let intervals = record.intervals { SessionPulse(intervals: intervals) }
            if !record.temperature.isEmpty { Label(record.temperature, systemImage: "thermometer.medium") }
            ForEach(record.splits.indices, id: \.self) { i in
                let start = i == 0 ? 0 : record.splits[i-1]
                Label(clock(record.splits[i]-start), systemImage: i.isMultiple(of: 2) ? "flame.fill" : "snowflake")
            }
        }
        Section(summary == nil ? "Session analysis · Calculated" : "AI summary · On device") {
            Text(summary ?? facts)
                .task {
                    #if os(iOS)
                    if #available(iOS 26.0, *), SystemLanguageModel.default.availability == .available {
                        let prompt = "Give a neutral one-sentence recap using only these facts. Times are minutes:seconds. No advice or medical claims. \(record.mode.rawValue) lasted \(clock(record.saved)). \(facts)"
                        summary = try? await LanguageModelSession().respond(to: prompt).content
                    }
                    #endif
                }
            Button("Return to main menu", action: done)
        }
    }
}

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
