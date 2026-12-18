//
//  MangaBeeMenuView+Rows.swift
//  Aidoku
//
//  The look of the menu panel.
//

import SwiftUI

extension MangaBeeMenuView {
    var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("Ai")
                        .font(.system(size: 26, weight: .black))
                        .kerning(-0.6)
                        .foregroundColor(.primary)
                    Text("doku")
                        .font(.system(size: 26, weight: .black))
                        .kerning(-0.6)
                        .foregroundColor(accent)
                }
                Text(NSLocalizedString("MangaDex and MangaFire, together", comment: ""))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.primary)
                    .frame(width: 32, height: 32)
                    .background(surface)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Color(uiColor: .quaternarySystemFill), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    func row(_ item: Item) -> some View {
        Button {
            onSelect(item.route)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: item.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(accent)
                    .frame(width: 40, height: 40)
                    .background(accent.opacity(0.13))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.primary)
                    Text(item.detail)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.secondary.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(uiColor: .quaternarySystemFill), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var footer: some View {
        Text("Aidoku \(version)")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
    }
}
