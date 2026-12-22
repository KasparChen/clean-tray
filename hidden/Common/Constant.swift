//
//  Constant.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/30/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import Foundation
import Combine

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case en

    var id: String { rawValue }
}

final class L10n: ObservableObject {
    static let shared = L10n()
    static let languageChangedNotification = Notification.Name("languageChanged")
    private static let storageKey = "tray.language"
    private static let missingSentinel = "__CLEAN_TRAY_MISSING_KEY__"

    private let lock = NSLock()
    private var cachedBundle: Bundle?
    private var fallbackEnglishBundle: Bundle?

    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.storageKey)
            rebuildCache(for: language)
            NotificationCenter.default.post(name: Self.languageChangedNotification, object: nil)
        }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.storageKey)
        let initial = AppLanguage(rawValue: saved ?? "") ?? .system
        self.language = initial
        rebuildCache(for: initial)
    }

    private func rebuildCache(for selection: AppLanguage) {
        let primaryCode: String
        switch selection {
        case .system:
            primaryCode = Self.resolveSystemLocalizationCode()
        case .zhHans:
            primaryCode = "zh-Hans"
        case .en:
            primaryCode = "en"
        }

        let primary = Self.bundle(for: primaryCode) ?? Bundle.main
        let enBundle = Self.bundle(for: "en")
        lock.lock()
        cachedBundle = primary
        fallbackEnglishBundle = enBundle
        lock.unlock()
    }

    private static func resolveSystemLocalizationCode() -> String {
        if let first = Locale.preferredLanguages.first {
            if first.hasPrefix("zh-Hans") || first.hasPrefix("zh-CN") || first == "zh" {
                return "zh-Hans"
            }
            if first.hasPrefix("en") {
                return "en"
            }
        }
        if let preferred = Bundle.main.preferredLocalizations.first {
            if preferred.hasPrefix("zh-Hans") || preferred == "zh" || preferred.hasPrefix("zh-CN") {
                return "zh-Hans"
            }
        }
        return "en"
    }

    private static func bundle(for code: String) -> Bundle? {
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }

    func string(_ key: String, fallback: String? = nil) -> String {
        lock.lock()
        let primary = cachedBundle
        let enBundle = fallbackEnglishBundle
        lock.unlock()

        if let primary = primary {
            let value = primary.localizedString(forKey: key, value: Self.missingSentinel, table: nil)
            if value != Self.missingSentinel {
                return value
            }
        }
        if let enBundle = enBundle {
            let value = enBundle.localizedString(forKey: key, value: Self.missingSentinel, table: nil)
            if value != Self.missingSentinel {
                return value
            }
        }
        return fallback ?? key
    }

    static func tr(_ key: String, fallback: String? = nil) -> String {
        shared.string(key, fallback: fallback)
    }

    static func format(_ key: String, fallback: String? = nil, _ args: CVarArg...) -> String {
        let template = tr(key, fallback: fallback)
        return String(format: template, arguments: args)
    }
}

enum Constant {
    static let appName = "Clean Tray"
    static let launcherAppId = "io.github.KasparChen.CleanTray.launcher"
    
    static var isUsingLTRLanguage = false
}
