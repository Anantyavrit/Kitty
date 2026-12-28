import AppKit
import Foundation

@MainActor
public protocol KittyMenuActions: AnyObject {
    func togglePetVisibility()
    func toggleAutonomousBehavior()
    func toggleBehaviorPaused()
    func toggleFollowMode()
    func toggleSleepQuietly()
    #if DEBUG
    func setDebugTestAnimation(_ state: PetState?)
    #endif
    func holdFilesFromClipboard()
    func copyHeldFilesToClipboard()
    func openToolsWindow(tab: ToolsTab)
    func startFocusTimer()
    func togglePauseFocusTimer()
    func resetFocusTimer()
    func captureScreenshotArea()
    func captureScreenshotFullDisplay()
    func chooseScreenshotFolder()
    func toggleIncludeKittyInScreenshots()
    func runShortcut(id: UUID)
    func toggleTypingReactions()
    func toggleMusicReactions()
    func kittyChill()
    func toggleSoundMuted()
    func toggleLaunchAtLogin()
    func prepareForExamOrInterview()
    func resetPetPosition()
    func selectDisplaySize(_ size: Double)
    func selectSkin(id: String)
    func chooseCustomImageSkin()
    func openSkinsFolder()
    func reloadSkins()
    func quitApplication()
}

@MainActor
public struct KittyMenuContext {
    public let isPetHidden: Bool
    public let isAutonomousEnabled: Bool
    public let isBehaviorPaused: Bool
    public let isFollowModeEnabled: Bool
    public let isSleepQuietlyEnabled: Bool
    public let currentState: PetState
    public let debugReasonDescription: String
    public let debugOverrideState: PetState?
    public let currentDisplaySize: Double
    public let activeSkinID: String
    public let activeSkinName: String
    public let lastSkinError: String?
    public let availableSkins: [SkinDescriptor]
    public let heldFileCount: Int
    public let clipboardItemCount: Int
    public let isClipboardPaused: Bool
    public let focusTimerPhase: FocusTimerPhase
    public let focusTimerRunState: FocusTimerRunState
    public let focusTimerRemainingText: String
    public let reminderCount: Int
    public let includeKittyInScreenshots: Bool
    public let shortcuts: [KittyShortcut]
    public let typingReactionsEnabled: Bool
    public let isTypingMonitorActive: Bool
    public let musicReactionsEnabled: Bool
    public let isSoundMuted: Bool
    public let launchAtLoginEnabled: Bool
    public let isSafeStartActive: Bool

    public init(
        isPetHidden: Bool,
        isAutonomousEnabled: Bool,
        isBehaviorPaused: Bool,
        isFollowModeEnabled: Bool,
        isSleepQuietlyEnabled: Bool,
        currentState: PetState,
        debugReasonDescription: String,
        debugOverrideState: PetState?,
        currentDisplaySize: Double,
        activeSkinID: String,
        activeSkinName: String,
        lastSkinError: String?,
        availableSkins: [SkinDescriptor],
        heldFileCount: Int,
        clipboardItemCount: Int,
        isClipboardPaused: Bool,
        focusTimerPhase: FocusTimerPhase,
        focusTimerRunState: FocusTimerRunState,
        focusTimerRemainingText: String,
        reminderCount: Int,
        includeKittyInScreenshots: Bool,
        shortcuts: [KittyShortcut],
        typingReactionsEnabled: Bool,
        isTypingMonitorActive: Bool = true,
        musicReactionsEnabled: Bool,
        isSoundMuted: Bool,
        launchAtLoginEnabled: Bool,
        isSafeStartActive: Bool
    ) {
        self.isPetHidden = isPetHidden
        self.isAutonomousEnabled = isAutonomousEnabled
        self.isBehaviorPaused = isBehaviorPaused
        self.isFollowModeEnabled = isFollowModeEnabled
        self.isSleepQuietlyEnabled = isSleepQuietlyEnabled
        self.currentState = currentState
        self.debugReasonDescription = debugReasonDescription
        self.debugOverrideState = debugOverrideState
        self.currentDisplaySize = currentDisplaySize
        self.activeSkinID = activeSkinID
        self.activeSkinName = activeSkinName
        self.lastSkinError = lastSkinError
        self.availableSkins = availableSkins
        self.heldFileCount = heldFileCount
        self.clipboardItemCount = clipboardItemCount
        self.isClipboardPaused = isClipboardPaused
        self.focusTimerPhase = focusTimerPhase
        self.focusTimerRunState = focusTimerRunState
        self.focusTimerRemainingText = focusTimerRemainingText
        self.reminderCount = reminderCount
        self.includeKittyInScreenshots = includeKittyInScreenshots
        self.shortcuts = shortcuts
        self.typingReactionsEnabled = typingReactionsEnabled
        self.isTypingMonitorActive = isTypingMonitorActive
        self.musicReactionsEnabled = musicReactionsEnabled
        self.isSoundMuted = isSoundMuted
        self.launchAtLoginEnabled = launchAtLoginEnabled
        self.isSafeStartActive = isSafeStartActive
    }
}

@MainActor
public final class KittyMenuBuilder: NSObject {
    private weak var actions: KittyMenuActions?

    public init(actions: KittyMenuActions) {
        self.actions = actions
    }

    public func buildMenu(context: KittyMenuContext) -> NSMenu {
        let menu = NSMenu()

        let headerTitle = context.isPetHidden
            ? "Kitty (Hidden)"
            : "Kitty · \(context.activeSkinName)"
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        #if DEBUG
        let reasonItem = NSMenuItem(title: context.debugReasonDescription, action: nil, keyEquivalent: "")
        reasonItem.isEnabled = false
        menu.addItem(reasonItem)
        #endif

        if context.isSafeStartActive {
            let safeItem = NSMenuItem(
                title: "Safe-Start Active (Click to Manage)",
                action: #selector(handleOpenSensesAndSound),
                keyEquivalent: ""
            )
            safeItem.target = self
            menu.addItem(safeItem)
        }

        if let error = context.lastSkinError {
            let errItem = NSMenuItem(
                title: "Skin Warning — Click for Details",
                action: #selector(handleOpenPrivacy),
                keyEquivalent: ""
            )
            errItem.target = self
            errItem.toolTip = error
            menu.addItem(errItem)
        }

        menu.addItem(.separator())

        // 1. Behavior controls (no manual mood selector in release builds)
        addSectionHeader("Behavior", to: menu)

        let autonomousItem = NSMenuItem(
            title: context.isAutonomousEnabled ? "Autonomous Behavior: On" : "Autonomous Behavior: Off",
            action: #selector(handleToggleAutonomous),
            keyEquivalent: ""
        )
        autonomousItem.target = self
        autonomousItem.state = context.isAutonomousEnabled ? .on : .off
        menu.addItem(autonomousItem)

        let pauseItem = NSMenuItem(
            title: "Pause Behavior",
            action: #selector(handleTogglePause),
            keyEquivalent: ""
        )
        pauseItem.target = self
        pauseItem.state = context.isBehaviorPaused ? .on : .off
        menu.addItem(pauseItem)

        let followItem = NSMenuItem(
            title: "Follow Cursor",
            action: #selector(handleToggleFollowMode),
            keyEquivalent: ""
        )
        followItem.target = self
        followItem.state = context.isFollowModeEnabled ? .on : .off
        menu.addItem(followItem)

        let sleepItem = NSMenuItem(
            title: "Sleep Quietly",
            action: #selector(handleToggleSleepQuietly),
            keyEquivalent: ""
        )
        sleepItem.target = self
        sleepItem.state = context.isSleepQuietlyEnabled ? .on : .off
        menu.addItem(sleepItem)

        #if DEBUG
        menu.addItem(buildDebugTestAnimationsSubmenu(overrideState: context.debugOverrideState))
        #endif

        menu.addItem(.separator())

        // 2. Functions (tools & active actions sorted alphabetically)
        addSectionHeader("Functions", to: menu)

        let kittyChillItem = NSMenuItem(
            title: "Kitty Chill (Open Music & Dance)",
            action: #selector(handleKittyChill),
            keyEquivalent: ""
        )
        kittyChillItem.target = self
        kittyChillItem.toolTip = "Opens Apple Music and enables automatic dance reactions when playing."
        menu.addItem(kittyChillItem)

        let clipTitle = context.isClipboardPaused
            ? "Clipboard History (Paused)…"
            : "Clipboard History (\(context.clipboardItemCount))…"
        let clipItem = NSMenuItem(title: clipTitle, action: #selector(handleOpenClipboard), keyEquivalent: "")
        clipItem.target = self
        menu.addItem(clipItem)

        menu.addItem(buildFocusTimerSubmenuItem(context: context))

        let holdClipboardItem = NSMenuItem(
            title: "Hold Files from Clipboard",
            action: #selector(handleHoldFromClipboard),
            keyEquivalent: ""
        )
        holdClipboardItem.target = self
        menu.addItem(holdClipboardItem)

        let trayTitle = context.heldFileCount > 0
            ? "Kitty Hold Tray (\(context.heldFileCount))…"
            : "Kitty Hold Tray…"
        let openTrayItem = NSMenuItem(title: trayTitle, action: #selector(handleOpenHoldTray), keyEquivalent: "")
        openTrayItem.target = self
        menu.addItem(openTrayItem)

        if context.heldFileCount > 0 {
            let copyHeldItem = NSMenuItem(
                title: "Copy Held Files to Clipboard",
                action: #selector(handleCopyHeldFiles),
                keyEquivalent: ""
            )
            copyHeldItem.target = self
            menu.addItem(copyHeldItem)
        }

        let reminderTitle = context.reminderCount > 0
            ? "Reminders (\(context.reminderCount))…"
            : "Reminders…"
        let remindersItem = NSMenuItem(title: reminderTitle, action: #selector(handleOpenReminders), keyEquivalent: "")
        remindersItem.target = self
        menu.addItem(remindersItem)

        menu.addItem(buildScreenshotsSubmenuItem(context: context))
        menu.addItem(buildShortcutsSubmenuItem(context: context))

        menu.addItem(.separator())

        // 3. Settings (appearance, senses/sound, login & privacy together)
        addSectionHeader("Settings", to: menu)

        menu.addItem(buildSensesAndSoundSubmenuItem(context: context))
        menu.addItem(buildSizeSubmenuItem(currentSize: context.currentDisplaySize))
        menu.addItem(buildSkinSubmenuItem(context: context))

        let launchAtLoginItem = NSMenuItem(
            title: "Launch Kitty at Login",
            action: #selector(handleToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        launchAtLoginItem.state = context.launchAtLoginEnabled ? .on : .off
        menu.addItem(launchAtLoginItem)

        let settingsItem = NSMenuItem(
            title: "Settings & Privacy…",
            action: #selector(handleOpenPrivacy),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        // 4. Window & Safety
        addSectionHeader("Window & Safety", to: menu)

        let visibilityItem = NSMenuItem(
            title: context.isPetHidden ? "Show Kitty" : "Hide Kitty",
            action: #selector(handleToggleVisibility),
            keyEquivalent: ""
        )
        visibilityItem.target = self
        visibilityItem.toolTip = "Temporary hiding only. Not exam-safe."
        menu.addItem(visibilityItem)

        let resetPosItem = NSMenuItem(
            title: "Reset Position",
            action: #selector(handleResetPosition),
            keyEquivalent: ""
        )
        resetPosItem.target = self
        menu.addItem(resetPosItem)

        let examItem = NSMenuItem(
            title: "Prepare for Exam / Interview…",
            action: #selector(handlePrepareForExam),
            keyEquivalent: ""
        )
        examItem.target = self
        menu.addItem(examItem)

        let quitItem = NSMenuItem(
            title: "Quit Kitty",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func addSectionHeader(_ title: String, to menu: NSMenu) {
        if #available(macOS 14.0, *) {
            menu.addItem(.sectionHeader(title: title))
        } else {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
    }

    private func buildFocusTimerSubmenuItem(context: KittyMenuContext) -> NSMenuItem {
        let submenu = NSMenu()
        let statusText: String
        switch context.focusTimerRunState {
        case .running:
            statusText = "\(context.focusTimerPhase == .breakTime ? "Break" : "Focus") · \(context.focusTimerRemainingText)"
        case .paused:
            statusText = "Paused · \(context.focusTimerRemainingText)"
        case .stopped:
            statusText = "Ready · \(context.focusTimerRemainingText)"
        }
        let statusItem = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        submenu.addItem(statusItem)
        submenu.addItem(.separator())

        if context.focusTimerRunState == .stopped {
            let startItem = NSMenuItem(title: "Start Focus", action: #selector(handleStartFocus), keyEquivalent: "")
            startItem.target = self
            submenu.addItem(startItem)
        } else {
            let pauseTitle = context.focusTimerRunState == .running ? "Pause" : "Resume"
            let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(handleTogglePauseFocus), keyEquivalent: "")
            pauseItem.target = self
            submenu.addItem(pauseItem)

            let resetItem = NSMenuItem(title: "Reset", action: #selector(handleResetFocus), keyEquivalent: "")
            resetItem.target = self
            submenu.addItem(resetItem)
        }

        submenu.addItem(.separator())
        let openItem = NSMenuItem(title: "Open Focus Timer…", action: #selector(handleOpenFocusTimer), keyEquivalent: "")
        openItem.target = self
        submenu.addItem(openItem)

        let parentTitle = context.focusTimerRunState == .running
            ? "Focus Timer (\(context.focusTimerRemainingText))"
            : "Focus Timer"
        let parent = NSMenuItem(title: parentTitle, action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    private func buildScreenshotsSubmenuItem(context: KittyMenuContext) -> NSMenuItem {
        let submenu = NSMenu()

        let areaItem = NSMenuItem(title: "Select Area…", action: #selector(handleScreenshotArea), keyEquivalent: "")
        areaItem.target = self
        submenu.addItem(areaItem)

        let fullItem = NSMenuItem(title: "Full Display", action: #selector(handleScreenshotFull), keyEquivalent: "")
        fullItem.target = self
        submenu.addItem(fullItem)

        submenu.addItem(.separator())

        let includeItem = NSMenuItem(
            title: "Include Kitty in Screenshots",
            action: #selector(handleToggleIncludeKitty),
            keyEquivalent: ""
        )
        includeItem.target = self
        includeItem.state = context.includeKittyInScreenshots ? .on : .off
        submenu.addItem(includeItem)

        let folderItem = NSMenuItem(title: "Choose Save Folder…", action: #selector(handleChooseScreenshotFolder), keyEquivalent: "")
        folderItem.target = self
        submenu.addItem(folderItem)

        let openItem = NSMenuItem(title: "Screenshot Settings…", action: #selector(handleOpenScreenshots), keyEquivalent: "")
        openItem.target = self
        submenu.addItem(openItem)

        let parent = NSMenuItem(title: "Screenshot", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    private func buildShortcutsSubmenuItem(context: KittyMenuContext) -> NSMenuItem {
        let submenu = NSMenu()
        if context.shortcuts.isEmpty {
            let emptyItem = NSMenuItem(title: "No Shortcuts Added", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            let sortedShortcuts = context.shortcuts.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            for shortcut in sortedShortcuts {
                let item = NSMenuItem(
                    title: "\(shortcut.title) (\(shortcut.kind.kindLabel))",
                    action: #selector(handleRunShortcut(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = shortcut.id
                submenu.addItem(item)
            }
        }
        submenu.addItem(.separator())
        let manageItem = NSMenuItem(title: "Manage Shortcuts…", action: #selector(handleOpenShortcuts), keyEquivalent: "")
        manageItem.target = self
        submenu.addItem(manageItem)

        let parent = NSMenuItem(title: "Shortcuts", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    private func buildSensesAndSoundSubmenuItem(context: KittyMenuContext) -> NSMenuItem {
        let submenu = NSMenu()

        let typingTitle = (context.typingReactionsEnabled && !context.isTypingMonitorActive)
            ? "Typing Reactions (Needs Input Monitoring)"
            : "Typing Reactions"
        let typingItem = NSMenuItem(
            title: typingTitle,
            action: #selector(handleToggleTypingReactions),
            keyEquivalent: ""
        )
        typingItem.target = self
        typingItem.state = context.typingReactionsEnabled ? .on : .off
        submenu.addItem(typingItem)

        let musicItem = NSMenuItem(
            title: "Apple Music Dance",
            action: #selector(handleToggleMusicReactions),
            keyEquivalent: ""
        )
        musicItem.target = self
        musicItem.state = context.musicReactionsEnabled ? .on : .off
        submenu.addItem(musicItem)

        submenu.addItem(.separator())

        let muteItem = NSMenuItem(
            title: "Mute Sounds",
            action: #selector(handleToggleSoundMuted),
            keyEquivalent: ""
        )
        muteItem.target = self
        muteItem.state = context.isSoundMuted ? .on : .off
        submenu.addItem(muteItem)

        submenu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Senses & Sound Settings…",
            action: #selector(handleOpenSensesAndSound),
            keyEquivalent: ""
        )
        settingsItem.target = self
        submenu.addItem(settingsItem)

        let parent = NSMenuItem(title: "Senses & Sound", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    #if DEBUG
    private func buildDebugTestAnimationsSubmenu(overrideState: PetState?) -> NSMenuItem {
        let submenu = NSMenu()

        let autoItem = NSMenuItem(
            title: "Clear Override (Autonomous)",
            action: #selector(handleDebugSelectAnimation(_:)),
            keyEquivalent: ""
        )
        autoItem.target = self
        autoItem.representedObject = NSNull()
        if overrideState == nil {
            autoItem.state = .on
        }
        submenu.addItem(autoItem)
        submenu.addItem(.separator())

        for state in PetState.allCases {
            let item = NSMenuItem(
                title: state.rawValue.capitalized,
                action: #selector(handleDebugSelectAnimation(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = state.rawValue
            if overrideState == state {
                item.state = .on
            }
            submenu.addItem(item)
        }

        let parent = NSMenuItem(title: "Test Animations", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }
    #endif

    private func buildSizeSubmenuItem(currentSize: Double) -> NSMenuItem {
        let submenu = NSMenu()
        let options: [(title: String, size: Double)] = [
            ("Small (96 pt)", 96.0),
            ("Medium (128 pt)", 128.0),
            ("Large (160 pt — Default)", 160.0),
            ("Extra Large (192 pt)", 192.0),
            ("Jumbo (240 pt)", 240.0)
        ]

        for option in options {
            let item = NSMenuItem(
                title: option.title,
                action: #selector(handleSelectSize(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = option.size
            if abs(currentSize - option.size) < 1.0 {
                item.state = .on
            }
            submenu.addItem(item)
        }

        let parent = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    private func buildSkinSubmenuItem(context: KittyMenuContext) -> NSMenuItem {
        let submenu = NSMenu()

        for skin in context.availableSkins {
            let title: String
            if let validationError = skin.validationError {
                title = "\(skin.displayName) (Invalid: \(validationError))"
            } else {
                title = skin.displayName
            }
            let item = NSMenuItem(
                title: title,
                action: skin.validationError == nil ? #selector(handleSelectSkin(_:)) : nil,
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = skin.id
            item.isEnabled = (skin.validationError == nil)
            if skin.id == context.activeSkinID {
                item.state = .on
            }
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        let chooseImageItem = NSMenuItem(
            title: "Choose Custom Image…",
            action: #selector(handleChooseCustomImage),
            keyEquivalent: ""
        )
        chooseImageItem.target = self
        submenu.addItem(chooseImageItem)

        let openFolderItem = NSMenuItem(
            title: "Open Skins Folder…",
            action: #selector(handleOpenSkinsFolder),
            keyEquivalent: ""
        )
        openFolderItem.target = self
        submenu.addItem(openFolderItem)

        let reloadItem = NSMenuItem(
            title: "Reload Skins",
            action: #selector(handleReloadSkins),
            keyEquivalent: ""
        )
        reloadItem.target = self
        submenu.addItem(reloadItem)

        let parent = NSMenuItem(title: "Skin", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    @objc private func handleToggleAutonomous() { actions?.toggleAutonomousBehavior() }
    @objc private func handleTogglePause() { actions?.toggleBehaviorPaused() }
    @objc private func handleToggleFollowMode() { actions?.toggleFollowMode() }
    @objc private func handleToggleSleepQuietly() { actions?.toggleSleepQuietly() }

    #if DEBUG
    @objc private func handleDebugSelectAnimation(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let state = PetState(rawValue: raw) {
            actions?.setDebugTestAnimation(state)
        } else {
            actions?.setDebugTestAnimation(nil)
        }
    }
    #endif

    @objc private func handleHoldFromClipboard() { actions?.holdFilesFromClipboard() }
    @objc private func handleCopyHeldFiles() { actions?.copyHeldFilesToClipboard() }
    @objc private func handleOpenHoldTray() { actions?.openToolsWindow(tab: .holdTray) }
    @objc private func handleOpenClipboard() { actions?.openToolsWindow(tab: .clipboard) }
    @objc private func handleOpenFocusTimer() { actions?.openToolsWindow(tab: .focusTimer) }
    @objc private func handleOpenReminders() { actions?.openToolsWindow(tab: .reminders) }
    @objc private func handleOpenScreenshots() { actions?.openToolsWindow(tab: .screenshots) }
    @objc private func handleOpenShortcuts() { actions?.openToolsWindow(tab: .shortcuts) }
    @objc private func handleOpenSensesAndSound() { actions?.openToolsWindow(tab: .sensesAndSound) }
    @objc private func handleOpenPrivacy() { actions?.openToolsWindow(tab: .privacy) }

    @objc private func handleToggleTypingReactions() { actions?.toggleTypingReactions() }
    @objc private func handleToggleMusicReactions() { actions?.toggleMusicReactions() }
    @objc private func handleKittyChill() { actions?.kittyChill() }
    @objc private func handleToggleSoundMuted() { actions?.toggleSoundMuted() }
    @objc private func handleToggleLaunchAtLogin() { actions?.toggleLaunchAtLogin() }
    @objc private func handlePrepareForExam() { actions?.prepareForExamOrInterview() }

    @objc private func handleRunShortcut(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        actions?.runShortcut(id: id)
    }

    @objc private func handleStartFocus() { actions?.startFocusTimer() }
    @objc private func handleTogglePauseFocus() { actions?.togglePauseFocusTimer() }
    @objc private func handleResetFocus() { actions?.resetFocusTimer() }

    @objc private func handleScreenshotArea() { actions?.captureScreenshotArea() }
    @objc private func handleScreenshotFull() { actions?.captureScreenshotFullDisplay() }
    @objc private func handleChooseScreenshotFolder() { actions?.chooseScreenshotFolder() }
    @objc private func handleToggleIncludeKitty() { actions?.toggleIncludeKittyInScreenshots() }

    @objc private func handleToggleVisibility() { actions?.togglePetVisibility() }
    @objc private func handleResetPosition() { actions?.resetPetPosition() }

    @objc private func handleSelectSize(_ sender: NSMenuItem) {
        guard let size = sender.representedObject as? Double else { return }
        actions?.selectDisplaySize(size)
    }

    @objc private func handleSelectSkin(_ sender: NSMenuItem) {
        guard let skinID = sender.representedObject as? String else { return }
        actions?.selectSkin(id: skinID)
    }

    @objc private func handleChooseCustomImage() { actions?.chooseCustomImageSkin() }
    @objc private func handleOpenSkinsFolder() { actions?.openSkinsFolder() }
    @objc private func handleReloadSkins() { actions?.reloadSkins() }
    @objc private func handleQuit() { actions?.quitApplication() }
}
