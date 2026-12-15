//
//  StatusBarController.swift
//  vanillaClone
//
//  Created by Thanh Nguyen on 1/30/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import AppKit

@MainActor final class StatusBarController: NSObject {
    
    //MARK: - Variables
    private var timer:Timer? = nil
    
    //MARK: - BarItems
        
    private let btnExpandCollapse = NSStatusBar.system.statusItem(withLength: 16)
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
        panel.onClose = { [weak self] in
            self?.updateArrow()
            self?.autoCollapseIfNeeded()
        }
        return panel
    }()
    // Pins and the arrow share one status item. AppKit can no longer place each pin
    // at a different, historical NSStatusItem autosave position.
    private var pinButtons: [NSButton] = []
    private var displayed: [TrayItem] = []
    private var arrow = ArrowView()
    private var frameWork: DispatchWorkItem?
    private var renderedEdge: CGFloat?
    private var renderedSafeEdge: CGFloat?
    private var lowestEdge: CGFloat?
    private var pinCeiling: CGFloat = .greatestFiniteMagnitude
    private var verifyWork: DispatchWorkItem?
    private var needsPinSync = false

    private final class ArrowView: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private func safeEdges() -> (CGFloat, CGFloat)? {
        guard let window = btnExpandCollapse.button?.window,
              let screen = window.screen ?? NSScreen.main else { return nil }
        let ltr = Constant.isUsingLTRLanguage
        let area = ltr ? screen.auxiliaryTopRightArea : screen.auxiliaryTopLeftArea
        let safe = ltr ? (area?.minX ?? screen.frame.midX) : -(area?.maxX ?? screen.frame.midX)
        let actual = ltr ? window.frame.maxX : -window.frame.minX
        guard area != nil else { return (actual, safe) }
        // On notched screens Control Center can swap a 48pt indicator to the other
        // side of our item. Keep that space available even when the indicator goes away.
        // Never expand in response to a displacement caused by our own resize.
        let maximum = ltr ? screen.frame.maxX : -screen.frame.minX
        let expected = maximum - CGFloat(min(532, Int(screen.frame.width * 0.362))) + 20
        let cap = abs(expected - actual) < 60 ? expected - 48 : actual - 48
        if actual >= safe + 32 { lowestEdge = min(lowestEdge ?? actual, actual) }
        return (min(lowestEdge ?? actual, actual, cap), safe)
    }

    @objc private func positionChanged() {
        frameWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let (edge, safe) = self.safeEdges(),
                  self.renderedEdge != edge || self.renderedSafeEdge != safe else { return }
            self.syncPins()
        }
        frameWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    // A valid frame alone does not guarantee that WindowServer displayed the item.
    // Back off monotonically, so expanding and shrinking cannot chase each other.
    private func verifyVisibility() {
        verifyWork?.cancel()
        guard !displayed.isEmpty else { return }
        let check = DispatchWorkItem { [weak self] in
            guard let self = self, let window = self.btnExpandCollapse.button?.window,
                  !self.displayed.isEmpty, !self.relocating, !self.revealing, !self.arranging,
                  let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber))
                    as? [[String: Any]], info.first?[kCGWindowIsOnscreen as String] as? Bool != true else { return }
            self.pinCeiling = max(0, self.btnExpandCollapse.length - 16 - 16)
            self.syncPins()
        }
        verifyWork = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: check)
    }

    func syncPins() {
        guard !relocating, !revealing, !arranging else { needsPinSync = true; return }
        needsPinSync = false
        guard let button = btnExpandCollapse.button, let (edge, safe) = safeEdges() else { return }
        let layout = TrayLayout.shared
        let candidates = layout.sorted(TrayCatalog.shared.items.filter {
            $0.hidden && !$0.permanent && layout.mirrors.contains($0.id)
        })
        let budget = min(pinCeiling, TrayLayout.pinBudget(edge: edge, safeEdge: safe))
        let widths = candidates.map { min(max(24, budget), min(116, max(24, $0.width.rounded() - 10))) }
        let count = TrayLayout.fit(widths, budget: budget)
        renderedEdge = edge
        renderedSafeEdge = safe
        displayed = Array(candidates.prefix(count))
        let ids = Set(displayed.map(\.id))
        if layout.displayedPins != ids { layout.displayedPins = ids }
        let total = widths.prefix(count).reduce(0, +)
        if btnExpandCollapse.length != 16 + total { btnExpandCollapse.length = 16 + total }
        for old in pinButtons { old.removeFromSuperview() }
        pinButtons.removeAll()
        let ltr = Constant.isUsingLTRLanguage
        arrow.frame = NSRect(x: ltr ? total : 0, y: 0, width: 16, height: button.bounds.height)
        arrow.autoresizingMask = [.height]
        var x: CGFloat = ltr ? 0 : 16
        for (index, item) in displayed.enumerated() {
            let pin = NSButton(frame: NSRect(x: x, y: 0, width: widths[index], height: button.bounds.height))
            pin.autoresizingMask = [.height]
            pin.isBordered = false
            pin.focusRingType = .none
            pin.tag = index
            pin.target = self
            pin.action = #selector(pinPressed(_:))
            pin.title = ""
            if let image = item.icon, let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let h = min(44, bitmap.height)
                let w = min(bitmap.width, max(Int(widths[index] * 2), bitmap.width - 28))
                let rect = CGRect(x: (bitmap.width - w) / 2, y: (bitmap.height - h) / 2, width: w, height: h)
                if let cropped = bitmap.cropping(to: rect) {
                    pin.image = NSImage(cgImage: cropped, size: NSSize(width: CGFloat(w) / 2, height: CGFloat(h) / 2))
                    pin.imagePosition = .imageOnly
                    pin.imageScaling = .scaleProportionallyDown
                }
            } else {
                pin.title = widths[index] < 44 ? String(item.caption.prefix(2)) : item.caption
                pin.font = .systemFont(ofSize: 12)
            }
            pin.toolTip = item.name
            pin.setAccessibilityLabel(item.name)
            button.addSubview(pin)
            pinButtons.append(pin)
            x += widths[index]
        }
        verifyVisibility()
    }

    @objc private func pinPressed(_ sender: NSButton) {
        guard displayed.indices.contains(sender.tag), !relocating else { return }
        let item = displayed[sender.tag]
        panel.dismiss()
        finishReveal()
        select(item)
    }

    private func refreshMetadata() {
        guard let geometry = geometry, !relocating, !revealing, !panel.isOpening else { return }
        TrayCatalog.shared.refresh(geometry, scope: .metadata)
    }

    @objc private func applicationsChanged() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(refreshAfterLaunch), object: nil)
        perform(#selector(refreshAfterLaunch), with: nil, afterDelay: 1.5)
    }

    @objc private func refreshAfterLaunch() {
        if !TrayLayout.shared.mirrors.isEmpty { refreshMetadata() }
    }

    private var relocating = false
    var geometry: (CGRect, CGRect?)? {
        guard let frame = btnSeparate.button?.window?.frame else { return nil }
        return (frame, btnAlwaysHidden?.button?.window?.frame)
    }

    @MainActor func relocate(_ item: TrayItem, pinned: Bool) async -> Bool {
        guard !relocating && !arranging else { return false }
        panel.dismiss()
        finishReveal()
        timer?.invalidate()
        relocating = true
        let restore = isCollapsed
        btnSeparate.length = 4
        defer {
            btnSeparate.length = btnHiddenLength
            relocating = false
            if needsPinSync { syncPins() }
            if restore { collapseMenuBar() } else { autoCollapseIfNeeded() }
        }
        try? await Task.sleep(nanoseconds: 240_000_000)
        return await TrayPlacement.move(item, divider: btnSeparate, pinned: pinned)
    }

    private var revealing = false
    private var selection: Task<Void, Never>?
    
    //MARK: - Methods
    override init() {
        super.init()
        updateCollapsedLengths()
        setupUI()
        setupAlwayHideStatusBar()
        NotificationCenter.default.addObserver(self, selector: #selector(handleScreenParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        TrayCatalog.shared.updated = { [weak self] in
            self?.syncPins()
            self?.panel.redraw()
        }
        TrayLayout.shared.changed = { [weak self] in
            DispatchQueue.main.async { self?.syncPins() }
        }
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            notifications.addObserver(self, selector: #selector(applicationsChanged), name: name, object: nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, !self.relocating else { return }
            if !self.panel.isOpening { self.collapseMenuBar() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.refreshMetadata() }
        }
        if Preferences.areSeparatorsHidden {hideSeparators()}
        autoCollapseIfNeeded()
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    
    @objc private func handleScreenParametersChanged() {
        panel.dismiss()
        finishReveal()
        lowestEdge = nil
        pinCeiling = .greatestFiniteMagnitude
        let collapsed = isCollapsed
        updateCollapsedLengths()
        if collapsed { btnSeparate.length = btnHiddenCollapseLength }
        positionChanged()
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
            button.title = ""
            button.addSubview(arrow)
            button.setAccessibilityLabel("Clean Tray")
            if let window = button.window {
                for name in [NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(positionChanged), name: name, object: window)
                }
            }
            updateArrow()
            button.target = self
            
            button.action = #selector(self.btnExpandCollapsePressed(sender:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        
        btnExpandCollapse.autosaveName = "hiddenbar_expandcollapse";
        btnSeparate.autosaveName = "hiddenbar_separate"
        syncPins()
    }
    
    @objc func btnExpandCollapsePressed(sender: NSStatusBarButton) {
        guard !relocating else { return }
        guard let event = NSApp.currentEvent else { togglePanel(); return }
        if event.type == .rightMouseUp {
            if arranging { endArranging() }
            panel.dismiss()
            finishReveal()
            Util.showPrefWindow()
        } else if event.modifierFlags.contains(.option) {
            panel.dismiss()
            toggleInline()
        } else {
            togglePanel()
        }
    }

    private func updateArrow() {
        let symbol = panel.isOpening ? "chevron.up" : "chevron.down"
        arrow.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Clean Tray")
        btnExpandCollapse.button?.toolTip = "菜单栏 · ⌥ 点击切换横向展开 · 右键打开设置"
    }

    func togglePanel() {
        guard !relocating else { return }
        if arranging { endArranging(); return }
        if panel.isOpening { panel.dismiss(); return }
        finishReveal()
        showPanel()
    }

    private func showPanel(error: String? = nil) {
        guard let button = btnExpandCollapse.button, let frames = geometry else { return }
        timer?.invalidate()
        if (!AXIsProcessTrusted() || !TrayLayout.shared.useImages || !CGPreflightScreenCaptureAccess()) &&
            TrayCatalog.shared.items.contains(where: { $0.icon != nil }) {
            TrayCatalog.shared.clearImages()
        }
        panel.show(from: button, error: error)
        if error == nil { TrayCatalog.shared.refresh(frames, scope: .drawer) }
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
        defer { if needsPinSync { syncPins() } }
        guard revealing else { autoCollapseIfNeeded(); return }
        revealing = false
        collapseMenuBar()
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
    
    func beginArranging() {
        guard !relocating else { return }
        panel.dismiss()
        finishReveal()
        if Preferences.alwaysHiddenSectionEnabled { showSeparators() }
        if isCollapsed { expandMenubar() }
        timer?.invalidate()
        btnExpandCollapse.button?.toolTip = "按住 ⌘ 拖动。竖线左边收纳、右边常驻。点箭头结束整理。"
        arranging = true
    }

    private var arranging = false
    private func endArranging() {
        arranging = false
        if needsPinSync { syncPins() }
        if Preferences.alwaysHiddenSectionEnabled { hideSeparators() }
        collapseMenuBar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.refreshMetadata() }
    }

    @objc func toggleInline() {
        if arranging { endArranging(); return }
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
        guard !arranging && !relocating && !panel.isOpening && Preferences.isAutoHide else {return}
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
        
        let prefs = menu.addItem(withTitle: "Clean Tray 设置…", action: #selector(openPreferenceViewControllerIfNeeded), keyEquivalent: ",")
        prefs.target = self
        let arrange = menu.addItem(withTitle: "在菜单栏整理图标", action: #selector(toggleInline), keyEquivalent: "")
        arrange.target = self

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
