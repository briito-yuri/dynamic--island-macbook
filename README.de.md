# Dynamic Island Mac

[English](README.md) | [Português](README.pt.md) | **Deutsch** | [Français](README.fr.md)

Ein kompaktes macOS-Panel am oberen Bildschirmrand, um aktive KI-Agentensitzungen zu prüfen, Dateien zu teilen sowie Audio-Mixer, Kalender und Wetter ohne Fensterwechsel zu erreichen. Es schmiegt sich bei unterstützten MacBooks um die Kamera-Notch und sitzt auf anderen Macs mittig oben.

[macOS-Installationsprogramm herunterladen](https://github.com/briito-yuri/dynamic--island-macbook/releases/latest)

![Dynamic Island Mac mit einem laufenden Projekt und verschachtelter Aufgabe](docs/images/liquid-glass-frosted.png)

## Warum ich dieses Projekt gebaut habe

Wenn mehrere KI-Agenten parallel laufen (Codex und Antigravity), musste ich ständig zwischen Fenstern wechseln, nur um den Fortschritt einer Aufgabe zu prüfen, Dateien aus dem Finder zu ziehen oder die Lautstärke eines Browser-Tabs anzupassen. Ich habe Dynamic Island Mac gebaut, damit dieser Kontext oben am Bildschirm sichtbar bleibt — eingebettet in die MacBook-Notch oder zentriert auf anderen Macs — ohne mich aus meiner aktuellen Arbeit zu reißen.

## Bedienung

Bewege den Mauszeiger über die Insel, um sie aufzuklappen. Die kompakte Leiste zeigt die Anzahl aktiver Sitzungen an.

- **Agenten** zeigt Projekt, aktuelle Aufgabe und letzte Aktivität, sofern verfügbar. Subagenten werden unter ihrem übergeordneten Agenten eingerückt. Meldet eine Sitzung ein Arbeitsverzeichnis, lässt es sich direkt im Finder öffnen. Die App erkennt Codex- und Antigravity-Sitzungen lokal und kann lokale Octo-Labels zur Projektzuordnung nutzen. Die Vorschau zeigt Beispielsitzungen.
- **Dateien** nimmt aus dem Finder gezogene Elemente auf und teilt sie per AirDrop, Mail oder das macOS-Teilen-Menü. Beim Entfernen aus dem Panel bleibt die Originaldatei unverändert.
- **Mixer** regelt die Lautstärke pro Anwendung und zeigt die aktive Audioquelle einschließlich Browser-Videos. Apple Music und Spotify liefern zusätzlich Titelinfos und Wiedergabesteuerung.
- **Agenda** zeigt heutige Kalendertermine und Alarm-Timer direkt im Panel an.
- **Wetter** zeigt aktuelle Bedingungen und Vorhersage für eine gewählte Stadt inklusive Verknüpfung zu Apple Wetter.

## Designs

Über das Paletten-Symbol im Panel kannst du zwischen acht Designs wechseln.

| Liquid Glass Clear | Liquid Glass Frosted |
| :---: | :---: |
| ![Liquid Glass Clear](docs/images/liquid-glass-clear.png) | ![Liquid Glass Frosted](docs/images/liquid-glass-frosted.png) |
| **Aurora** | **Graphite** |
| ![Aurora](docs/images/aurora.png) | ![Graphite](docs/images/graphite.png) |
| **Ember** | **Tide** |
| ![Ember](docs/images/ember.png) | ![Tide](docs/images/tide.png) |
| **Porcelain** | **Original** |
| ![Porcelain](docs/images/porcelain.png) | ![Original](docs/images/original.png) |

## Technische Entscheidungen

- **AppKit-Fenstersteuerung kombiniert mit deklarativem SwiftUI:** Rahmenlose `NSPanel`-Fenster (`Sources/Ilha.swift`) verankern sich direkt an den `NSScreen`-Safe-Area-Werten und Notch-Grenzen (`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`) und hosten SwiftUI-Views (`Sources/Panels.swift`, `Sources/Themes.swift`) für den kompakten und erweiterten Zustand, ohne laufende Apps zu unterbrechen.
- **Rein lokale Sitzungserkennung:** `Sources/Sessions.swift` liest lokale Codex- und Antigravity-Metadaten (sowie optionale lokale Octo-Labels) direkt von der Festplatte und baut die Eltern-/Subagenten-Hierarchie im Speicher auf. Keine Sitzungsdaten verlassen den Mac.
- **Core-Audio-Routing pro Anwendung:** `Sources/AudioSupport/Audio.swift` und `Sources/AudioSupport/Mixer.swift` fragen `kAudioHardwarePropertyProcessObjectList` ab, ordnen geteilte XPC-Hilfsprozesse ihrem verantwortlichen `.app`-Bundle zu und steuern PCM-Audio pro App nativ ohne Drittanbieter-Audiotreiber.
- **Direkter `swiftc`-Universal-Build und `.pkg`-Paketierung:** `./build.sh` kompiliert direkt mit `swiftc -O` für `arm64` und `x86_64` (per `lipo` zusammengeführt für macOS 15+, mit nativem Liquid Glass ab macOS 26), und `./package.sh` erstellt per `productbuild` das universelle `.pkg` inklusive SHA-256-Prüfsumme in `dist/`.

## Berechtigungen

Die Einrichtung fragt jede Berechtigung in deinem macOS-Konto ab. Funktionen, die einen übersprungenen Zugriff nicht benötigen, bleiben weiterhin nutzbar.

| Zugriff | Verwendet für |
| --- | --- |
| Systemaudio | Lautstärkeregelung pro Anwendung |
| Kalender | Anzeige der heutigen Termine |
| Mitteilungen | Zustellung von Alarmen über macOS |
| Standort | Auswahl einer nahegelegenen Stadt fürs Wetter. Eine manuelle Stadtauswahl ist ebenfalls möglich |
| Automation | Auslesen und Steuern von Apple Music und Spotify. Öffne genutzte Player vor der Einrichtung |

Daten zu Agentensitzungen bleiben auf dem Mac. Das Wetter-Panel sendet lediglich ungefähre Koordinaten der gewählten Stadt an seine Wetteranbieter.

## Installation und Build

### Aus dem Release installieren

1. Lade die `.pkg`-Datei aus dem [aktuellen Release](https://github.com/briito-yuri/dynamic--island-macbook/releases/latest) herunter und öffne sie mit dem macOS-Installationsprogramm.
2. Öffne nach der Installation **Dynamic Island Mac** im Ordner Programme.
3. Wähle beim ersten Start **Configurar acessos**, um Berechtigungen zu prüfen und zu erteilen, oder öffne die Einrichtung später über das Zahnradsymbol.

Das universelle Installationsprogramm unterstützt Apple-Silicon- und Intel-Macs ab macOS 15. Native Liquid-Glass-Effekte erfordern macOS 26. Das aktuelle Paket ist nicht notarisiert. Falls Gatekeeper das Paket blockiert, prüfe die Herkunft aus diesem Repository und folge [Apples Anleitung zum sicheren Öffnen von Software](https://support.apple.com/en-us/102445).

### Aus dem Quellcode kompilieren

Erfordert die Xcode Command Line Tools und das macOS 26 SDK.

```bash
# Für den aktuellen Mac kompilieren
./build.sh

# Universelles Installationspaket (.pkg) und SHA-256-Prüfsumme in dist/ erstellen
./package.sh
```
