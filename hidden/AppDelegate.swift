//
//  AppDelegate.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/24/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import AppKit
import HotKey

@NSApplicationMain

@MainActor class AppDelegate: NSObject, NSApplicationDelegate{
    
    lazy var statusBarController = StatusBarController()
    
    var hotKey: HotKey? {
        didSet {
            guard let hotKey = hotKey else { return }
            
            hotKey.keyDownHandler = { [weak self] in
                self?.statusBarController.togglePanel()
            }
        }
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        if ["com.dwarvesv.minimalbar"].contains(where: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }) {
            let alert = NSAlert()
            alert.messageText = "请先退出 Hidden Bar 或 Hidden Bar Panel"
            alert.informativeText = "两套分隔线会互相干扰。退出旧版后，再打开 Clean Tray。"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        detectLTRLang()
        registerDefaultValues()
        _ = statusBarController
        setupAutoStartApp()
        setupHotKey()
        openPreferencesIfNeeded()
    }
    
    func openPreferencesIfNeeded() {
        if Preferences.isShowPreference {
            Util.showPrefWindow()
        }
    }
    
    func setupAutoStartApp() {
        Util.setUpAutoStart(isAutoStart: Preferences.isAutoStart)
    }
    
    func registerDefaultValues() {
         // Aim just to the right of the camera enclosure on first run. Cmd-drag overrides these offsets.
         let start = min(532, Int((NSScreen.main?.frame.width ?? 1400) * 0.362))
         let shortcut = GlobalKeybindPreferences(function: false, control: true, command: false, shift: false,
            option: true, capsLock: false, carbonFlags: NSEvent.ModifierFlags([.control, .option]).carbonFlags,
            characters: " ", keyCode: 49)
         UserDefaults.standard.register(defaults: [
            UserDefaults.Key.globalKey: (try? JSONEncoder().encode(shortcut)) ?? Data(),
            "NSStatusItem Preferred Position hiddenbar_expandcollapse": start,
            "NSStatusItem Preferred Position hiddenbar_separate": start + 32,
            UserDefaults.Key.isAutoStart: false,
            UserDefaults.Key.isShowPreference: false,
            UserDefaults.Key.isAutoHide: true,
            UserDefaults.Key.numberOfSecondForAutoHide: 10.0,
            UserDefaults.Key.areSeparatorsHidden: false,
            UserDefaults.Key.alwaysHiddenSectionEnabled: false
         ])
    }
    
    func setupHotKey() {
        guard let globalKey = Preferences.globalKey else {return}
        hotKey = nil
        hotKey = HotKey(keyCombo: KeyCombo(carbonKeyCode: globalKey.keyCode, carbonModifiers: globalKey.carbonFlags))
    }
    
    func detectLTRLang() {
        // Languages like Arabic uses right to left (RTL) writing direction,
        // so some behavier of the app needs to be changed in these cases
        
        Constant.isUsingLTRLanguage = (NSApplication.shared.userInterfaceLayoutDirection == .leftToRight)
    }
   
}
