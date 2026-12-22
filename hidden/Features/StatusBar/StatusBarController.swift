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
    
    private var canManage: Bool {
        TrayCatalog.accessIssue == nil
    }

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
            self?.updateRefreshTimer()
            self?.autoCollapseIfNeeded()
        }
        return panel
    }()
    // A fixed-width arrow remains reachable even during a sudden menu bar reflow.
    // Pins share one secondary window, so AppKit cannot reorder them individually.
    private var pinGroup: NSStatusItem?
    private var pinButtons: [NSButton] = []
    private var displayed: [TrayItem] = []
    private var arrow = ArrowView()
    private var frameWork: DispatchWorkItem?
    private var renderedEdge: CGFloat?
    private var renderedSafeEdge: CGFloat?
    private var pinCeiling: CGFloat = .greatestFiniteMagnitude
    private var blockedEdge: CGFloat?
    private var verifyWork: DispatchWorkItem?
    private var needsPinSync = false
    private var refreshTimer: Timer?
    private var hasOverflow = false

    // No background snapshots when both the drawer and the managed pins are absent.
    private func updateRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard !relocating, !revealing, !arranging, TrayCatalog.shared.issue == nil,
              panel.isOpening || !displayed.isEmpty || hasOverflow, TrayItems.sessionActive else { return }
        let interval: TimeInterval = panel.isOpening ? 5 : 15
        let timer = Timer(timeInterval: interval, target: self, selector: #selector(updateVisibleIcons),
                          userInfo: nil, repeats: false)
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .default)
        refreshTimer = timer
    }

    @objc private func updateVisibleIcons() {
        defer { updateRefreshTimer() }
        guard !relocating, !revealing, !arranging, selection == nil, TrayCatalog.shared.issue == nil,
              TrayItems.sessionActive, NSEvent.pressedMouseButtons == 0,
              let frames = geometry else { return }
        if panel.isOpening { TrayCatalog.shared.refresh(frames, scope: .drawer, automatic: true) }
        else if !displayed.isEmpty { TrayCatalog.shared.refresh(frames, scope: .pins, automatic: true) }
        else if hasOverflow { positionChanged() }
    }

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
        guard !TrayLayout.shared.mirrors.isEmpty,
              let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return (actual, safe) }
        let bounds = CGDisplayBounds(display)
        // Immediately after a menu closes, WindowServer may still report the
        // temporarily revealed originals as visible until the next layout pass.
        let managed = Set(TrayCatalog.shared.items.filter(\.hidden).map(\.windowID))
        let others = windows.compactMap { info -> CGRect? in
            guard info[kCGWindowOwnerPID as String] as? pid_t != getpid(),
                  let id = info[kCGWindowNumber as String] as? CGWindowID, !managed.contains(id),
                  info[kCGWindowLayer as String] as? Int32 == CGWindowLevelForKey(.statusWindow),
                  let dict = info[kCGWindowBounds as String] as? [String:Any],
                  let frame = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  abs(frame.minY - bounds.minY) <= 2, frame.height <= 64,
                  frame.width > 0, bounds.contains(CGPoint(x: frame.midX, y: frame.midY)),
                  (ltr ? frame.midX : -frame.midX) >= safe else { return nil }
            return frame
        }
        return (TrayLayout.availableEdge(arrow: window.frame, neighbours: others, ltr: ltr), safe)
    }

    @objc private func positionChanged() {
        frameWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let (edge, safe) = self.safeEdges(),
                  self.renderedEdge != edge || self.renderedSafeEdge != safe else { return }
            if self.renderedSafeEdge != safe || (self.blockedEdge.map { edge > $0 + 12 } ?? false) {
                self.blockedEdge = nil
                self.pinCeiling = .greatestFiniteMagnitude
            }
            self.syncPins()
            self.panel.redraw()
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
            guard let self = self, let group = self.pinGroup, let window = group.button?.window,
                  let anchor = self.btnExpandCollapse.button?.window,
                  !self.displayed.isEmpty, !self.relocating, !self.revealing, !self.arranging else { return }
            let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]]
            let inside = Constant.isUsingLTRLanguage ? window.frame.maxX <= anchor.frame.minX + 1 :
                window.frame.minX >= anchor.frame.maxX - 1
            guard !inside || info?.first?[kCGWindowIsOnscreen as String] as? Bool != true else { return }
            // Removing a misplaced group moves the arrow back by the group's own
            // width. That alone must not count as new external capacity.
            let edge = self.renderedEdge ?? 0
            self.blockedEdge = inside ? edge : edge + window.frame.width
            self.pinCeiling = inside ? max(0, group.length - 16) : 0
            self.syncPins()
            self.panel.redraw()
        }
        verifyWork = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: check)
    }

    @objc private func groupMoved() {
        positionChanged()
        verifyVisibility()
    }

    private func removePinGroup() {
        verifyWork?.cancel()
        guard let group = pinGroup else { return }
        pinGroup = nil
        if let window = group.button?.window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didMoveNotification, object: window)
        }
        group.autosaveName = nil
        NSStatusBar.system.removeStatusItem(group)
    }

    private func pinContainer(width: CGFloat) -> NSStatusBarButton? {
        if pinGroup == nil {
            let defaults = UserDefaults.standard
            let arrowPosition = defaults.double(forKey: "NSStatusItem Preferred Position hiddenbar_expandcollapse")
            let dividerPosition = defaults.double(forKey: "NSStatusItem Preferred Position hiddenbar_separate")
            let name = "clean_tray_pin_group"
            defaults.register(defaults: ["NSStatusItem Preferred Position " + name: (arrowPosition + dividerPosition) / 2])
            let group = NSStatusBar.system.statusItem(withLength: width)
            group.autosaveName = NSStatusItem.AutosaveName(name)
            group.button?.title = ""
            group.button?.setAccessibilityLabel(L10n.tr("statusbar.pins.a11y", fallback: "Clean Tray Pinned"))
            pinGroup = group
            if let window = group.button?.window {
                NotificationCenter.default.addObserver(self, selector: #selector(groupMoved),
                    name: NSWindow.didMoveNotification, object: window)
            }
        }
        if pinGroup?.length != width { pinGroup?.length = width }
        return pinGroup?.button
    }

    func syncPins() {
        guard !relocating, !revealing, !arranging else { needsPinSync = true; return }
        needsPinSync = false
        guard let (edge, safe) = safeEdges() else { return }
        let layout = TrayLayout.shared
        let candidates = layout.sorted(TrayCatalog.shared.items.filter {
            $0.hidden && !$0.permanent && $0.icon != nil && layout.mirrors.contains($0.id) && !layout.excluded.contains($0.id)
        })
        let budget = min(pinCeiling, TrayLayout.groupBudget(edge: edge, safeEdge: safe))
        let widths = candidates.map { min(max(22, budget), min(116, max(22, $0.width.rounded() - 10))) }
        let count = TrayLayout.fit(widths, budget: budget)
        renderedEdge = edge
        renderedSafeEdge = safe
        hasOverflow = count < candidates.count
        displayed = Array(candidates.prefix(count))
        let ids = Set(displayed.map(\.id))
        if layout.displayedPins != ids { layout.displayedPins = ids }
        let total = widths.prefix(displayed.count).reduce(0, +)
        for old in pinButtons { old.removeFromSuperview() }
        pinButtons.removeAll()
        guard total > 0, let button = pinContainer(width: total) else {
            removePinGroup()
            updateRefreshTimer()
            return
        }
        var x: CGFloat = 0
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
                let w = min(bitmap.width, max(Int(widths[index] * 2), bitmap.width - 12))
                let rect = CGRect(x: (bitmap.width - w) / 2, y: (bitmap.height - h) / 2, width: w, height: h)
                if let cropped = bitmap.cropping(to: rect) {
                    pin.image = NSImage(cgImage: cropped, size: NSSize(width: CGFloat(w) / 2, height: CGFloat(h) / 2))
                    pin.imagePosition = .imageOnly
                    pin.imageScaling = .scaleProportionallyDown
                }
            }
            pin.toolTip = item.name
            pin.setAccessibilityLabel(item.name)
            button.addSubview(pin)
            pinButtons.append(pin)
            x += widths[index]
        }
        verifyVisibility()
        updateRefreshTimer()
    }

    @objc private func pinPressed(_ sender: NSButton) {
        guard displayed.indices.contains(sender.tag), !relocating else { return }
        let item = displayed[sender.tag]
        panel.dismiss()
        finishReveal()
        select(item)
    }

    private var resumeCollapse = true

    private func refreshDrawer() {
        guard let geometry = geometry, !relocating, !revealing, !panel.isOpening else { return }
        TrayCatalog.shared.refresh(geometry, scope: .drawer, force: true)
    }

    @objc private func applicationsChanged() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(refreshAfterLaunch), object: nil)
        perform(#selector(refreshAfterLaunch), with: nil, afterDelay: 1.5)
    }

    @objc private func refreshAfterLaunch() {
        guard let frames = geometry, !relocating, !revealing, !arranging, TrayItems.sessionActive,
              TrayCatalog.shared.issue == nil else { return }
        if TraySettings.shared.isEditing { TraySettings.shared.refreshIfChanged() }
        else if panel.isOpening { TrayCatalog.shared.refresh(frames, scope: .drawer, force: true, automatic: true) }
        else if !TrayLayout.shared.mirrors.isEmpty && TrayCatalog.shared.issue == nil {
            TrayCatalog.shared.refresh(frames, scope: .pins, automatic: true)
        }
    }

    private var relocating = false
    var geometry: (CGRect, CGRect?)? {
        guard let frame = btnSeparate.button?.window?.frame else { return nil }
        return (frame, btnAlwaysHidden?.button?.window?.frame)
    }

    @MainActor func relocate(_ item: TrayItem, pinned: Bool) async -> Bool {
        guard !relocating && !arranging, TrayItems.sessionActive, TrayCatalog.shared.checkAccess() else { return false }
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
            guard let self = self else { return }
            if TrayCatalog.shared.issue != nil {
                if self.isCollapsed {
                    self.resumeCollapse = true
                    self.btnSeparate.length = self.btnHiddenLength
                }
                self.btnAlwaysHidden?.length = self.btnAlwaysHiddenLength
            } else if self.resumeCollapse && !self.revealing && !self.relocating && !self.arranging {
                self.resumeCollapse = false
                if Preferences.areSeparatorsHidden { self.hideSeparators() }
                self.collapseMenuBar()
            }
            self.syncPins()
            self.panel.redraw()
        }
        TrayLayout.shared.changed = { [weak self] in
            DispatchQueue.main.async { self?.syncPins() }
        }
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            notifications.addObserver(self, selector: #selector(resumeVisibleUpdates), name: name, object: nil)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            notifications.addObserver(self, selector: #selector(applicationsChanged), name: name, object: nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, !self.relocating else { return }
            if !self.arranging && !self.revealing { self.collapseMenuBar() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard let frames = self.geometry, !self.panel.isOpening, !self.arranging,
                      !self.relocating, !self.revealing else { return }
                TrayCatalog.shared.refresh(frames, scope: .drawer)
            }
        }
        collapseMenuBar()
        if Preferences.areSeparatorsHidden {hideSeparators()}
        autoCollapseIfNeeded()
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    
    @objc private func resumeVisibleUpdates() {
        updateRefreshTimer()
        positionChanged()
        if TrayItems.sessionActive && TrayCatalog.shared.issue == TrayCatalog.lockedIssue { refreshDrawer() }
    }

    @objc private func handleScreenParametersChanged() {
        panel.dismiss()
        finishReveal()
        pinCeiling = .greatestFiniteMagnitude
        let collapsed = isCollapsed
        updateCollapsedLengths()
        if collapsed { btnSeparate.length = canManage ? btnHiddenCollapseLength : btnHiddenLength }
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
        NotificationCenter.default.addObserver(self, selector: #selector(refreshLocalizedUI), name: L10n.languageChangedNotification, object: nil)
        let menu = self.getContextMenu()
        btnSeparate.menu = menu

        updateAutoCollapseMenuTitle()
        
        if let button = btnExpandCollapse.button {
            button.title = ""
            arrow.frame = NSRect(x: 0, y: 0, width: 16, height: button.bounds.height)
            arrow.autoresizingMask = [.height]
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
        btnExpandCollapse.button?.toolTip = arranging
            ? L10n.tr("statusbar.arranging.tooltip")
            : L10n.tr("statusbar.arrow.tooltip")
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
        if error == nil { TrayCatalog.shared.refresh(frames, scope: .drawer) }
        panel.show(from: button, error: error)
        updateArrow()
        updateRefreshTimer()
    }

    private func select(_ item: TrayItem) {
        guard let screen = btnExpandCollapse.button?.window?.screen,
              let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        let bounds = CGDisplayBounds(display)
        guard TrayCatalog.shared.checkAccess(), !TrayLayout.shared.excluded.contains(item.id) else { return }
        let needsSpace = item.hidden && isCollapsed
        timer?.invalidate()
        if needsSpace {
            revealing = true
            TrayCatalog.shared.setMenuTracking(true)
            // Yield the space occupied by our mirrored buttons to the real item.
            removePinGroup()
            needsPinSync = true
            btnSeparate.length = 1
        }
        selection = Task.detached(priority: .userInitiated) { [weak self] in
            let before = TrayItems.openWindows(of: item.pid, screen: bounds)
            // AXPress can block for as long as the native menu tracks the pointer.
            // Observe concurrently so a short-lived menu is not mistaken for a failed press.
            async let action = TrayItems.press(item, screen: bounds, waitForLayout: needsSpace)
            var opened = false
            var attempts = 0
            while !Task.isCancelled && TrayItems.sessionActive {
                try? await Task.sleep(nanoseconds: opened ? 250_000_000 : 60_000_000)
                guard !Task.isCancelled else { return }
                if !TrayItems.openWindows(of: item.pid, screen: bounds).isSubset(of: before) {
                    opened = true
                    if !needsSpace { break }
                } else if opened || attempts >= 24 { break }
                attempts += 1
            }
            _ = await action
            let failed = !opened
            await MainActor.run { [weak self] in
                guard let self = self, !Task.isCancelled else { return }
                self.finishReveal()
                if failed && TrayItems.sessionActive {
                    self.showPanel(error: L10n.format("statusbar.select_failed", item.caption))
                }
            }
        }
    }

    private func finishReveal() {
        selection?.cancel()
        selection = nil
        defer { if needsPinSync { syncPins() } else { updateRefreshTimer() } }
        guard revealing else { autoCollapseIfNeeded(); return }
        revealing = false
        TrayCatalog.shared.setMenuTracking(false)
        btnSeparate.length = btnHiddenLength
        collapseMenuBar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self, self.isCollapsed, !self.revealing, !self.relocating,
                  !self.arranging, TrayItems.sessionActive else { return }
            self.syncPins()
            if !TrayLayout.shared.mirrors.isEmpty, !self.panel.isOpening, let frames = self.geometry {
                TrayCatalog.shared.refresh(frames, scope: .pins, automatic: true)
            }
        }
    }

    private func showSeparators() {
        Preferences.areSeparatorsHidden = false
        
        if !self.isCollapsed {
            self.btnSeparate.length = self.btnHiddenLength
        }
        self.btnAlwaysHidden?.length = self.btnAlwaysHiddenLength
    }
    
    private func hideSeparators() {
        guard canManage, TrayCatalog.shared.issue == nil else {
            btnAlwaysHidden?.length = btnAlwaysHiddenLength
            return
        }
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
        btnExpandCollapse.button?.toolTip = L10n.tr("statusbar.arranging.tooltip")
        arranging = true
    }

    private var arranging = false
    private func endArranging() {
        arranging = false
        if needsPinSync { syncPins() }
        if Preferences.alwaysHiddenSectionEnabled { hideSeparators() }
        collapseMenuBar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.refreshDrawer() }
    }

    @objc func toggleInline() {
        if arranging { endArranging(); return }
        finishReveal()
        resumeCollapse = false
        isCollapsed ? expandMenubar() : collapseMenuBar()
    }

    private func collapseMenuBar() {
        guard canManage, TrayCatalog.shared.issue == nil else { timer?.invalidate(); return }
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
        guard !arranging && !relocating && !revealing && !panel.isOpening && Preferences.isAutoHide else {return}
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
        
        let prefs = menu.addItem(withTitle: L10n.tr("statusbar.menu.settings"), action: #selector(openPreferenceViewControllerIfNeeded), keyEquivalent: ",")
        prefs.target = self
        let arrange = menu.addItem(withTitle: L10n.tr("statusbar.menu.arrange"), action: #selector(toggleInline), keyEquivalent: "")
        arrange.target = self

        let toggleAutoHideItem = NSMenuItem(title: Preferences.isAutoHide ? "Disable Auto Collapse".localized : "Enable Auto Collapse".localized, action: #selector(toggleAutoHide), keyEquivalent: "t")
        toggleAutoHideItem.target = self
        toggleAutoHideItem.tag = 1
        menu.addItem(toggleAutoHideItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit".localized, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        
        return menu
    }

    @objc private func refreshLocalizedUI() {
        btnSeparate.menu = getContextMenu()
        pinGroup?.button?.setAccessibilityLabel(L10n.tr("statusbar.pins.a11y", fallback: "Clean Tray Pinned"))
        updateArrow()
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
