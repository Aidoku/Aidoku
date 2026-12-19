//
//  MangaBeeSettingsView.swift
//  Aidoku
//
//  MangaBee's settings page. It holds what the tab bar used to: library, history,
//  downloads and browse, plus what the feed shows. Everything Aidoku already
//  offers is one row further down.
//

import SwiftUI

struct MangaBeeSettingsView: View {
    @ObservedObject var options = MangaBeeOptions.shared
    @ObservedObject var themeObserver: ThemeObserver = .shared
    @EnvironmentObject var path: NavigationCoordinator

    var theme: AidokuTheme { themeObserver.theme }
    var accent: Color { Color(uiColor: theme.accent) }

    var body: some View {
        List {
            Section {
                navRow("books.vertical.fill", NSLocalizedString("Library", comment: "")) {
                    path.push(LibraryViewController())
                }
                navRow("clock.fill", NSLocalizedString("History", comment: "")) {
                    path.push(HistoryView())
                }
                navRow("arrow.down.circle.fill", NSLocalizedString("Downloads", comment: "")) {
                    path.push(DownloadsView())
                }
                navRow("square.grid.2x2.fill", NSLocalizedString("Browse sources", comment: "")) {
                    path.push(BrowseViewController())
                }
            } header: {
                Text(NSLocalizedString("Go to", comment: ""))
            }

            Section {
                Toggle(isOn: $options.showTrending) {
                    row("flame.fill", NSLocalizedString("Popular new titles", comment: ""))
                }
                Toggle(isOn: $options.showLatest) {
                    row("clock.arrow.circlepath", NSLocalizedString("Latest updates", comment: ""))
                }
                Toggle(isOn: $options.showNewTitles) {
                    row("sparkles", NSLocalizedString("Recommended for you", comment: ""))
                }
                Toggle(isOn: $options.showContinueReading) {
                    row("book.fill", NSLocalizedString("Continue reading", comment: ""))
                }
                Toggle(isOn: $options.showChapterList) {
                    row("list.bullet", NSLocalizedString("New chapters list", comment: ""))
                }
            } header: {
                Text(NSLocalizedString("Home feed", comment: ""))
            } footer: {
                Text(NSLocalizedString(
                    "Turn off a row to keep the feed short. The rows come from your installed sources, MangaDex and MangaFire first.",
                    comment: ""
                ))
            }

            Section {
                Toggle(isOn: $options.compactCovers) {
                    row("rectangle.compress.vertical", NSLocalizedString("Compact covers", comment: ""))
                }
            } header: {
                Text(NSLocalizedString("Covers", comment: ""))
            } footer: {
                Text(NSLocalizedString("Compact covers fit more titles on a row.", comment: ""))
            }

            Section {
                navRow("gearshape.fill", NSLocalizedString("All settings", comment: "")) {
                    path.push(SettingsView())
                }
            } footer: {
                Text(NSLocalizedString(
                    "Reading, appearance, sources, downloads, backups and tracking live in the app's settings.",
                    comment: ""
                ))
            }

            Section {
                HStack(spacing: 10) {
                    row("info.circle.fill", NSLocalizedString("Version", comment: ""))
                    Spacer(minLength: 8)
                    Text(version)
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            } header: {
                Text(NSLocalizedString("About", comment: ""))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(NSLocalizedString("Aidoku", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .tint(accent)
    }

    var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }

    func row(_ icon: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: 20)
            Text(title)
                .foregroundColor(.primary)
        }
    }

    func navRow(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(accent)
                    .frame(width: 20)
                Text(title)
                    .foregroundColor(.primary)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.secondary.opacity(0.7))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
