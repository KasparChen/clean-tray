//
//  AppDelegate.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/24/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import AppKit
import HotKey
import ApplicationServices

@NSApplicationMain

@MainActor class AppDelegate: NSObject, NSApplicationDelegate{
    
    private var permissionWindow: TrayPermissionWindow?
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
            alert.messageText = L10n.tr("app.conflict.title")
            alert.informativeText = L10n.tr("app.conflict.body")
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        // Explicit setup only. Do not create the tray or start prefetch while
        // the user is handling the two independent system permissions.
        if CommandLine.arguments.dropFirst().contains("--request-screen-recording") {
            guard TrayItems.sessionActive else { NSApp.terminate(nil); return }
            let setup = TrayPermissionWindow()
            permissionWindow = setup
            setup.present()
            return
        }
        detectLTRLang()
        registerDefaultValues()
        _ = statusBarController
        setupAutoStartApp()
        setupHotKey()
        openPreferencesIfNeeded()
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let setup = permissionWindow {
            setup.showWindow()
        } else {
            Util.showPrefWindow()
        }
        return false
    }

    func openPreferencesIfNeeded() {
        if Preferences.isShowPreference || CommandLine.arguments.dropFirst().contains("--show-tray-settings") {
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

/// A setup-only launch has no automatic retry, no Settings URL and no capture.
@MainActor private final class TrayPermissionWindow: NSObject, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 202),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private var askedForScreen = false
    private let accessibility = NSButton()
    private let screen = NSTextField(labelWithString: "")

    func showWindow() { window.bringToFront() }

    func present() {
        window.title = L10n.tr("app.perm.window.title")
        window.isReleasedWhenClosed = false
        window.delegate = self
        screen.frame = NSRect(x: 22, y: 156, width: 356, height: 22)
        screen.stringValue = L10n.tr("app.perm.screen.prompt")
        accessibility.title = L10n.tr("app.perm.ax.request")
        accessibility.bezelStyle = .rounded
        accessibility.target = self
        accessibility.action = #selector(requestAccessibility)
        accessibility.frame = NSRect(x: 239, y: 107, width: 148, height: 32)
        let label = NSTextField(labelWithString: L10n.tr("app.perm.ax.label"))
        label.frame = NSRect(x: 22, y: 110, width: 216, height: 22)
        let note = NSTextField(wrappingLabelWithString: L10n.tr("app.perm.note"))
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.frame = NSRect(x: 22, y: 45, width: 356, height: 54)
        let quit = NSButton(title: L10n.tr("app.perm.quit"), target: window, action: #selector(NSWindow.performClose(_:)))
        quit.frame = NSRect(x: 297, y: 9, width: 88, height: 32)
        for view in [screen, label, accessibility, note, quit] as [NSView] { window.contentView?.addSubview(view) }
        window.center()
        window.bringToFront()
        if AXIsProcessTrusted() { markTrusted() }
        guard !askedForScreen, TrayItems.sessionActive else { return }
        askedForScreen = true
        if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() {
            screen.stringValue = L10n.tr("app.perm.screen.granted")
        } else {
            screen.stringValue = L10n.tr("app.perm.screen.requested")
        }
    }

    @objc private func requestAccessibility() {
        if TrayAccessibility.request() { markTrusted() }
    }

    private func markTrusted() {
        accessibility.title = L10n.tr("app.perm.ax.granted")
        accessibility.isEnabled = false
    }

    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}
