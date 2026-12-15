//
//  StatusBarController.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/30/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import AppKit

class StatusBarController {
    
    //MARK: - Variables
    private var timer:Timer? = nil
    
    //MARK: - BarItems
        
    private let btnExpandCollapse = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let btnSeparate = NSStatusBar.system.statusItem(withLength: 1)
    private var btnAlwaysHidden:NSStatusItem? = nil
    
    private var btnHiddenLength: CGFloat = 20
    private var btnHiddenCollapseLength: CGFloat = 2000
    
    private let btnAlwaysHiddenLength: CGFloat = 20
    private var btnAlwaysHiddenEnableExpandCollapseLength: CGFloat = Preferences.alwaysHiddenSectionEnabled ? 2000 : 0
    
    private let imgIconLine = NSImage(named:NSImage.Name("ic_line"))
    
    private var isCollapsed: Bool {
        return self.btnSeparate.length == self.btnHiddenCollapseLength
    }
    
    private var isBtnSeparateValidPosition: Bool {
        guard
            let btnExpandCollapseX = self.btnExpandCollapse.button?.getOrigin?.x,
            let btnSeparateX = self.btnSeparate.button?.getOrigin?.x
            else {return false}
        
        if Constant.isUsingLTRLanguage {
            return btnExpandCollapseX >= btnSeparateX
        } else {
            return btnExpandCollapseX <= btnSeparateX
        }
    }
    
    private var isBtnAlwaysHiddenValidPosition: Bool {
        if !Preferences.alwaysHiddenSectionEnabled { return true }
        
        guard
            let btnSeparateX = self.btnSeparate.button?.getOrigin?.x,
            let btnAlwaysHiddenX = self.btnAlwaysHidden?.button?.getOrigin?.x
            else {return false}
        
        if Constant.isUsingLTRLanguage {
            return btnSeparateX >= btnAlwaysHiddenX
        } else {
            return btnSeparateX <= btnAlwaysHiddenX
        }
    }
    
    private lazy var panel: TrayPanel = {
        let panel = TrayPanel()
        panel.onSelect = { [weak self] in self?.select($0) }
        panel.onToggleBar = { [weak self] in self?.toggleInline() }
        panel.onClose = { [weak self] in
            self?.updateArrow()
            self?.autoCollapseIfNeeded()
        }
        return panel
    }()
    private var pins = [String: NSStatusItem]()
    private var pinnedItems = [String: TrayItem]()
    private var pinTask: Task<Void, Never>?
    private var pinTimer: Timer?

    // An off-screen item may be under the camera after expansion. Pin its real status glyph
    // without moving a different application or creating a second native copy of its menu.
    func syncPins() {
        pinTimer?.invalidate()
        pinTask?.cancel()
        let wanted = TrayLayout.shared.mirrors
        for id in Array(pins.keys) where !wanted.contains(id) { removePin(id) }
        guard !wanted.isEmpty else { return }
        refreshPins()
        pinTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshPins() }
    }

    private func removePin(_ id: String) {
        if let item = pins.removeValue(forKey: id) { NSStatusBar.system.removeStatusItem(item) }
        pinnedItems[id] = nil
    }

    private func refreshPins() {
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            for id in Array(pins.keys) { removePin(id) }
            return
        }
        guard let frames = geometry, !relocating, !revealing else { return }
        let ltr = Constant.isUsingLTRLanguage
        let wanted = TrayLayout.shared.mirrors
        pinTask?.cancel()
        pinTask = Task.detached(priority: .utility) { [weak self] in
            let all = TrayItems.read(separator: frames.0, permanent: frames.1, ltr: ltr)
            let entries = await TrayItems.capture(all.filter { wanted.contains($0.id) && $0.hidden && !$0.permanent })
            await MainActor.run { [weak self] in
                guard let self = self, !Task.isCancelled, !self.relocating, !self.revealing else { return }
                for id in Array(self.pins.keys) where !entries.contains(where: { $0.id == id }) { self.removePin(id) }
                for item in entries {
                    guard let icon = item.icon else { continue }
                    let status = self.pins[item.id] ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                    if self.pins[item.id] == nil {
                        let name = "pin." + item.id
                        let position = "NSStatusItem Preferred Position " + name
                        UserDefaults.standard.register(defaults: [position: 230 + self.pins.count * 30])
                        status.autosaveName = name
                        self.pins[item.id] = status
                    }
                    self.pinnedItems[item.id] = item
                    status.button?.target = self
                    status.button?.action = #selector(self.pinPressed(_:))
                    status.button?.imageScaling = .scaleProportionallyDown
                    if let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        let height = min(44, image.height)
                        let rect = CGRect(x: 0, y: (image.height - height) / 2, width: image.width, height: height)
                        if let center = image.cropping(to: rect) {
                            status.button?.image = NSImage(cgImage: center, size: NSSize(width: CGFloat(center.width) / 2,
                                                                                      height: CGFloat(height) / 2))
                        }
                    }
                    status.button?.toolTip = item.name
                    status.button?.setAccessibilityLabel(item.name)
                }
            }
        }
    }

    @objc private func pinPressed(_ sender: NSStatusBarButton) {
        guard let id = pins.first(where: { $0.value.button === sender })?.key,
              let item = pinnedItems[id], !relocating else { return }
        panel.dismiss()
        finishReveal()
        select(item)
    }

    private var relocating = false
    var geometry: (CGRect, CGRect?)? {
        guard let frame = btnSeparate.button?.window?.frame else { return nil }
        return (frame, btnAlwaysHidden?.button?.window?.frame)
    }

    @MainActor func relocate(_ item: TrayItem, pinned: Bool) async -> Bool {
        guard !relocating else { return false }
        panel.dismiss()
        finishReveal()
        timer?.invalidate()
        relocating = true
        let restore = isCollapsed
        let arrowLength = btnExpandCollapse.length
        // Temporarily free enough space for a source next to the camera housing.
        btnExpandCollapse.length = 0
        btnSeparate.length = 4
        defer {
            btnExpandCollapse.length = arrowLength
            btnSeparate.length = btnHiddenLength
            relocating = false
            if restore { collapseMenuBar() } else { autoCollapseIfNeeded() }
        }
        try? await Task.sleep(nanoseconds: 240_000_000)
        return await TrayPlacement.move(item, divider: btnSeparate, pinned: pinned)
    }

    private var revealing = false
    private var selection: Task<Void, Never>?
    
    //MARK: - Methods
    init() {
        updateCollapsedLengths()
        setupUI()
        setupAlwayHideStatusBar()
        NotificationCenter.default.addObserver(self, selector: #selector(handleScreenParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: {
            if !self.panel.isOpening && !self.relocating { self.collapseMenuBar() }
            self.syncPins()
        })
        
        if Preferences.areSeparatorsHidden {hideSeparators()}
        autoCollapseIfNeeded()
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    @objc private func handleScreenParametersChanged() {
        panel.dismiss()
        finishReveal()
        let collapsed = isCollapsed
        updateCollapsedLengths()
        if collapsed { btnSeparate.length = btnHiddenCollapseLength }
        if Preferences.areSeparatorsHidden { hideSeparators() }
    }
    
    private func updateCollapsedLengths() {
        let screenWidth = NSScreen.main?.visibleFrame.width ?? 1728
        // Keep collapse length bounded to avoid pathological layout/memory behavior
        // on newer macOS versions while still fully hiding the trailing section.
        let boundedCollapseLength = max(500, min(screenWidth + 200, 4000))
        btnHiddenCollapseLength = boundedCollapseLength
        btnAlwaysHiddenEnableExpandCollapseLength = Preferences.alwaysHiddenSectionEnabled ? boundedCollapseLength : 0
    }
    
    private func setupUI() {
        if let button = btnSeparate.button {
            button.image = self.imgIconLine
        }
        NotificationCenter.default.addObserver(self, selector: #selector(updateAutoHide), name: .prefsChanged, object: nil)
        let menu = self.getContextMenu()
        btnSeparate.menu = menu

        updateAutoCollapseMenuTitle()
        
        if let button = btnExpandCollapse.button {
            updateArrow()
            button.target = self
            
            button.action = #selector(self.btnExpandCollapsePressed(sender:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        
        btnExpandCollapse.autosaveName = "hiddenbar_expandcollapse";
        btnSeparate.autosaveName = "hiddenbar_separate";
    }
    
    @objc func btnExpandCollapsePressed(sender: NSStatusBarButton) {
        guard !relocating else { return }
        guard let event = NSApp.currentEvent else { togglePanel(); return }
        if event.type == .rightMouseUp {
            panel.dismiss()
            finishReveal()
            let menu = getContextMenu()
            menu.addItem(NSMenuItem.separator())
            let edit = menu.addItem(withTitle: "切换分隔线", action: #selector(showHideSeparatorsAndAlwayHideArea), keyEquivalent: "")
            edit.target = self
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 3), in: sender)
        } else if event.modifierFlags.contains(.option) {
            panel.dismiss()
            toggleInline()
        } else {
            togglePanel()
        }
    }

    private func updateArrow() {
        let symbol = panel.isOpening ? "chevron.up" : "chevron.down"
        btnExpandCollapse.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "菜单栏")
        btnExpandCollapse.button?.toolTip = "菜单栏 · ⌥ 点击切换横向展开 · 右键打开设置菜单"
    }

    func togglePanel() {
        guard !relocating else { return }
        if panel.isOpening { panel.dismiss(); return }
        finishReveal()
        showPanel()
    }

    private func showPanel(error: String? = nil) {
        guard let button = btnExpandCollapse.button, let separator = btnSeparate.button?.window?.frame else { return }
        timer?.invalidate()
        panel.show(from: button, separator: separator, permanent: btnAlwaysHidden?.button?.window?.frame, error: error)
        updateArrow()
    }

    private func select(_ item: TrayItem) {
        guard let screen = btnExpandCollapse.button?.window?.screen,
              let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        let bounds = CGDisplayBounds(display)
        let needsSpace = item.hidden && isCollapsed
        timer?.invalidate()
        if needsSpace {
            revealing = true
            btnSeparate.length = btnHiddenLength
        }
        selection = Task.detached(priority: .userInitiated) { [weak self] in
            let before = TrayItems.openWindows(of: item.pid, screen: bounds)
            let result = await TrayItems.press(item, screen: bounds, waitForLayout: needsSpace)
            var opened = false
            // Native menus can block AXPress. Observe the result without issuing a second click.
            if (needsSpace && result == .success) || result == .cannotComplete {
                for attempt in 0..<240 {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { return }
                    if !TrayItems.openWindows(of: item.pid, screen: bounds).isSubset(of: before) {
                        opened = true
                        if !needsSpace { break }
                    } else if opened || attempt >= 4 { break }
                }
            }
            let failed = result != .success && !opened
            await MainActor.run { [weak self] in
                guard let self = self, !Task.isCancelled else { return }
                self.finishReveal()
                if failed {
                    self.showPanel(error: "未能确认「\(item.caption)」已打开。可按住 ⌥ 点箭头展开菜单栏，再按住 ⌘ 拖动图标调整位置。")
                }
            }
        }
    }

    private func finishReveal() {
        selection?.cancel()
        selection = nil
        guard revealing else { autoCollapseIfNeeded(); return }
        revealing = false
        collapseMenuBar()
    }

    @objc func showHideSeparatorsAndAlwayHideArea() {
        Preferences.areSeparatorsHidden ? self.showSeparators() : self.hideSeparators()
        
        if self.isCollapsed {self.expandMenubar()}
    }
    
    private func showSeparators() {
        Preferences.areSeparatorsHidden = false
        
        if !self.isCollapsed {
            self.btnSeparate.length = self.btnHiddenLength
        }
        self.btnAlwaysHidden?.length = self.btnAlwaysHiddenLength
    }
    
    private func hideSeparators() {
        guard self.isBtnAlwaysHiddenValidPosition else {return}
        
        Preferences.areSeparatorsHidden = true
        
        if !self.isCollapsed {
            self.btnSeparate.length = self.btnHiddenLength
        }
        self.btnAlwaysHidden?.length = self.btnAlwaysHiddenEnableExpandCollapseLength
    }
    
    private func toggleInline() {
        finishReveal()
        isCollapsed ? expandMenubar() : collapseMenuBar()
    }

    private func collapseMenuBar() {
        guard self.isBtnSeparateValidPosition && !self.isCollapsed else {
            autoCollapseIfNeeded()
            return
        }
        
        btnSeparate.length = self.btnHiddenCollapseLength
        updateArrow()
        if Preferences.useFullStatusBarOnExpandEnabled {
            NSApp.setActivationPolicy(.accessory)
            NSApp.deactivate()
        }
    }
    private func expandMenubar() {
        guard self.isCollapsed else {return}
        btnSeparate.length = btnHiddenLength
        updateArrow()
        autoCollapseIfNeeded()
        
        if Preferences.useFullStatusBarOnExpandEnabled {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            
        }
    }
    
    private func autoCollapseIfNeeded() {
        guard !relocating && !panel.isOpening && Preferences.isAutoHide else {return}
        guard !isCollapsed else { return }
        
        startTimerToAutoHide()
    }
    
    private func startTimerToAutoHide() {
        timer?.invalidate()
        self.timer = Timer.scheduledTimer(withTimeInterval: Preferences.numberOfSecondForAutoHide, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                if Preferences.isAutoHide {
                    self?.collapseMenuBar()
                }
            }
        }
    }
    
    private func getContextMenu() -> NSMenu {
        let menu = NSMenu()
        
        let prefItem = NSMenuItem(title: "Preferences...".localized, action: #selector(openPreferenceViewControllerIfNeeded), keyEquivalent: "P")
        prefItem.target = self
        menu.addItem(prefItem)
        
        let toggleAutoHideItem = NSMenuItem(title: Preferences.isAutoHide ? "Disable Auto Collapse".localized : "Enable Auto Collapse".localized, action: #selector(toggleAutoHide), keyEquivalent: "t")
        toggleAutoHideItem.target = self
        toggleAutoHideItem.tag = 1
        menu.addItem(toggleAutoHideItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit".localized, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        
        return menu
    }
    
    private func updateAutoCollapseMenuTitle() {
        guard let toggleAutoHideItem = btnSeparate.menu?.item(withTag: 1) else { return }
        if Preferences.isAutoHide {
            toggleAutoHideItem.title = "Disable Auto Collapse".localized
        } else {
            toggleAutoHideItem.title = "Enable Auto Collapse".localized
        }
    }
    
    @objc func updateAutoHide() {
        updateAutoCollapseMenuTitle()
        autoCollapseIfNeeded()
    }
    
    @objc func openPreferenceViewControllerIfNeeded() {
        Util.showPrefWindow()
    }
    
    @objc func toggleAutoHide() {
        Preferences.isAutoHide.toggle()
    }
}


//MARK: - Alway hide feature
extension StatusBarController {
    private func setupAlwayHideStatusBar() {
        NotificationCenter.default.addObserver(self, selector: #selector(toggleStatusBarIfNeeded), name: .alwayHideToggle, object: nil)
        toggleStatusBarIfNeeded()
    }
    @objc private func toggleStatusBarIfNeeded() {
        updateCollapsedLengths()
        
        if Preferences.alwaysHiddenSectionEnabled {
            if let existing = self.btnAlwaysHidden {
                NSStatusBar.system.removeStatusItem(existing)
            }
            self.btnAlwaysHidden = NSStatusBar.system.statusItem(withLength: btnAlwaysHiddenLength)
            if let button = btnAlwaysHidden?.button {
                button.image = self.imgIconLine
                button.appearsDisabled = true
            }
            self.btnAlwaysHidden?.autosaveName = "hiddenbar_terminate"
            if Preferences.areSeparatorsHidden { hideSeparators() }
        } else {
            if let existing = self.btnAlwaysHidden {
                NSStatusBar.system.removeStatusItem(existing)
            }
            self.btnAlwaysHidden = nil
        }
    }
}
