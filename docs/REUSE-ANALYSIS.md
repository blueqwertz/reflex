# Wiederverwendungs-Analyse: was wir übernehmen, was wir selbst bauen

> Stand 15.12.2026. Geprüft wurden die Klone in `references/` (nicht getrackt, holen mit `scripts/fetch-references.sh`).
> Upstream-Stände: Atd `c35e749e` · open-computer-use `9cd68cd` · Peekaboo `6708073` · AXorcist `192906f` · agent-desktop `e0f9adf` · Spit `95a8a05`.
> Grundlage ist das Lesen des Codes. Gebaut wurde nichts (die Analyse lief auf Linux, nicht auf einem Mac).

## Ergebnis in drei Sätzen

1. **Wahrnehmung und Ausführung schreiben wir nicht selbst.** Den Computer-use-Treiber von Atd (`AIComputerDriver` + `AIComputerDriverKit`, ~3.700 Zeilen, MIT, nur Apple-Frameworks) übernehmen wir 1:1 als eigenen Hilfsprozess. Er liefert einen **strukturierten** AX-Snapshot und führt genau die Aktionsarten aus, die unser Plan-Schema braucht.
2. **Den virtuellen Cursor übernehmen wir 1:1 aus open-computer-use** (`SoftwareCursorOverlay` + `CursorMotionModel` + Glyph-Renderer + `CursorWindowAnchor`, ~3.100 Zeilen, MIT). Diese Dateien hängen bis auf einen kleinen Enum nicht am Rest des Kits.
3. **Selbst bauen wir nur das Verbindungsstück:** Orchestrator, CandidateBuilder, die Clients für Jev und Claude, die Status-Pille, das Eingabe-Panel und den App-Rahmen. Das sind geschätzt 2.500–3.500 Zeilen.

## 1. Bewertung je Projekt

### Atd (MIT, Swift-Shell + TypeScript-Agent): **Hauptlieferant**

Der native Teil (`apps/macos`, ~196k Zeilen Swift) ist ein eigenes SwiftPM-Paket mit sauber getrennten Targets.

| Bestandteil | Zeilen | Übernahme | Warum |
|---|---|---|---|
| `AIComputerDriverKit` | ~980 | **1:1** | Festes, Codable-Protokoll ohne Abhängigkeiten: `snapshot`, `perform`, `capture`, `cancel`, `probe`. `DriverElement` hat `index`, `parentIndex`, `role`, `subrole`, `identifier`, `label`, `value`, `enabled`, `focused`, `frame` (globale Punkte), `actions`, `settableAttributes`. Das ist fast wörtlich das Kandidaten-Format, das Jev braucht. |
| `AIComputerDriver` | ~2.700 | **1:1** | Engine: AX lesen (`AXSnapshotBuilder`), AX-Aktionen, Menüpfade (`AXMenuResolver`), Text schreiben, Scrollen, CGEvent-Rezepte für Maus/Tastatur/Drag, SkyLight-Brücke für Eingaben im Hintergrund, Occlusion-Keep-Alive, Off-Space-Capture. Läuft pro PID auf einer eigenen seriellen Queue. Hängt nur an Apple-Frameworks. |
| `AtdComputerDriverCLI` | 6 | **1:1** (umbenennen) | `main.swift`, die den Treiber über stdin/stdout laufen lässt. Bei uns: `reflex-driver`, eingebettet in `Contents/MacOS`, damit es die TCC-Rechte der App erbt. |
| `AIShell/Computer/Engines/Driver/DriverClient.swift` + `DriverProcess.swift` | ~390 | **adaptieren** | Host-Seite: Prozess starten, Frames schreiben, Antworten per ID zuordnen, Timeouts, Neustart nach Absturz. Importiert `AICore` nur für Kleinigkeiten (Logging, Typen). Diese Bezüge werden ersetzt. |
| `DriverPrimitive` (Teil des Kits) | – | 1:1 | `axAction(press/pick/confirm/…)`, `axSetValue`, `axInsertText`, `axFocus`, `axMenu(path:)`, `axScroll`, `pointer`, `scroll`, `keys(chord:)`, `text`, `drag`. Deckt `press`, `type`, `set_value`, `key`, `scroll` und `menu` aus §6.2 im Handoff direkt ab. Für `open_app` und `open_url` reicht `NSWorkspace`, das ist trivial. |
| `AIShell/Hotkeys/ModifierTapMonitor.swift`, `CarbonHotKeys.swift` | ~980 (Ordner) | **Referenz** | Zeigt, wie man reine Modifier-Tasten (z. B. rechte ⌥) global per `flagsChanged`-Monitor erkennt. Das ist die Antwort auf die offene **(prüfen)**-Frage zu Push-to-talk in §7. |
| `AIShell/PermissionGuide/*` | ~740 | **Referenz/teilweise** | Anleitung für die Berechtigungen und Erkennung „veralteter“ TCC-Rechte nach einem Rebuild (`StaleGrantRecovery`). Stolperfalle §8.1. |
| `AIShell/Island/*` (Status-Pille à la Dynamic Island) | ~18.000 | **nein** | Optisch genau unsere Idee, aber eng mit Atds Karten, Aufnahme und Web-UI verwoben. Unsere Pille ist klein, die schreiben wir selbst (Optik dort abschauen: `IslandWorkingGlow`, `IslandLoadingGlow`, `IslandSpinnerView`). |
| `AIShell/Computer/Pointer/*` | ~1.200 | nein | Atds eigener Cursor hängt an `AICore`. Der von open-computer-use ist besser isoliert, siehe unten. |
| Agent-Service (TypeScript), Web-UI, Plugins, Chrome | – | nein | Anderer Stack, andere Laufzeit. |

### open-computer-use (MIT, Swift): **Cursor 1:1, sonst Referenz**

`OpenComputerUseKit` ist eine vollständige Computer-use-Bibliothek (~31k Zeilen inkl. Tests): Snapshot, Klick, Tippen, Screenshot, Eingaben im Hintergrund über SkyLight, Cursor-Overlay und MCP-Server.

| Bestandteil | Zeilen | Übernahme | Warum |
|---|---|---|---|
| `SoftwareCursorOverlay.swift`, `CursorMotionModel.swift`, `SoftwareCursorGlyphRenderer.swift`, `CursorWindowAnchor.swift` | ~3.100 | **1:1** | Gleitender Cursor mit Bewegungsmodell (nachgebaut aus Codex Computer Use) und Klick-Animation. Die Dateien greifen auf **keine** Service-, Snapshot- oder Locked-Use-Typen zu. Von außerhalb brauchen sie nur `MouseButtonKind` (kleiner Enum aus `InputSimulation.swift`, wird mitkopiert). Einzige Anpassung: Die Steuerung über `OPEN_COMPUTER_USE_*`-Umgebungsvariablen wird durch eine kleine Konfiguration ersetzt, und `VisualCursorTarget` wird öffentlich gemacht. |
| `ComputerUseService` als Ganzes | ~2.850 | nein | Gibt fertig **gerenderten Text für LLMs** zurück (`ToolCallResult`). Die strukturierten Elemente (`ElementRecord`) sind `internal`. Für Jev bräuchten wir einen Fork, der Interna öffentlich macht. Außerdem zieht das Paket Locked-Use, einen C-Target (`bsm`) und libwebp mit. Der Atd-Treiber liefert dasselbe sauberer. |
| `docs/click-outcomes.md`, `set-value-verification.md`, `macos-snapshot-geometry.md`, `tree-budget.md`, `password-fields.md` | – | **Referenz** | Sehr gute, konkrete Notizen zu Stolperfallen. Pflichtlektüre für M2. |
| `PermissionOnboardingApp.swift` | ~1.400 | Referenz | Onboarding-Fenster für Bedienungshilfen und Bildschirmaufnahme (M0). |

### Peekaboo (MIT): **nur Referenz**

Bestätigt die Entscheidung aus dem Handoff (§2). `Core/PeekabooVisualizer` (~3.100 Zeilen) wäre ein Paket für sich, hängt aber an `PeekabooFoundation` und `PeekabooProtocols`. Gegenüber dem Cursor aus open-computer-use bringt es nichts Zusätzliches, was das MVP braucht. Für später interessant: `ClickAnimationView`, `ElementHighlightView`, `VisualizerDesign` (Liquid-Glass-Werte).

### AXorcist (MIT): **voraussichtlich nicht mehr nötig**

Im Handoff als AX-Bibliothek gesetzt. Der Atd-Treiber bringt seine eigene, schlankere AX-Schicht mit, inklusive Menüpfaden, Text schreiben und Scrollen. Zwei AX-Schichten wären doppelter Code. AXorcist bleibt nur als Option, falls wir **AX-Observer** für das Warten nach einer Aktion brauchen (§8.6). Der Atd-Treiber nutzt keine AX-Observer. → **Entscheidung nötig, siehe §5.**

### agent-desktop (Apache-2.0, Rust): **nur Referenz**

Kein Swift, macOS-Teil allein ~64k Zeilen Rust. Einbinden widerspricht §3. Lesenswert für den CandidateBuilder:
- `crates/core/src/tree/roles.rs`: Liste `INTERACTIVE_ROLES` + Regel „interaktiv = Rolle in der Liste **oder** bietet eine Primäraktion an“.
- `crates/core/src/actionability/*`: Prüfungen vor einer Aktion (sichtbar, stabil, nicht verdeckt, empfängt Events). Gute Vorlage für Vorbedingungen, die wir ohne Jev-Call lokal prüfen können.
- `crates/core/src/refs/*`: Wie man Element-Referenzen über Snapshots hinweg stabil hält.

### Spit (MIT, Swift): **kleine Referenz**

`LiveSpeechRecognizer.swift` (SFSpeechRecognizer + AVAudioEngine, ~185 Zeilen) und `HotkeyManager.swift` (Modifier-Tasten per `flagsChanged`/CGEventTap). Die Spracherkennung taugt als Fallback-Vorlage. Wir wollen auf macOS 26 aber `SpeechAnalyzer`, und das nutzt keines der Projekte. Diesen Teil (~150 Zeilen) schreiben wir selbst.

## 2. Zuordnung: Handoff-Modul → Quelle

| Modul (Handoff §4) | Quelle | Art | Eigener Anteil |
|---|---|---|---|
| `Perception/AXSnapshotService` | Atd `AIComputerDriver` (`snapshot`) | 1:1 | – |
| `Perception/ScreenCaptureService` | eigener SCK-Code (~150 Z.), Off-Space-Fallback über Atd `capture` | teils 1:1 | Eigene Fenster ausschließen, auf ≤1568 px skalieren |
| `Perception/CandidateBuilder` | **eigen**, Rollenliste aus agent-desktop | Verbindungsstück | ~300 Z. |
| `Actuation/ActionExecutor` | Atd `AIComputerDriver` (`perform` + Primitive) | 1:1 | Mapping Plan-Aktion → Primitive (~150 Z.) |
| `Actuation` CGEvent-Fallback | Atd `Events/*Recipes` (im Treiber) | 1:1 | – |
| `Actuation` open_app / open_url | `NSWorkspace` | trivial | ~40 Z. |
| Host ↔ Treiber | Atd `DriverClient` + `DriverProcess` | adaptieren | `AICore`-Bezüge ersetzen |
| `OverlayUI/VirtualCursorView` | open-computer-use Cursor | 1:1 | Konfig statt Env-Vars |
| `OverlayUI/StatusPill` | **eigen**, Optik nach Atd-Island | Verbindungsstück | ~300 Z. |
| `InputUI/HotkeyService` | KeyboardShortcuts (SPM) + Modifier-Monitor nach Atd/Spit | Paket + Referenz | ~100 Z. |
| `InputUI/CommandPanel` | **eigen** | Verbindungsstück | ~150 Z. |
| `InputUI/VoiceService` | **eigen** (SpeechAnalyzer), Spit als Fallback-Vorlage | Verbindungsstück | ~150 Z. |
| `Minds/System1Client` (Jev) | **eigen** (URLSession) | Verbindungsstück | ~300 Z. |
| `Minds/System2Client` (Claude) | **eigen** (URLSession, Tool-Use) | Verbindungsstück | ~300 Z. |
| `ReflexCore/Orchestrator` | **eigen** | **Kern** | ~600 Z. |
| Onboarding / Berechtigungen | Referenz: open-computer-use `PermissionOnboardingApp`, Atd `PermissionGuide` | adaptieren | ~200 Z. |
| DecisionLog, Keychain, Settings | **eigen** | Verbindungsstück | ~250 Z. |

## 3. Zielbild „aus einem Guss“

```
Reflex.app
├─ Contents/MacOS/Reflex            ← unsere App (SwiftUI, LSUIElement)
│    ReflexCore · Minds · InputUI · OverlayUI · Perception(Candidate/SCK)
│    DriverHost  ──────────── stdin/stdout, Längen-präfixierte JSON-Frames ──┐
└─ Contents/MacOS/reflex-driver     ← Atd-Treiber 1:1 (eigener Prozess)    ◄─┘
     AX-Snapshot · AX-Aktionen · CGEvent/SkyLight · Off-Space-Capture
```

Der Treiber als eigener Prozess hat zwei Vorteile: Ein Absturz in privaten SkyLight/AX-Aufrufen reißt die App nicht mit (der Host startet ihn neu), und er erbt die TCC-Rechte, weil die App ihn direkt startet. Der Overhead über stdin/stdout ist im Bereich von Millisekunden und spielt neben ~100 ms pro Jev-Call keine Rolle.

### Vendoring-Regeln

- Übernommener Code liegt unter `Vendor/<Projekt>/` als lokales SPM-Paket, **unverändert bis auf markierte Patches** (`// REFLEX PATCH: …`).
- `Vendor/<Projekt>/UPSTREAM.md` hält Repo, Commit und Liste der Patches fest. `THIRD_PARTY_NOTICES.md` enthält die MIT-Texte (Atd, open-computer-use).
- Atd und open-computer-use liegen nicht als SPM-Paket im Repo-Root (Atd: `apps/macos/Package.swift`; OCU: Root-Paket mit Locked-Use- und libwebp-Ballast). Deshalb kopieren wir die Dateien, statt sie als Remote-Abhängigkeit einzubinden.

## 4. Risiken

| Risiko | Einschätzung | Gegenmaßnahme |
|---|---|---|
| Private SkyLight-Symbole im Atd-Treiber | Werden zur Laufzeit per `dlopen`/`dlsym` geladen und sind optional (`nil`, wenn nicht vorhanden); welche Wege dann noch gehen, meldet der Treiber über `probe`/Fähigkeiten. Für eine nicht im App Store vertriebene App unkritisch. | Treiber-`probe` beim Start, Fähigkeiten loggen. |
| Swift-Einstellungen | Atd nutzt `defaultIsolation(MainActor)` für App-Targets, den Treiber aber bewusst `nonisolated`. OCU nutzt Swift 6.2. | Vendor-Pakete behalten ihre eigenen `swiftSettings`. |
| Upstream entwickelt sich weiter | Beide Projekte sind sehr aktiv (Commits vom 12.12.2026). | Fester Commit in `UPSTREAM.md`, Updates bewusst per Diff. |
| Nicht verifiziert | Alles hier stammt aus dem Lesen des Codes. Ob die Teile auf macOS 26 mit Xcode 26 sauber bauen, ist **ungeprüft**. | M0/M2 auf dem Mac: zuerst den Treiber allein bauen und mit `snapshot` gegen Finder testen. |

## 5. Offene Entscheidungen für dich

1. **AXorcist streichen?** Empfehlung: ja, solange der Atd-Treiber reicht. Spart eine Abhängigkeit samt Commander.
2. **Handoff anpassen:** §3 (Bausteine) und §4 (Architektur) auf „Atd-Treiber als Hilfsprozess + OCU-Cursor“ umstellen. Ich habe das Handoff bewusst noch nicht geändert.
3. **Status-Pille:** selbst bauen (Empfehlung) oder Teile der Atd-Island herauslösen (aufwendig, ~18k Zeilen mit vielen Abhängigkeiten).

## 6. Vorgeschlagene Reihenfolge (ersetzt M0–M2 teilweise)

1. `Vendor/AtdDriver` anlegen, `reflex-driver` bauen, mit einem Mini-CLI `snapshot`/`perform` gegen Finder, Notizen und TextEdit testen (**deckt die Abnahme von M2 fast vollständig ab**).
2. `Vendor/OCUCursor` anlegen, Demo-Flug zu einer Koordinate (M1).
3. App-Gerüst (XcodeGen, Signatur, Onboarding) und `DriverHost` (M0).
4. Danach erst die eigenen Teile: CandidateBuilder → System1Client → Orchestrator → System2Client.
