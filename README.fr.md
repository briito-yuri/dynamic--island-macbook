# Dynamic Island Mac

[English](README.md) | [Português](README.pt.md) | [Deutsch](README.de.md) | **Français**

Un panneau compact en haut de l'écran macOS pour suivre vos sessions d'agents IA actives, partager des fichiers et accéder au mixeur audio, à l'agenda et à la météo sans changer de fenêtre. Il épouse l'encoche caméra sur les MacBook compatibles et se place au centre en haut de l'écran sur les autres Mac.

[Télécharger l'installateur macOS](https://github.com/briito-yuri/dynamic--island-macbook/releases/latest)

![Dynamic Island Mac affichant un projet en cours et sa tâche imbriquée](docs/images/liquid-glass-frosted.png)

## Pourquoi j'ai construit ce projet

Travailler avec plusieurs agents IA en parallèle (Codex et Antigravity) obligeait à changer constamment de fenêtre rien que pour vérifier l'avancement d'une tâche, glisser un fichier depuis le Finder ou baisser le volume d'un onglet du navigateur. J'ai créé Dynamic Island Mac pour garder ce contexte visible en haut de l'écran — calé autour de l'encoche du MacBook ou centré sur les autres Mac — afin de suivre les agents, déposer des fichiers ou régler l'audio sans casser mon flux de travail.

## Utiliser l'îlot

Survolez l'îlot avec le pointeur pour le déployer. La barre compacte affiche le nombre de sessions actives.

- **Agents** affiche le projet, la tâche en cours et l'activité récente lorsqu'elle est disponible. Les sous-agents sont imbriqués sous leur parent. Si une session indique un répertoire de travail, vous pouvez l'ouvrir dans le Finder. L'app détecte localement les sessions Codex et Antigravity et peut exploiter des libellés locaux Octo pour identifier les projets. L'aperçu utilise des sessions d'exemple.
- **Fichiers** accepte les éléments glissés depuis le Finder et les partage via AirDrop, Mail ou le menu de partage macOS. Retirer un élément du panneau conserve le fichier d'origine.
- **Mixeur** règle le volume par application et affiche la source audio active, y compris les navigateurs lisant une vidéo. Apple Music et Spotify fournissent également les détails de la piste et les commandes de lecture.
- **Agenda** regroupe les événements du calendrier du jour et les minuteurs d'alarme dans le panneau.
- **Météo** affiche les conditions et prévisions d'une ville sélectionnée, avec un raccourci vers Apple Météo.

## Thèmes

Utilisez l'icône de palette dans le panneau pour basculer entre huit thèmes.

| Liquid Glass Clear | Liquid Glass Frosted |
| :---: | :---: |
| ![Liquid Glass Clear](docs/images/liquid-glass-clear.png) | ![Liquid Glass Frosted](docs/images/liquid-glass-frosted.png) |
| **Aurora** | **Graphite** |
| ![Aurora](docs/images/aurora.png) | ![Graphite](docs/images/graphite.png) |
| **Ember** | **Tide** |
| ![Ember](docs/images/ember.png) | ![Tide](docs/images/tide.png) |
| **Porcelain** | **Original** |
| ![Porcelain](docs/images/porcelain.png) | ![Original](docs/images/original.png) |

## Décisions techniques

- **Fenêtrage AppKit associé à SwiftUI déclaratif :** Des fenêtres `NSPanel` sans bordure (`Sources/Ilha.swift`) s'ancrent directement sur la zone sûre et la géométrie de l'encoche via `NSScreen` (`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`), en hébergeant des vues SwiftUI (`Sources/Panels.swift`, `Sources/Themes.swift`) pour les états compact et déployé sans perturber les applications actives.
- **Détection de sessions 100 % locale :** `Sources/Sessions.swift` lit directement sur disque les métadonnées locales de sessions Codex et Antigravity (ainsi que des libellés locaux Octo optionnels) et reconstruit la hiérarchie parent/sous-agent en mémoire. Aucune donnée de session ne quitte le Mac.
- **Routage Core Audio par application :** `Sources/AudioSupport/Audio.swift` et `Sources/AudioSupport/Mixer.swift` interrogent `kAudioHardwarePropertyProcessObjectList`, associent les processus auxiliaires XPC partagés à leur bundle `.app` parent et routent l'audio PCM par application nativement, sans pilote audio tiers.
- **Compilation universelle directe via `swiftc` et empaquetage `.pkg` :** `./build.sh` compile directement avec `swiftc -O` pour `arm64` et `x86_64` (assemblés par `lipo` pour macOS 15+, avec Liquid Glass natif sur macOS 26), et `./package.sh` génère l'installateur universel `.pkg` via `productbuild` avec son empreinte SHA-256 dans `dist/`.

## Autorisations

L'assistant demande chaque autorisation dans votre session macOS. Vous pouvez utiliser les fonctionnalités qui ne dépendent pas des accès que vous choisissez d'ignorer.

| Accès | Utilisé pour |
| --- | --- |
| Audio système | Contrôle du volume par application |
| Calendriers | Affichage des événements du jour |
| Notifications | Envoi des alarmes via macOS |
| Localisation | Choix d'une ville proche pour la météo. Vous pouvez aussi choisir une ville manuellement |
| Automatisation | Lecture et contrôle d'Apple Music et Spotify. Ouvrez les lecteurs utilisés avant la configuration |

Les données de sessions d'agents restent sur le Mac. Le panneau météo envoie uniquement des coordonnées approximatives de la ville choisie à ses fournisseurs météo.

## Installation et compilation

### Installer depuis la release

1. Téléchargez le fichier `.pkg` depuis la [dernière release](https://github.com/briito-yuri/dynamic--island-macbook/releases/latest) et ouvrez-le dans le Programme d'installation de macOS.
2. Après l'installation, ouvrez **Dynamic Island Mac** dans Applications.
3. Sélectionnez **Configurar acessos** au premier lancement pour vérifier et accorder les autorisations, ou ouvrez la configuration plus tard via l'icône d'engrenage.

L'installateur universel prend en charge les Mac Apple silicon et Intel sous macOS 15 ou ultérieur. Les effets natifs Liquid Glass nécessitent macOS 26. L'installateur actuel n'est pas notarié. Si Gatekeeper bloque le paquet, vérifiez qu'il provient bien de ce dépôt et suivez les [instructions d'Apple pour ouvrir un logiciel en toute sécurité](https://support.apple.com/en-us/102445).

### Compiler depuis les sources

Nécessite les outils de ligne de commande Xcode et le SDK macOS 26.

```bash
# Compiler pour votre Mac actuel
./build.sh

# Générer l'installateur universel (.pkg) et son empreinte SHA-256 dans dist/
./package.sh
```
