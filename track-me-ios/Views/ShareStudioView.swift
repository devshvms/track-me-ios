import SwiftUI
import PhotosUI
import Photos
import ImageIO

/// The visible preview is the same bitmap handed to the system share sheet.
struct ShareStudioView: View {
    let ride: Ride
    @ObservedObject private var units = UnitSettings.shared
    @State private var choices = ShareCardChoices()
    @State private var facts: ShareCardFacts?
    @State private var image: CGImage?
    @State private var renderedContent: ShareCardContent?
    @State private var isSaving = false
    @State private var photo: CGImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var arrangement = StickerArrangement()
    @State private var stickerBoxes: [StickerKind: CGRect] = [:]
    @State private var sharePayload: ShareSheetPayload?
    @State private var sharedContent: ShareCardContent?
    @State private var showError = false
    @State private var stickersEnabled = FeatureFlagsManager.shared.isEnabled(.rxPhotoStickers)
    @State private var routeTooShort = false
    /// The postcard's basemap for one route and size; `backdrop` nil means it couldn't be captured
    /// (offline) and the card keeps its plain ground. Save and Share wait while a capture runs.
    @State private var basemap: (key: BasemapKey, backdrop: CardBackdrop?)?
    @State private var basemapTask: Task<Void, Never>?
    @State private var basemapPending = false
    @State private var pendingKey: BasemapKey?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Template", selection: $choices.composition) {
                    Text("Route postcard").tag(ShareCardComposition.postcard)
                    Text("Training receipt").tag(ShareCardComposition.receipt)
                    if stickersEnabled { Text("Photo stickers").tag(ShareCardComposition.photoStickers) }
                }
                .pickerStyle(.segmented)

                Picker("Size", selection: $choices.size) {
                    Text("1:1").tag(ShareCardSize.square)
                    Text("9:16").tag(ShareCardSize.story)
                }
                .pickerStyle(.segmented)
                // A route too short to trim is never shown: the toggle reads off, and says why (TASK-431).
                Toggle("Show route", isOn: facts?.route == nil ? .constant(false) : $choices.showRoute)
                    .disabled(facts?.route == nil)
                if routeTooShort {
                    Text(LocalizationHelper.localized("Route hidden: too short to trim"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if choices.composition == .photoStickers {
                    PhotosPicker(selection: $photoItem, matching: .images) { Text("Choose photo") }
                    if photo != nil {
                        Picker("Sticker theme", selection: $arrangement.override) {
                            Text("Automatic").tag(nil as StickerTreatment?)
                            Text("Light").tag(StickerTreatment.light as StickerTreatment?)
                            Text("Dark").tag(StickerTreatment.dark as StickerTreatment?)
                        }
                        .pickerStyle(.segmented)
                        Button("Reset positions") {
                            arrangement.placements.removeAll()
                        }
                    }
                }

                if let image {
                    let aspect = CGFloat(image.width) / CGFloat(image.height)
                    GeometryReader { proxy in
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .accessibilityLabel(Text("Export Preview"))
                            .overlay {
                                if choices.composition == .photoStickers {
                                    dragTargets(width: proxy.size.width)
                                }
                            }
                    }
                    .aspectRatio(aspect, contentMode: .fit)
                }

                if let facts {
                    DisclosureGroup("Edit details") {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("Show date", isOn: $choices.showDate)
                            if facts.placeStart != nil || facts.placeFinish != nil {
                                Picker("Place", selection: $choices.place) {
                                    Text("Off").tag(PlaceReference.off)
                                    Text("Start and finish").tag(PlaceReference.startAndFinish)
                                    Text("Finish only").tag(PlaceReference.finishOnly)
                                }
                            }
                            if !facts.badges.isEmpty {
                                Toggle("Show badge", isOn: $choices.showBadge)
                                if choices.showBadge {
                                    Picker("Badge", selection: $choices.badgeKey) {
                                        Text("Automatic").tag(nil as String?)
                                        ForEach(facts.badges, id: \.key) { badge in
                                            Text(badge.headline).tag(Optional(badge.key))
                                        }
                                    }
                                }
                            }
                            ForEach(ShareCardField.allCases, id: \.self) { field in
                                if let figure = facts.figures[field] {
                                    Toggle(figure.label, isOn: fieldBinding(field, supported: Set(facts.figures.keys)))
                                        .disabled(!choices.canAdd(field, supported: Set(facts.figures.keys)))
                                }
                            }
                        }
                        .padding(.top, 12)
                    }
                }

                HStack {
                    Button("Save Image", systemImage: "arrow.down.to.line") {
                        Task { await save() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(image == nil || isSaving || basemapPending)
                    Button("Share", systemImage: "square.and.arrow.up", action: share)
                        .buttonStyle(.borderedProminent)
                        .disabled(image == nil || basemapPending)
                }
            }
            .padding()
        }
        .task(id: units.unit) { rebuildFacts() }
        .task(id: photoItem) { await loadPhoto() }
        .onChange(of: choices.composition) { _, _ in
            if let facts { choices.fitFields(supported: Set(facts.figures.keys)) }
        }
        .onChange(of: choices) { _, _ in render() }
        .onChange(of: arrangement) { _, _ in render() }
        .onReceive(NotificationCenter.default.publisher(for: FeatureFlagsManager.didChangeNotification)) { _ in
            stickersEnabled = FeatureFlagsManager.shared.isEnabled(.rxPhotoStickers)
            if !stickersEnabled && choices.composition == .photoStickers { choices.composition = .postcard }
        }
        .sheet(item: $sharePayload) { payload in
            ShareSheet(activityItems: payload.activityItems, onActivityCompletion: { activity, completed, _ in
                guard completed, let content = sharedContent else { return }
                if activity == .saveToCameraRoll {
                    TelemetryManager.shared.trackExportSavedToGallery(kind: "image", success: true, card: content)
                } else {
                    TelemetryManager.shared.trackExportShared(kind: "image", card: content)
                }
            })
        }
        .alert("Couldn't create the image. Try again.", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        }
    }

    private func fieldBinding(_ field: ShareCardField, supported: Set<ShareCardField>) -> Binding<Bool> {
        Binding {
            choices.fields.contains(field)
        } set: { enabled in
            choices.setField(field, on: enabled, supported: supported)
        }
    }

    @ViewBuilder
    private func dragTargets(width: CGFloat) -> some View {
        let scale = width / ShareCardRenderer.designWidth
        ForEach(StickerKind.allCases, id: \.self) { kind in
            if let box = stickerBoxes[kind], scale > 0 {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: box.width * scale, height: box.height * scale)
                    .position(x: box.midX * scale, y: box.midY * scale)
                    .gesture(DragGesture().onEnded { drag in
                        var placement = arrangement.placements[kind] ?? StickerPlacement(center: CGPoint(x: box.midX, y: box.midY))
                        placement.center.x = box.midX + drag.translation.width / scale
                        placement.center.y = box.midY + drag.translation.height / scale
                        arrangement.placements[kind] = placement
                    })
            }
        }
    }

    private func rebuildFacts() {
        let flags = FeatureFlagsManager.shared
        let awards = EarnedAwards.shown(
            for: ride, points: ExportTemplateBuilder.sortedPoints(ride),
            achievements: flags.isEnabled(.rxAchievements), fastestSplits: flags.isEnabled(.rxFastestSplits)
        )
        let date = DateFormatter()
        date.locale = Locale(identifier: LocalizationHelper.selectedLanguageCode)
        date.setLocalizedDateFormatFromTemplate("EEEdMMM")
        facts = ShareCardFactsBuilder.build(ride: ride, awards: awards, unit: units.unit) { date.string(from: $0) }
        routeTooShort = ExportPreviewView.renderResult(ExportTemplateBuilder.sortedPoints(ride), privacyTrim: true).hiddenTooShortToTrim
        render()
    }

    private func loadPhoto() async {
        guard let item = photoItem else { return }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1920
                  ] as CFDictionary) else {
                if !Task.isCancelled { showError = true }
                return
            }
            guard !Task.isCancelled, item == photoItem else { return }
            photo = decoded
            arrangement = StickerArrangement()
            render()
        } catch {
            if !Task.isCancelled { showError = true }
        }
    }

    private func render() {
        guard let facts else { return }
        let content = ShareCardContent(facts: facts, choices: choices)
        let note = LocalizationHelper.localized("%@ (your note)")
        stickerBoxes = [:]
        switch content.composition {
        case .postcard:
            image = ShareCardRenderer.renderPostcard(content, backdrop: postcardBackdrop(for: content), conditionNote: note)
        case .receipt:
            image = ShareCardRenderer.renderReceipt(content, conditionNote: note)?.image
        case .photoStickers:
            let rendered = photo.flatMap {
                ShareCardRenderer.renderStickers(content, photo: $0, arrangement: arrangement)
            }
            image = rendered?.image
            stickerBoxes = rendered?.boxes ?? [:]
        }
        renderedContent = image == nil ? nil : content
    }

    /// The cached basemap for this route and size, or nil (plain ground) while one is captured; the
    /// capture re-renders when it lands, if the card still shows the same route.
    private func postcardBackdrop(for content: ShareCardContent) -> CardBackdrop? {
        guard let route = content.route else {
            basemapTask?.cancel()
            pendingKey = nil
            basemapPending = false
            return nil
        }
        let key = BasemapKey(route: route, size: content.size)
        if let basemap, basemap.key == key {
            basemapPending = false
            return basemap.backdrop
        }
        if pendingKey != key {
            basemapTask?.cancel()
            pendingKey = key
            basemapPending = true
            basemapTask = Task {
                let backdrop = await ShareCardBackdrop.capture(content: content)
                guard !Task.isCancelled else { return }
                basemap = (key, backdrop)
                basemapPending = false
                render()
            }
        }
        return nil
    }

    private func currentExport() -> (UIImage, ShareCardContent)? {
        guard !basemapPending, let image, let facts, let content = renderedContent,
              content == ShareCardContent(facts: facts, choices: choices) else { return nil }
        return (UIImage(cgImage: image), content)
    }

    private func save() async {
        guard !isSaving, let (image, content) = currentExport() else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            TelemetryManager.shared.trackExportSavedToGallery(kind: "image", success: true, card: content)
            ToastManager.shared.show(message: LocalizationHelper.localized("Image saved"), style: .success)
        } catch {
            TelemetryManager.shared.trackExportSavedToGallery(kind: "image", success: false, card: content)
            showError = true
        }
    }

    private func share() {
        guard let (image, content) = currentExport() else { return }
        sharedContent = content
        TelemetryManager.shared.trackExportShareSheetOpened(kind: "image")
        sharePayload = ShareSheetPayload(activityItems: [image, content.link], artifactKind: "image")
    }
}

/// A basemap belongs to one trimmed route at one card size.
private struct BasemapKey: Equatable {
    let route: ShareCardRoute
    let size: ShareCardSize
}
