# Kitty Desktop Pet (macOS, arm64)

Kitty is a strictly local-only personal desktop pet built for Apple Silicon (`arm64`) Macs running macOS 14 or later, using Swift, AppKit, and SwiftUI with zero third-party packages and zero network access.

## Privacy & Local-Only Architecture

- No server, analytics, telemetry, cloud sync, remote assets, or update-check requests.
- No App Sandbox helper app, launch agent, daemon, XPC service, or background process surviving after Kitty quits.
- Typing activity monitoring never reads, stores, logs, or displays key identity.
- Apple Music integration reads only play/pause state when Music is running; never track titles, artists, albums, or history.
- Clipboard history is memory-only by default (last 30 text items, skipping concealed/transient/auto-generated/file/binary items); opt-in persistence encrypts locally via `CryptoKit` (`AES.GCM`) with a macOS Keychain key.
- File holding stores references only and never copies, moves, or deletes original files.
- Permissions are requested strictly on demand when enabling or using the corresponding feature; denying any optional permission disables only that feature.

## Build & Run

```bash
# Run all automated tests
/Users/anantyavrit/Kitty/scripts/run_tests.sh

# Build release Kitty.app (arm64)
/Users/anantyavrit/Kitty/scripts/build_app.sh release

# Launch Kitty.app
open /Users/anantyavrit/Kitty/build/Kitty.app
```

## Exam & Interview Safety

`Hide Kitty` is temporary hiding only and is **not** exam-safe because the app remains running. Use **`Prepare for Exam / Interview…`** from the menu bar or Settings to:

1. Disable Launch at Login (`SMAppService.mainApp`).
2. Cancel pending and remove delivered Kitty notifications.
3. Stop focus timers, clipboard monitoring, mouse monitors, typing event taps, Apple Music polling, sound playback, animation timers, and screenshot overlays.
4. Clear temporary in-memory clipboard history, close all Kitty windows/menus, set a local shutdown flag, and terminate the main process.

Complete shutdown is the safest mode for proctored sessions, though compatibility ultimately depends on the exam or interview provider's rules. Opening Kitty manually clears the shutdown flag.

## macOS Update Compatibility & Recovery

No application can guarantee compatibility with every future macOS release. Instead, Kitty uses:

- Public documented Apple APIs (`NSPanel`, `ScreenCaptureKit`, `SMAppService.mainApp`, `UNUserNotificationCenter`, `AVAudioPlayer`, `CryptoKit`, `CGEventTap`).
- Independent graceful fallbacks for every optional permission and skin asset.
- Versioned local migrations for preferences, placement, skins, shortcuts, reminders, and file-holder data.
- **Safe-Start Recovery:** If Kitty exits abnormally, the next launch automatically enters Safe-Start mode (pausing optional monitors, Music polling, sound, and clipboard monitoring) until restored in **Senses & Sound**.
- Login-item status re-check on every launch with a **Repair Login Item** action.

## Post-Update Smoke-Test Checklist

Run `/Users/anantyavrit/Kitty/scripts/run_tests.sh` and verify each item after macOS updates:

1. **Normal launch:** `Kitty.app` launches with no permission prompts and no Dock icon.
2. **Pet rendering:** Transparent sprite renders crisply with `idle` breathing and micro-animations.
3. **Non-activating behavior:** Clicking or dragging Kitty never steals keyboard focus from the active app.
4. **All Spaces behavior:** Kitty follows across Spaces and full-screen auxiliary spaces where macOS permits.
5. **Menu-bar and context menus:** Status-bar menu and Kitty right-click menu open and reflect live state without manual mood lists in release builds.
6. **Movement and state transitions:** Follow Cursor walk/chase/stop, 3-pass happy/purr, 3-drag angry sulk, pat/love soothe, and Sleep Quietly wake-on-pat/drag.
7. **Clipboard history:** Text copies capture up to 30 items, deduplicate, skip concealed/transient/file items, and support Copy/Delete/Pause/Clear/opt-in CryptoKit persistence.
8. **File holder and drag-out:** Hold from clipboard, drag onto Kitty, drag out to Finder, Copy Held Files to Clipboard, and missing-file detection.
9. **Screenshot capture:** Select Area and Full Display save PNGs to the chosen folder while excluding Kitty by default.
10. **Focus timer:** Start/Pause/Resume/Reset, cycle count, editable durations, `work` mode, and completion alert/notification.
11. **Local notifications:** One-time, repeating, and wellness reminders respect mute and quiet hours.
12. **App and URL shortcuts:** Launch selected `.app` and open URLs via macOS without network fetching.
13. **Apple Shortcuts:** Run shortcut by name via `Shortcuts Events` and verify Automation error handling if denied.
14. **Music detection:** Playing Apple Music triggers `dance` with headphones; pausing exits `dance`; no track metadata read.
15. **Sounds and quiet hours:** Bundled sound effects play when unmuted outside quiet hours and silence immediately on Mute or Quiet Hours.
16. **Launch at Login:** `SMAppService.mainApp` status reports accurately and toggles without helper processes.
17. **Exam/Interview Shutdown:** Confirmation executes full 14-step cleanup, terminates Kitty (`pgrep -x Kitty` returns nothing), disables Launch at Login, and clears flag on manual reopen.
