# Dynamic Island Mac

**English** | [Português](README.pt.md) | [Deutsch](README.de.md) | [Français](README.fr.md)

A small macOS panel at the top of your screen for checking active AI agent sessions, sharing files, and reaching your audio mixer, calendar, and weather without switching windows. It fits around the camera notch on supported MacBooks and sits at the top center on other Macs.

[Download the macOS installer](https://github.com/briito-yuri/dynamic--island-macbook/releases/latest)

![Dynamic Island Mac showing a running project and its nested task](docs/images/liquid-glass-frosted.png)

## Why I built this

Running multiple AI agents in parallel (Codex and Antigravity) meant I was constantly jumping between windows just to check task progress, drag a file out of Finder, or turn down a browser tab's audio. I built Dynamic Island Mac so that context stays visible at the top of the screen — tucked around the MacBook notch or centered on other Macs — letting me check agents, drop files, or tweak volume without breaking focus on what I am working on.

## Using the island

Move the pointer over the island to expand it. The compact bar shows the number of active sessions.

- **Agents** shows the project, current task, and recent activity when available. Subagents are nested below their parent. If a session reports a working directory, you can open it in Finder. The app detects Codex and Antigravity sessions locally and can use local Octo labels to identify projects. The preview uses sample sessions.
- **Files** accepts items dragged from Finder and shares them through AirDrop, Mail, or the macOS share menu. Removing an item from the panel keeps the original file.
- **Mixer** adjusts volume by application and shows the active audio source, including browsers playing video. Apple Music and Spotify also provide track details and playback controls.
- **Agenda** brings today's calendar events and alarm timers into the panel.
- **Weather** shows conditions and the forecast for a selected city, with a shortcut to Apple Weather.

## Themes

Use the palette icon in the panel to switch between eight themes.

| Liquid Glass Clear | Liquid Glass Frosted |
| :---: | :---: |
| ![Liquid Glass Clear](docs/images/liquid-glass-clear.png) | ![Liquid Glass Frosted](docs/images/liquid-glass-frosted.png) |
| **Aurora** | **Graphite** |
| ![Aurora](docs/images/aurora.png) | ![Graphite](docs/images/graphite.png) |
| **Ember** | **Tide** |
| ![Ember](docs/images/ember.png) | ![Tide](docs/images/tide.png) |
| **Porcelain** | **Original** |
| ![Porcelain](docs/images/porcelain.png) | ![Original](docs/images/original.png) |

## Technical decisions

- **AppKit windowing paired with declarative SwiftUI:** Borderless `NSPanel` windows (`Sources/Ilha.swift`) anchor directly to `NSScreen` safe area insets and notch bounds (`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`), hosting SwiftUI views (`Sources/Panels.swift`, `Sources/Themes.swift`) for compact and expanded states without disrupting active applications.
- **Local-only session scanning:** `Sources/Sessions.swift` reads local Codex and Antigravity session metadata (plus optional local Octo labels) straight from disk and builds parent/subagent hierarchies in memory. No session data is sent over the network.
- **Per-application Core Audio routing:** `Sources/AudioSupport/Audio.swift` and `Sources/AudioSupport/Mixer.swift` query `kAudioHardwarePropertyProcessObjectList`, resolve parent `.app` bundles for shared XPC helper processes, and route PCM audio per application natively without third-party audio drivers.
- **Direct `swiftc` universal build and `.pkg` packaging:** `./build.sh` compiles directly with `swiftc -O` for `arm64` and `x86_64` (combined with `lipo` targeting macOS 15+, with native Liquid Glass on macOS 26), and `./package.sh` builds the universal `.pkg` via `productbuild` alongside a SHA-256 checksum in `dist/`.

## Permissions

Setup requests each permission in your macOS account. You can use features that do not need access you decide to skip.

| Access | Used for |
| --- | --- |
| System audio | Per-application volume control |
| Calendars | Showing today's events |
| Notifications | Delivering alarms through macOS |
| Location | Choosing a nearby city for weather. You can also choose a city manually |
| Automation | Reading and controlling Apple Music and Spotify. Open the players you use before running setup |

Agent session data stays on the Mac. The weather panel sends approximate coordinates for the selected city to its weather providers.

## How to install & build

### Install from release

1. Download the `.pkg` from the [latest release](https://github.com/briito-yuri/dynamic--island-macbook/releases/latest) and open it in macOS Installer.
2. After installation, open **Dynamic Island Mac** in Applications.
3. Choose **Configurar acessos** on the first launch to review and grant permissions, or open setup later from the gear icon.

The universal installer supports Apple silicon and Intel Macs running macOS 15 or later. Native Liquid Glass effects require macOS 26. The current installer is not notarized. If Gatekeeper blocks the package, verify that it came from this repository and follow [Apple's instructions for opening software safely](https://support.apple.com/en-us/102445).

### Build from source

Requires the Xcode command-line tools and the macOS 26 SDK.

```bash
# Compile for your current Mac
./build.sh

# Build the universal installer (.pkg) and SHA-256 checksum in dist/
./package.sh
```
