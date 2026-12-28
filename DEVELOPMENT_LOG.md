# Kitty — Project Decision Log & Customization Guide

This document records the architecture, past design decisions, privacy/safety rules, and step-by-step recipes for customizing **Kitty** (adding skins, sounds, movements, effects, or behaviors) in the future.

---

## 1. Project Rules & Core Constraints

Kitty is built specifically for an Apple Silicon (`arm64`) Mac running **macOS 14+** using **Swift 6, AppKit, and SwiftUI** with **zero third-party dependencies**.

Non-negotiable rules baked into the codebase:
- **Strictly local-only:** No servers, no analytics, no telemetry, no cloud sync, no remote assets, and no `URLSession` network/update calls.
- **Zero background helpers:** No App Sandbox helper app, launch agent, daemon, XPC service, or process surviving after Kitty quits.
- **Zero permissions on startup:** Kitty must remain usable even if all optional permissions (`Screen Recording`, `Notifications`, `Input Monitoring`, `Automation`) are denied. Each permission is requested only when the user enables that specific feature.
- **No keylogging / no track scraping:** `TypingActivityMonitor` uses a passive `.listenOnly` `CGEvent.tapCreate` and discards events immediately without reading key identity. `MusicActivityMonitor` queries only Apple Music `player state` (never song title, artist, album, or history).

---

## 2. Chronological Decision & Change Log (Phases 1–5)

### Toolchain & Build Setup
- This Mac has Apple Command Line Tools (`Swift 6.4.2`, macOS SDK) without full Xcode, so SwiftPM manifest compilation and `SwiftUIMacros` (`@State`) are unavailable.
- **Decision:** Build and test directly via shell scripts calling `swiftc -target arm64-apple-macosx14.0 -swift-version 6`:
  - [`scripts/build_app.sh`](scripts/build_app.sh) builds `libKittyCore.dylib` + `Kitty`, bundles `PlaceholderSkin`, `Sounds`, and `Info.plist` (`LSUIElement = true`), and ad-hoc signs `build/Kitty.app`.
  - [`scripts/run_tests.sh`](scripts/run_tests.sh) compiles `KittyCore` + `KittyTests` against `Testing.framework` and runs all test suites (`46 tests in 8 suites`).
  - SwiftUI screens store mutable UI state inside `@Observable` view models (e.g., `ToolsViewModel`) instead of `@State`.

### Phase 1 — Window, Pet Panel & Skin Foundations
- **Non-activating floating `NSPanel`:** Implemented in [`PetPanel`](Sources/KittyCore/Window/PetPanel.swift) and [`PetPanelController`](Sources/KittyCore/Window/PetPanelController.swift) — transparent, borderless, joins all Spaces, supports full-screen auxiliary behavior, never becomes key/main, never steals focus, and uses per-frame [`AlphaHitMask`](Sources/KittyCore/Rendering/AlphaHitMask.swift) so transparent pixels click through cleanly.
- **Agent app UI:** Dock icon hidden (`LSUIElement = true`), menu-bar item via [`StatusItemController`](Sources/KittyCore/Window/StatusItemController.swift), plus right-click context menu via [`KittyMenuBuilder`](Sources/KittyCore/Window/KittyMenuBuilder.swift).
- **Placement persistence:** Remembers screen/position locally via [`WindowPlacementStore`](Sources/KittyCore/Window/WindowPlacementStore.swift) and gracefully relocates back to the main screen if an external monitor disconnects.
- **Larger size & custom image upload fix:**
  - Default `petDisplaySize` raised to `160.0` in [`KittyPreferences`](Sources/KittyCore/Settings/LocalPreferences.swift) (`schemaVersion = 6`).
  - Added [`CustomImageSkinImporter`](Sources/KittyCore/Skins/CustomImageSkinImporter.swift) so single images (`PNG`, `JPEG`, `WebP`, `HEIC`, `GIF`) convert into full 10-state animated skins under `~/Library/Application Support/Kitty/Skins/`, stripping uniform outer backgrounds while preserving white interiors inside outlines and closing eyes during `sleep`.

### Phase 2 — Autonomous Mood Engine, Personality & Micro-Animations
- **Separated logic from rendering:** [`MoodDecisionEngine`](Sources/KittyCore/StateMachine/MoodDecisionEngine.swift), [`BehaviorIntentQueue`](Sources/KittyCore/StateMachine/BehaviorIntentQueue.swift), [`CatPersonalityState`](Sources/KittyCore/StateMachine/CatPersonalityState.swift), and [`ActivityMonitor`](Sources/KittyCore/StateMachine/ActivityMonitor.swift) never import SwiftUI or draw anything. [`AnimationController`](Sources/KittyCore/Rendering/AnimationController.swift), [`EffectSystem`](Sources/KittyCore/Rendering/EffectSystem.swift), and [`PetView`](Sources/KittyCore/Rendering/PetView.swift) render what the engine decides.
- **No manual mood picker in release builds:** Removed manual state switching from release menus; only `Autonomous Behavior`, `Pause Behavior`, `Follow Cursor`, and `Sleep Quietly` appear in normal builds (`Test Animations` and mood-reason diagnostics are debug-only under `-DDEBUG`).
- **Behavioral rules agreed during iteration:**
  - **10 priority levels** (`IntentPriority`): `examShutdown` (100) > `directUserInteraction` (90) > `angrySulk` (80) > `alertReminder` (70) > `focusTimer` (60) > `fileHolder` (50) > `appleMusic` (40) > `typingAndMouse` (30) > `personalityValues` (20) > `randomAmbient` (10).
  - **3 cursor passes within 5s** → `happy` + purr + heart/purr effects.
  - **3 large drags away from cursor within 60s** → `angry` + 30-second sulk facing away from cursor.
  - **Pat/love while angry** → automatically soothes Kitty out of `angry` into `happy`.
  - **`Sleep Quietly` behavior** → stays sleeping through passive events until patted, dragged, or toggled off; dragging or patting wakes Kitty and lets it move again.
  - **Deterministic testing** via injectable [`PetClock`](Sources/KittyCore/StateMachine/PetClock.swift) and [`RandomSource`](Sources/KittyCore/StateMachine/RandomSource.swift).
  - **Micro-animations & fallbacks:** Layered overlays (`EffectKind`: `dust`, `speedLines`, `hearts`, `sparkles`, `zzz`, `steam`, `alertSymbol`, `musicNotes`, `purrWaves`, `groundShake`, `motionTrail`, `sweatDrop`, `rainCloud`, `redOutline`, `closedEyes`, `headphones`, `rhythmicBob`) and automatic fallbacks in [`LoadedSkin.resolvedAnimation(for:)`](Sources/KittyCore/Skins/SkinLoader.swift) if any strip is missing.

### Phase 3 — Productivity Tools & Encrypted Local Persistence
- **Screenshots ([`ScreenshotService`](Sources/KittyCore/Screenshots/ScreenshotService.swift)):** `ScreenCaptureKit` for `Select Area` (temporary selection overlay) and `Full Display` saved as PNGs to a remembered folder; checks Screen Recording authorization on demand and excludes Kitty by default.
- **Clipboard History ([`ClipboardHistoryService`](Sources/KittyCore/Clipboard/ClipboardHistoryService.swift)):** Polls `NSPasteboard.general.changeCount`, keeps last 30 text items, skips concealed/transient/auto-generated/file/binary data, memory-only by default with opt-in `CryptoKit` (`AES.GCM`) local encryption backed by macOS Keychain.
- **Hold Tray ([`FileHolderService`](Sources/KittyCore/FileHolder/FileHolderService.swift), [`DraggableHeldFileView`](Sources/KittyCore/FileHolder/DraggableHeldFileView.swift)):** Stores file references/bookmarks only (never copies, moves, or deletes originals), detects missing/stale files, accepts drag-onto-Kitty and clipboard hold, and uses drag-out to Finder/apps + `Copy Held Files to Clipboard`.
- **Focus Timer ([`FocusTimerService`](Sources/KittyCore/FocusTimer/FocusTimerService.swift)):** Defaults to 25-minute focus / 5-minute break, editable durations, cycle counter, `work` mood during focus, `alert` → `happy` on completion.
- **Reminders ([`ReminderService`](Sources/KittyCore/Reminders/ReminderService.swift)):** Local `UNUserNotificationCenter` one-time, repeating, and wellness reminders with Quiet Hours, Mute, Cancel One, and Cancel All.

### Phase 4 — Shortcuts
- **Local shortcuts ([`ShortcutService`](Sources/KittyCore/Shortcuts/ShortcutService.swift)):** Launch `.app` bundles, open URLs via macOS without fetching from Kitty, and run Apple Shortcuts by name via `Shortcuts Events` with clear local Automation permission diagnostics in [`PermissionCoordinator`](Sources/KittyCore/Permissions/PermissionCoordinator.swift).

### Phase 5 — Senses, Sound, Launch at Login, Safe-Start & Exam Safety
- **Senses:** [`TypingActivityMonitor`](Sources/KittyCore/Senses/TypingActivityMonitor.swift), [`MouseActivityMonitor`](Sources/KittyCore/Senses/MouseActivityMonitor.swift), and [`MusicActivityMonitor`](Sources/KittyCore/Senses/MusicActivityMonitor.swift).
- **Sound ([`SoundManager`](Sources/KittyCore/Sound/SoundController.swift)):** Plays 6 bundled WAVs (`meow`, `purr`, `happy`, `angry`, `alert`, `focus-break`), obeying Mute, Quiet Hours, and Focus suppression.
- **Launch at Login ([`LaunchAtLoginService`](Sources/KittyCore/App/LaunchAtLoginService.swift)):** Uses `SMAppService.mainApp` only (off by default, first-run prompt, repair/diagnostics UI).
- **Safe-Start ([`SafeStartController`](Sources/KittyCore/App/SafeStartController.swift)):** Detects incomplete exits and boots into Safe-Start mode until user restores optional senses.
- **Exam Safety ([`ExamShutdownController`](Sources/KittyCore/App/ExamShutdownController.swift)):**
  - `Hide` is temporary only (app stays running).
  - Regular `Quit Kitty` terminates the app and monitors, **but** leaves Launch at Login as configured and does not cancel previously scheduled macOS notifications.
  - **`Prepare for Exam / Interview…`** executes the 14-step shutdown: disables Launch at Login, cancels pending & removes delivered notifications, stops all timers/monitors/taps/polling/audio/animations, clears in-memory clipboard items, closes all windows, sets the local shutdown flag, and terminates.

---

## 3. Codebase Map

```text
Kitty/
├── Package.swift
├── README.md                              # Privacy summary & 17-item post-update smoke test
├── DEVELOPMENT_LOG.md                     # This decision log & customization handbook
├── scripts/
│   ├── build_app.sh                       # Compiles arm64 Kitty.app (debug / release)
│   └── run_tests.sh                       # Runs Swift Testing suite (46 tests, 8 suites)
├── Sources/
│   ├── Kitty/main.swift                   # NSApplication entry point
│   └── KittyCore/
│       ├── App/                           # AppDelegate, ExamShutdown, LaunchAtLogin, SafeStart
│       ├── Clipboard/                     # 30-item text clipboard + opt-in CryptoKit store
│       ├── FileHolder/                    # Kitty Hold Tray + drag-out view
│       ├── FocusTimer/                    # 25/5 Pomodoro service
│       ├── Movement/                      # Cursor follow, sulk facing, ambient wandering
│       ├── Permissions/                   # On-demand permission status & diagnostics
│       ├── Reminders/                     # UNUserNotificationCenter reminders & quiet hours
│       ├── Rendering/                     # AlphaHitMask, AnimationController, EffectSystem, PetView
│       ├── Resources/
│       │   ├── PlaceholderSkin/           # Built-in 10-state pixel strips + skin.json
│       │   └── Sounds/                    # Bundled WAV files
│       ├── Screenshots/                   # ScreenCaptureKit area/display capture + overlay
│       ├── Senses/                        # Typing, Mouse, and Apple Music monitors
│       ├── Settings/                      # LocalPreferences, ToolsAndSettingsView, AboutPrivacyView
│       ├── Shortcuts/                     # App/URL/Apple Shortcut launcher
│       ├── Skins/                         # SkinManifest, SkinLoader, CustomImageSkinImporter
│       ├── Sound/                         # SoundManager & KittySoundEffect
│       ├── StateMachine/                  # PetState, BehaviorIntent, MoodDecisionEngine, personality
│       └── Window/                        # PetPanel, PetPanelController, StatusItem, MenuBuilder
└── Tests/KittyTests/
    ├── Phase1Tests.swift
    ├── Phase2Tests.swift
    ├── Phase3Tests.swift
    ├── Phase4Tests.swift
    └── Phase5Tests.swift
```

**Runtime local storage on your Mac (not committed to Git):**
- User skins directory: `~/Library/Application Support/Kitty/Skins/`
- Preferences, shortcuts, placements, reminders, file-holder bookmarks: app `UserDefaults` / Application Support (`dev.kitty.desktoppet`).

---

## 4. Recipes for Future Changes

### A. Giving Kitty a New Skin

**Option 1 — Instant custom skin from a single image (no coding):**
1. Click Kitty (right-click) or the menu bar icon → **Skin → Choose Image Skin…**
2. Pick any `PNG`, `JPEG`, `WebP`, `HEIC`, or `GIF`.
3. `CustomImageSkinImporter` creates a ready-to-use 10-state skin folder under `~/Library/Application Support/Kitty/Skins/`.

**Option 2 — Hand-crafted animated sprite-strip skin:**
1. Create a folder: `~/Library/Application Support/Kitty/Skins/MyCustomSkin/`
2. Add horizontal PNG sprite strips where image width = `frameWidth * frameCount` and height = `frameHeight` with a transparent background (`RGBA`).
3. Create `skin.json` (`schemaVersion: 2`):

```json
{
  "schemaVersion": 2,
  "name": "My Custom Kitty",
  "author": "Anantyavrit",
  "frameWidth": 64,
  "frameHeight": 64,
  "fps": 8,
  "filter": "nearest",
  "animations": {
    "idle":  { "file": "idle.png",  "frameCount": 6 },
    "walk":  { "file": "walk.png",  "frameCount": 6, "effects": ["dust"] },
    "chase": { "file": "chase.png", "frameCount": 8, "effects": ["dust", "speedLines"] },
    "jump":  { "file": "jump.png",  "frameCount": 8, "effects": ["dust", "motionTrail"] },
    "sleep": { "file": "sleep.png", "frameCount": 6, "effects": ["zzz"] },
    "work":  { "file": "work.png",  "frameCount": 6 },
    "dance": { "file": "dance.png", "frameCount": 8, "effects": ["musicNotes"] },
    "happy": { "file": "happy.png", "frameCount": 6, "effects": ["hearts", "sparkles"] },
    "angry": { "file": "angry.png", "frameCount": 6, "effects": ["steam", "redOutline", "groundShake"] },
    "alert": { "file": "alert.png", "frameCount": 4, "effects": ["alertSymbol"] }
  },
  "effectAnchors": {
    "zzz": { "x": 46, "y": 10 },
    "hearts": { "x": 44, "y": 10 },
    "steam": { "x": 32, "y": 8 }
  }
}
```

- **Tips:**
  - Use `"filter": "nearest"` for crisp pixel art, or `"linear"` for smooth painted/illustrated art.
  - Only `"idle"` is strictly required; any omitted state falls back automatically (e.g., missing `dance` uses `idle` + `headphones` + `rhythmicBob` + `musicNotes`).
  - Use **Skin → Reload Skins** from Kitty's menu to test edits live without rebuilding.
  - Security/validation check: strip filenames must stay inside the skin folder (no `../` traversal).

---

### B. Replacing or Adding Sound Effects

**To swap an existing sound without changing code:**
1. Replace any `.wav` file in [`Sources/KittyCore/Resources/Sounds/`](Sources/KittyCore/Resources/Sounds):
   - `meow.wav`, `purr.wav`, `happy.wav`, `angry.wav`, `alert.wav`, `focus-break.wav`
2. Rebuild and relaunch using the commands in Section 5.

**To add a brand-new sound effect (e.g., `stretch` or `sleepSnore`):**
1. Drop your `.wav` file into `Sources/KittyCore/Resources/Sounds/my-sound.wav` (`build_app.sh` automatically copies everything inside `Resources/Sounds/`).
2. Add a case to [`KittySoundEffect`](Sources/KittyCore/Sound/SoundController.swift) and map its `filename` (`case .mySound: return "my-sound.wav"`).
3. Trigger it from [`MoodDecisionEngine`](Sources/KittyCore/StateMachine/MoodDecisionEngine.swift) (via `BehaviorIntent.soundEffect`) or call `soundManager?.play(.mySound)`.
4. Optionally add a preview button in [`ToolsAndSettingsView`](Sources/KittyCore/Settings/ToolsAndSettingsView.swift) (`Senses & Sound` tab).
5. Run `./scripts/run_tests.sh` and rebuild.

---

### C. Adding More Movements, Ambient Behaviors, or Visual Effects

**1. Adjust speeds or cursor follow distance:**
- Edit constants in [`MovementController`](Sources/KittyCore/Movement/MovementController.swift):
  - `followWalkSpeed` (`170.0`), `followChaseSpeed` (`250.0`), `strollSpeed` (`95.0`), `chaseSpeed` (`215.0`)
- Edit stopping distance in `MoodDecisionEngine.followStopDistance`.
- Screen clamping and multi-display safety happen automatically inside `MovementController.step(...)` using `WindowPlacementCalculator.clampOrigin(...)`.

**2. Add a new ambient micro-behavior (e.g., `sitAndBlink` or `zoomies`) using the 10 existing states:**
1. Add the case to [`AmbientBehaviorKind`](Sources/KittyCore/StateMachine/BehaviorIntent.swift) and map its base `petState` + `isDisruptive`.
2. Add its weight, cooldown, and duration in [`MoodDecisionEngine`](Sources/KittyCore/StateMachine/MoodDecisionEngine.swift).
3. Attach particle/motion overlays via [`EffectSystem`](Sources/KittyCore/Rendering/EffectSystem.swift) and frame-level motion in [`PetView`](Sources/KittyCore/Rendering/PetView.swift) / [`AnimationController`](Sources/KittyCore/Rendering/AnimationController.swift).
4. Add a deterministic test in [`Tests/KittyTests/Phase2Tests.swift`](Tests/KittyTests/Phase2Tests.swift).

**3. Add a completely new visual particle/overlay (`EffectKind`):**
1. Add a case to [`EffectKind`](Sources/KittyCore/Rendering/EffectSystem.swift) and an optional `EffectColor`.
2. Update `EffectSystem` emission/particle step rules and render the particle/overlay inside [`PetView`](Sources/KittyCore/Rendering/PetView.swift).
3. Optionally reference its `rawValue` string inside any skin's `"effects": [...]` array in `skin.json`.

**4. Add a brand-new core `PetState` (beyond the current 10):**
1. Add the case to [`PetState`](Sources/KittyCore/StateMachine/PetState.swift).
2. Add a built-in strip in `Sources/KittyCore/Resources/PlaceholderSkin/` and register it in `PlaceholderSkin/skin.json`.
3. Define a missing-strip fallback for it in [`LoadedSkin.resolvedAnimation(for:)`](Sources/KittyCore/Skins/SkinLoader.swift).
4. Wire intent resolution in `MoodDecisionEngine` and rendering polish in `AnimationController` / `PetView`.
5. Update `SkinValidation` and `Phase2Tests` suites.

---

## 5. Development Workflow (Build, Test, Publish)

```bash
cd /Users/anantyavrit/Kitty

# 1. Run all 46 automated tests
./scripts/run_tests.sh

# 2. Build debug (includes developer diagnostics) or release app
./scripts/build_app.sh debug
./scripts/build_app.sh release

# 3. Relaunch Kitty.app cleanly after rebuilding (avoid pkill, which triggers Safe-Start recovery)
osascript -e 'tell application id "dev.kitty.desktoppet" to quit' || true
sleep 1
open /Users/anantyavrit/Kitty/build/Kitty.app

# 4. Push changes to GitHub
git status
git add .
git commit -m "Describe your change"
git push
```

- **GitHub Repository:** https://github.com/Anantyavrit/Kitty (`main` branch)
