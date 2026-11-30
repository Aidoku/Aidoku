//
//  YearInReviewRecapImage.swift
//  Aidoku
//
//  Created by skitty on 11/29/26.
//

import Nuke
import SwiftUI

struct YearInReviewRecapImage: Identifiable {
    let id: Int
    let image: UIImage

    @MainActor
    static func generate(summary: YearInReviewSummary, timeZone: TimeZone = .current) async throws -> [Self] {
        let template = YearInReviewRecapTemplate(timeZone: timeZone)

        // load cover image of first most read series with a valid one
        var topSeries: (series: YearInReviewSummary.Series, cover: UIImage)?
        for series in summary.mostReadSeries.prefix(5) {
            if let image = try await loadCover(for: series) {
                topSeries = (series: series, cover: image)
                break
            }
        }
        try Task.checkCancellation()
        let stats = Self(id: 0, image: template.render(content: template.stats(summary, series: topSeries?.series, cover: topSeries?.cover)))

        // load cover images for most read series of each month
        var monthlyCovers: [Int: UIImage] = [:]
        for month in Month.allCases where month != .december {
            if let series = summary.monthlyMostReadSeries[month.rawValue] {
                monthlyCovers[month.rawValue] = try await loadCover(for: series)
            }
        }
        try Task.checkCancellation()
        let monthly = Self(id: 1, image: template.render(content: template.monthlyChart(summary.monthlyMinutesRead, covers: monthlyCovers)))

        // load cover images for most active day series
        var covers: [YearInReviewRecapCover] = []
        let seriesByReadingTime = summary.mostActiveDay.series.sorted { $0.minutesRead > $1.minutesRead }
        for series in seriesByReadingTime {
            try Task.checkCancellation()
            guard covers.count < 8 else { break }
            guard let image = try await loadCover(for: series) else { continue }
            covers.append(YearInReviewRecapCover(image: image, minutesRead: series.minutesRead))
        }
        try Task.checkCancellation()
        let activeDay = Self(id: 2, image: template.render(content: template.activeDay(summary.mostActiveDay, covers: covers)))

        return [stats, monthly, activeDay]
    }

    @concurrent
    static func generatePNGData(summary: YearInReviewSummary, timeZone: TimeZone) async throws -> [Data] {
        let images = try await generate(summary: summary, timeZone: timeZone)
        return try images.map { recap in
            try Task.checkCancellation()
            guard let data = recap.image.pngData() else { throw GenerationError.imageEncodingFailed }
            return data
        }
    }

    @MainActor
    private static func loadCover(for series: YearInReviewSummary.Series) async throws -> UIImage? {
        guard let url = series.coverUrl else { return nil }

        let localURL = url.toAidokuFileUrl() ?? url
        let request: ImageRequest
        if !localURL.isFileURL, let source = await SourceManager.shared.source(for: series.id.sourceKey) {
            request = ImageRequest(
                urlRequest: await source.getModifiedImageRequest(url: url, context: nil),
                processors: source.features.processesCovers ? [CoverInterceptorProcessor(source: source)] : [],
                userInfo: [.processesKey: source.features.processesCovers]
            )
        } else {
            request = ImageRequest(url: localURL)
        }
        do {
            let image = try await ImagePipeline.shared.image(for: request)
            try Task.checkCancellation()
            return image.size.width > 0 && image.size.height > 0 ? image : nil
        } catch {
            try Task.checkCancellation()
            LogManager.logger.info("YearInReview recap cover load failed for \(series.id): \(error)")
            return nil
        }
    }

    enum GenerationError: Error {
        case imageEncodingFailed
    }
}

private struct YearInReviewRecapCover {
    let image: UIImage
    let minutesRead: Int
}

@MainActor
private struct YearInReviewRecapTemplate {
    let timeZone: TimeZone

    private var monthNames: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        return calendar.shortMonthSymbols
    }

    private let size = CGSize(width: 600, height: 900)
    private let margin: CGFloat = 44
    private var contentWidth: CGFloat { size.width - margin * 2 }
    private let background = UIColor(white: 0.1, alpha: 1)
    private let secondary = UIColor(white: 0.7, alpha: 1)

    private let accent = (UIColor(named: "AccentColor") ?? .systemPink)
        .resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))

    func render(content: UIView) -> UIImage {
        let canvas = UIView(frame: CGRect(origin: .zero, size: size))
        canvas.backgroundColor = background
        canvas.overrideUserInterfaceStyle = .dark

        let layout = stack([content, UIView(), footer()], spacing: 0)
        layout.setCustomSpacing(28, after: content)
        layout.translatesAutoresizingMaskIntoConstraints = false
        canvas.addSubview(layout)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: canvas.leadingAnchor, constant: margin),
            layout.trailingAnchor.constraint(equalTo: canvas.trailingAnchor, constant: -margin),
            layout.topAnchor.constraint(equalTo: canvas.topAnchor, constant: margin),
            layout.bottomAnchor.constraint(equalTo: canvas.bottomAnchor, constant: -36)
        ])
        content.setContentHuggingPriority(.required, for: .vertical)
        content.setContentCompressionResistancePriority(.required, for: .vertical)
        canvas.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            canvas.layer.render(in: context.cgContext)
        }
    }
}

extension YearInReviewRecapTemplate {
    private func footer() -> UIView {
        let logo = UIImageView(image: UIImage(named: "AidokuLogo"))
        logo.layer.cornerRadius = 7
        logo.clipsToBounds = true
        NSLayoutConstraint.activate([
            logo.widthAnchor.constraint(equalToConstant: 32),
            logo.heightAnchor.constraint(equalToConstant: 32)
        ])
        let brand = stack([logo, label("aidoku.app", size: 20, weight: .semibold)], axis: .horizontal, spacing: 10)
        brand.alignment = .center
        let year = label(
            String(format: NSLocalizedString("YEAR_IN_REVIEW_%@"), String(YearInReviewConfiguration.year)),
            size: 20,
            weight: .semibold,
            color: secondary
        )
        let layout = stack([brand, UIView(), year], axis: .horizontal, spacing: 0)
        layout.alignment = .center
        return layout
    }

    private func stack(_ views: [UIView], axis: NSLayoutConstraint.Axis = .vertical, spacing: CGFloat) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = axis
        stack.spacing = spacing
        return stack
    }

    private func label(_ text: String, size: CGFloat, weight: UIFont.Weight = .medium, color: UIColor = .white) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.4
        label.setContentHuggingPriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }
}

// MARK: Stats Image
extension YearInReviewRecapTemplate {
    func stats(_ summary: YearInReviewSummary, series: YearInReviewSummary.Series?, cover: UIImage?) -> UIView {
        let layout = stack([
            label(NSLocalizedString("MY_YEAR_IN_REVIEW"), size: 38, weight: .bold)
        ], spacing: 52)
        if let series = series ?? summary.mostReadSeries.first {
            let isTopSeries = series.id == summary.mostReadSeries.first?.id
            let title = label(series.title, size: 38, weight: .bold)
            title.numberOfLines = 4
            title.adjustsFontSizeToFitWidth = false
            title.lineBreakMode = .byTruncatingTail
            title.preferredMaxLayoutWidth = cover != nil ? contentWidth - 200 - 42 : contentWidth
            let minutesRead = series.minutesRead == 1
                ? NSLocalizedString("1_MINUTE_READ")
                : String(format: NSLocalizedString("%@_MINUTES_READ"), series.minutesRead.formatted())
            let details = stack([
                label(NSLocalizedString(isTopSeries ? "TOP_SERIES" : "HIGHLIGHTED_SERIES"), size: 24),
                title,
                label(minutesRead, size: 28, color: secondary)
            ], spacing: 16)
            if let cover {
                let row = stack([topSeriesCover(cover), details], axis: .horizontal, spacing: 42)
                row.alignment = .center
                layout.addArrangedSubview(row)
            } else {
                layout.addArrangedSubview(details)
            }
        }

        let daysFormatter = DateComponentsFormatter()
        daysFormatter.allowedUnits = [.day]
        daysFormatter.unitsStyle = .full
        daysFormatter.zeroFormattingBehavior = []

        let statistics = stack([
            stat(
                value: summary.minutesRead.formatted(),
                caption: NSLocalizedString(summary.minutesRead == 1 ? "MINUTE_READ" : "MINUTES_READ")
            ),
            stat(
                value: summary.chaptersRead.formatted(),
                caption: NSLocalizedString(summary.chaptersRead == 1 ? "CHAPTER_READ" : "CHAPTERS_READ")
            ),
            stat(
                value: daysFormatter.string(from: DateComponents(day: summary.longestStreak)) ?? summary.longestStreak.formatted(),
                caption: NSLocalizedString("LONGEST_STREAK")
            )
        ], spacing: 20)

        if !summary.mostReadSeries.isEmpty {
            let listWidth = contentWidth * 0.58
            let rows = summary.mostReadSeries.prefix(5).enumerated().map { index, series in
                let rank = label(String(format: "%d.", index + 1), size: 22, weight: .bold, color: accent)
                rank.widthAnchor.constraint(equalToConstant: 38).isActive = true
                let title = label(series.title, size: 20)
                title.numberOfLines = 1
                title.adjustsFontSizeToFitWidth = false
                title.lineBreakMode = .byTruncatingTail
                title.preferredMaxLayoutWidth = listWidth - 38
                let row = stack([rank, title], axis: .horizontal, spacing: 0)
                row.alignment = .center
                row.heightAnchor.constraint(equalToConstant: 46).isActive = true
                return row
            }
            let list = stack([
                label(NSLocalizedString("MOST_READ_SERIES"), size: 24, weight: .semibold),
                stack(rows, spacing: 0)
            ], spacing: 8)
            list.widthAnchor.constraint(equalToConstant: listWidth).isActive = true
            let row = stack([statistics, list], axis: .horizontal, spacing: 32)
            row.alignment = .top

            layout.addArrangedSubview(row)
        } else {
            layout.addArrangedSubview(statistics)
        }
        return layout
    }

    private func topSeriesCover(_ image: UIImage) -> UIView {
        let container = UIView()
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.25
        container.layer.shadowRadius = 18
        container.layer.shadowOffset = CGSize(width: 0, height: 5)
        let cover = UIImageView(image: image)
        cover.contentMode = .scaleAspectFill
        cover.layer.cornerRadius = 10
        cover.clipsToBounds = true
        cover.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(cover)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 200),
            container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: 3/2),
            cover.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            cover.topAnchor.constraint(equalTo: container.topAnchor),
            cover.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    private func stat(value: String, caption: String) -> UIView {
        stack([
            label(value, size: 44, weight: .bold, color: accent),
            label(caption, size: 20)
        ], spacing: 2)
    }
}

// MARK: Monthly Reading Image
extension YearInReviewRecapTemplate {
    func monthlyChart(_ data: MonthData, covers: [Int: UIImage]) -> UIView {
        let months = Month.allCases.filter { $0 != .december }
        let maximum = max(1, months.map { data.value(for: $0) }.max() ?? 0)
        let names = monthNames
        let plotHeight: CGFloat = 280
        let maximumBarHeight = plotHeight - 28
        let cornerRadius: CGFloat = 4
        let columns = months.map { month in
            let minutes = max(0, data.value(for: month))
            let plot = UIView()
            plot.heightAnchor.constraint(equalToConstant: plotHeight).isActive = true
            let bar = UIView()
            bar.backgroundColor = minutes > 0 ? accent : .clear
            bar.layer.cornerRadius = cornerRadius
            let proportionalHeight = maximumBarHeight * CGFloat(minutes) / CGFloat(maximum)
            let barHeight = minutes > 0 ? max(cornerRadius * 2, proportionalHeight) : 0
            bar.translatesAutoresizingMaskIntoConstraints = false
            plot.addSubview(bar)

            let usesHours = minutes >= 60
            let duration = Measurement(
                value: Double(usesHours ? minutes / 60 : minutes),
                unit: usesHours ? UnitDuration.hours : .minutes
            )
            let time = label(duration.formatted(.measurement(width: .narrow, usage: .asProvided)), size: 13, weight: .semibold)
            time.textAlignment = .center
            time.translatesAutoresizingMaskIntoConstraints = false
            plot.addSubview(time)
            NSLayoutConstraint.activate([
                bar.bottomAnchor.constraint(equalTo: plot.bottomAnchor),
                bar.centerXAnchor.constraint(equalTo: plot.centerXAnchor),
                bar.widthAnchor.constraint(equalTo: plot.widthAnchor, multiplier: 0.65),
                bar.heightAnchor.constraint(equalToConstant: barHeight),
                time.leadingAnchor.constraint(equalTo: plot.leadingAnchor),
                time.trailingAnchor.constraint(equalTo: plot.trailingAnchor),
                time.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: minutes > 0 ? -8 : 0)
            ])

            let name = label(names[month.rawValue - 1], size: 15, color: secondary)
            name.textAlignment = .center
            return stack([plot, name], spacing: 10)
        }
        let chart = stack(columns, axis: .horizontal, spacing: 6)
        chart.distribution = .fillEqually
        return stack([
            label(NSLocalizedString("MONTHLY_READING_TIME"), size: 36, weight: .bold),
            chart,
            monthlyCoverGrid(months, covers: covers)
        ], spacing: 32)
    }

    private func monthlyCoverGrid(_ months: [Month], covers: [Int: UIImage]) -> UIView {
        let columns = 6
        let spacing: CGFloat = 12
        let coverWidth = (contentWidth - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let names = monthNames
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let placeholder = UIImage(named: "MangaPlaceholder", in: nil, compatibleWith: darkTraits).map { image in
            // force into dark mode so that it doesn't switch when rendering later
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                darkTraits.performAsCurrent {
                    image.draw(at: .zero)
                }
            }
        }
        let rows = stride(from: 0, to: months.count, by: columns).map { start in
            let cells: [UIView] = months[start..<min(start + columns, months.count)].map { month in
                let thumbnail = UIImageView(image: covers[month.rawValue] ?? placeholder)
                thumbnail.contentMode = .scaleAspectFill
                thumbnail.layer.cornerRadius = 6
                thumbnail.clipsToBounds = true
                thumbnail.heightAnchor.constraint(equalTo: thumbnail.widthAnchor, multiplier: 1.4).isActive = true
                let name = label(names[month.rawValue - 1], size: 15, color: secondary)
                name.textAlignment = .center
                let cell = stack([thumbnail, name], spacing: 6)
                cell.widthAnchor.constraint(equalToConstant: coverWidth).isActive = true
                return cell
            }
            let row = stack(cells, axis: .horizontal, spacing: spacing)
            row.distribution = .fillEqually
            row.alignment = .top
            return row
        }
        let grid = stack(rows, spacing: 16)
        grid.alignment = .center
        return grid
    }
}

// MARK: Most Active Day Image
extension YearInReviewRecapTemplate {
    func activeDay(_ day: YearInReviewSummary.Day, covers: [YearInReviewRecapCover]) -> UIView {
        let coverSize = CGSize(width: contentWidth, height: 460)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: coverSize, format: format).image { _ in
            drawCoverCluster(covers, in: CGRect(origin: .zero, size: coverSize))
        }
        let collage = UIImageView(image: image)
        collage.contentMode = .scaleAspectFit
        collage.heightAnchor.constraint(equalToConstant: coverSize.height).isActive = true

        let details = stack([
            label(NSLocalizedString("MOST_ACTIVE_DAY"), size: 24, weight: .semibold, color: secondary),
            label(day.date.formatted(Date.FormatStyle(timeZone: timeZone).month(.wide).day()), size: 58, weight: .bold)
        ], spacing: 4)
        let readingTime = stack([
            label(day.minutesRead.formatted(), size: 60, weight: .bold, color: accent),
            label(NSLocalizedString(day.minutesRead == 1 ? "MINUTE_READ" : "MINUTES_READ"), size: 24)
        ], spacing: 0)
        let chaptersRead = stack([
            label(day.chaptersRead.formatted(), size: 60, weight: .bold, color: accent),
            label(NSLocalizedString(day.chaptersRead == 1 ? "CHAPTER_READ" : "CHAPTERS_READ"), size: 24)
        ], spacing: 0)
        let activity = stack([readingTime, chaptersRead], axis: .horizontal, spacing: 32)
        activity.alignment = .top
        activity.distribution = .fillEqually
        let layout = stack([collage, details, activity], spacing: 20)
        layout.setCustomSpacing(44, after: collage)
        return layout
    }

    private func drawCoverCluster(_ covers: [YearInReviewRecapCover], in bounds: CGRect) {
        guard !covers.isEmpty, let context = UIGraphicsGetCurrentContext() else { return }

        let heroWidth: CGFloat = 210
        let surroundingWidth: CGFloat = 168
        let coverHeightToWidth: CGFloat = 1.4
        let minimumCoverScale: CGFloat = 0.65
        let readingTimeExponent: CGFloat = 0.25
        let clusterPadding: CGFloat = 16

        let fanHeroDrop: CGFloat = 24
        let fanPairHeroShift: CGFloat = 50
        let fanSideCenter = CGPoint(x: 112, y: -20)
        let fanTilt: CGFloat = 0.14
        let orbitRadius = CGSize(width: 164, height: 132)
        let orbitTilt: CGFloat = 0.12

        let maximumMinutes = max(1, covers.map(\.minutesRead).max() ?? 0)
        let placements = covers.enumerated().map { index, cover in
            let isHero = index == 0
            let center: CGPoint
            let angle: CGFloat
            if covers.count == 1 {
                center = .zero
                angle = 0
            } else if covers.count <= 3 {
                if isHero {
                    center = CGPoint(x: covers.count == 2 ? fanPairHeroShift : 0, y: fanHeroDrop)
                    angle = 0
                } else {
                    let side: CGFloat = index == 1 ? -1 : 1
                    center = CGPoint(x: side * fanSideCenter.x, y: fanSideCenter.y)
                    angle = side * fanTilt
                }
            } else if isHero {
                center = .zero
                angle = 0
            } else {
                let position = -CGFloat.pi / 2 + CGFloat(index - 1) * 2 * .pi / CGFloat(covers.count - 1)
                center = CGPoint(x: cos(position) * orbitRadius.width, y: sin(position) * orbitRadius.height)
                angle = index.isMultiple(of: 2) ? orbitTilt : -orbitTilt
            }
            let readingTimeShare = CGFloat(max(0, cover.minutesRead)) / CGFloat(maximumMinutes)
            let weight = pow(readingTimeShare, readingTimeExponent)
            let scale = minimumCoverScale + (1 - minimumCoverScale) * weight
            let width = (isHero ? heroWidth : surroundingWidth) * scale
            let height = width * coverHeightToWidth
            let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
            let extent = rect.applying(CGAffineTransform(rotationAngle: angle)).offsetBy(dx: center.x, dy: center.y)
            return (center: center, angle: angle, rect: rect, extent: extent)
        }
        let extent = placements.reduce(CGRect.null) { $0.union($1.extent) }
            .insetBy(dx: -clusterPadding, dy: -clusterPadding)
        let scale = min(bounds.width / extent.width, bounds.height / extent.height)

        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -extent.midX, y: -extent.midY)
        for index in covers.indices.reversed() {
            let placement = placements[index]
            context.saveGState()
            context.translateBy(x: placement.center.x, y: placement.center.y)
            context.rotate(by: placement.angle)
            drawClusterCover(covers[index].image, in: placement.rect, context: context)
            context.restoreGState()
        }
        context.restoreGState()
    }

    private func drawClusterCover(_ image: UIImage, in rect: CGRect, context: CGContext) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 8)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 5), blur: 18, color: UIColor.black.withAlphaComponent(0.25).cgColor)
        UIColor.black.setFill()
        path.fill()
        context.restoreGState()

        context.saveGState()
        path.addClip()
        let scale = max(rect.width / image.size.width, rect.height / image.size.height)
        let imageSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(
            origin: CGPoint(x: rect.midX - imageSize.width / 2, y: rect.midY - imageSize.height / 2),
            size: imageSize
        ))
        context.restoreGState()
    }
}

#if DEBUG
private struct YearInReviewImagePreview: View {
    @State private var image1: UIImage?
    @State private var image2: UIImage?
    @State private var image3: UIImage?
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let image1, let image2, let image3 {
                HStack {
                    Image(uiImage: image1)
                        .resizable()
                        .scaledToFit()
                    Image(uiImage: image2)
                        .resizable()
                        .scaledToFit()
                    Image(uiImage: image3)
                        .resizable()
                        .scaledToFit()
                }
            } else if let errorMessage {
                Text(verbatim: errorMessage)
            } else {
                ProgressView()
            }
        }
        .task {
            guard image1 == nil else { return }
            do {
                let images = try await YearInReviewRecapImage.generate(summary: .demo)
                for image in images {
                    switch image.id {
                        case 0: image1 = image.image
                        case 1: image2 = image.image
                        case 2: image3 = image.image
                        default: continue
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}

#Preview("Year in Review Share Images") {
    YearInReviewImagePreview()
}
#endif
