//
//  YearInReviewSharePage.swift
//  Aidoku
//
//  Created by skitty on 11/23/26.
//

import LinkPresentation
import SwiftUI

struct YearInReviewSharePage: View {
    let summary: YearInReviewSummary

    @State private var images: [YearInReviewRecapImage] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var selection = 0
    @State private var shareError: String?
    @EnvironmentObject private var path: NavigationCoordinator

    var body: some View {
        VStack(alignment: .center, spacing: 24) {
            Text(NSLocalizedString("SHARE_YOUR_RECAP"))
                .font(.largeTitle.bold())

            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .overlay {
                    GeometryReader { geometry in
                        YearInReviewRecapCarousel(
                            images: images,
                            imageSize: CGSize(width: geometry.size.height * 2 / 3, height: geometry.size.height),
                            onSelectionChanged: { selection = $0 }
                        )
                    }
                }
                .overlay {
                    if isLoading {
                        ProgressView()
                    } else if let loadError {
                        Text(verbatim: loadError)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else if images.isEmpty {
                        Text(NSLocalizedString("SHARE_IMAGES_UNAVAILABLE"))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }

            Button {
                showShareSheet()
            } label: {
                Label(NSLocalizedString("SHARE"), systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 5)
                    .onEnded { _ in
                        showShareSheet(sharingJSON: true)
                    }
            )
            .foregroundStyle(.white)
            .padding(.horizontal, 40)
            .frame(maxWidth: 560)
            .disabled(images.isEmpty)
        }
        .alert(NSLocalizedString("YEAR_IN_REVIEW_SHARE_ERROR"), item: $shareError) { _ in
            Button(NSLocalizedString("OK"), role: .cancel) {}
        } message: { error in
            Text(verbatim: error)
        }
        .task(id: summary.shareImagePaths) {
            guard images.isEmpty else { return }
            isLoading = true
            loadError = nil
            images = []
            do {
                let data = try await YearInReviewManager.shared.loadShareImageData(for: summary)
                images = try data.enumerated().map { index, data in
                    guard let image = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
                    return YearInReviewRecapImage(id: index, image: image)
                }
                selection = images.first?.id ?? 0
            } catch {
                loadError = error.localizedDescription
                LogManager.logger.error("YearInReview recap image loading failed: \(error)")
            }
            isLoading = false
        }
    }

    private func showShareSheet(sharingJSON: Bool = false) {
        guard
            shareError == nil,
            let presenter = path.rootViewController,
            presenter.presentedViewController == nil,
            let sourceView = presenter.view,
            sourceView.window != nil
        else {
            return
        }
        let item: Any
        let jsonURL = sharingJSON ? FileManager.default.temporaryDirectory
            .appendingPathComponent("aidoku-year-in-review-\(UUID().uuidString).json") : nil
        if let jsonURL {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(summary).write(to: jsonURL, options: .atomic)
                item = jsonURL
            } catch {
                shareError = error.localizedDescription
                return
            }
        } else {
            guard let recap = images.first(where: { $0.id == selection }) else { return }
            item = RecapImageShareItem(image: recap.image)
        }
        let controller = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        if let jsonURL {
            controller.completionWithItemsHandler = { _, _, _, _ in
                try? FileManager.default.removeItem(at: jsonURL)
            }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = CGRect(x: sourceView.bounds.midX, y: sourceView.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        path.present(controller)
    }
}

private final class RecapImageShareItem: NSObject, UIActivityItemSource {
    let image: UIImage

    init(image: UIImage) {
        self.image = image
        super.init()
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        image
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        image
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = String(format: NSLocalizedString("YEAR_IN_REVIEW_%@"), String(YearInReviewConfiguration.year))
        metadata.originalURL = URL(fileURLWithPath: NSLocalizedString("AIDOKU")) // set subtitle (same as apple books app)
        metadata.imageProvider = NSItemProvider(object: image)
        return metadata
    }
}
