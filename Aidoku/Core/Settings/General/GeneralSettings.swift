//
//  GeneralSettings.swift
//  Aidoku
//
//  Created by skitty on 8/29/26.
//

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

struct GeneralSettings: Sendable {
    var keys: [any SettingsDefault] {
        [
            incognitoMode,
            icloudSync
        ]
    }

    let incognitoMode = SettingsKey<Bool>("General.incognitoMode", default: false)
    let icloudSync = SettingsKey<Bool>("General.icloudSync", default: false)
}
