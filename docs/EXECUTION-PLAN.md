# Ausführungsplan

> Schritt für Schritt abarbeitbar, für Menschen und Coding Agents. Stand 15.12.2026.
> Grundlage: [`HANDOFF.md`](HANDOFF.md) (Rev. 2), [`REUSE-ANALYSIS.md`](REUSE-ANALYSIS.md), [`VOICE.md`](VOICE.md).
>
> **Ort jedes Schritts:**
> - `[vps]` geht auf dem Linux-Server: Dateien kopieren, Code schreiben, Doku. **Nicht** bauen, nicht testen.
> - `[mac]` braucht den Mac (Xcode 26, macOS 26): bauen, Berechtigungen, GUI, Messungen.
> - `[mensch]` braucht dich: Klicken, Zusehen, Entscheiden, Zugänge.
>
> Regel aus `CLAUDE.md`: Auf dem VPS wird nie behauptet, dass ein Build oder GUI-Test bestanden hat. Ungeprüftes steht in der Übergabe-Notiz.
>
> Abhaken: `- [ ]` → `- [x]` mit Commit-Hash.

## Phase 0: Voraussetzungen

- [ ] **0.1 `[mensch]` Mac erreichbar machen.** Den MacBook ins Tailnet bringen (es ist seit 17 h offline) und SSH-Zugang vom VPS freigeben (`ssh <user>@macbook`). Ohne das läuft alles ab Phase 1 nur in Sitzungen direkt auf dem Mac.
- [ ] **0.2 `[mac]` Werkzeuge.** `xcodebuild -version` (≥ 26), `swift --version` (≥ 6.2), `brew install xcodegen`.
- [ ] **0.3 `[mensch]` Signatur.** Entweder Apple-Development-Zertifikat + Team-ID, **oder** das Verfahren von Atd übernehmen: ein dauerhaftes lokales Zertifikat in einem eigenen Schlüsselbund, damit Berechtigungen Rebuilds überleben (`references/Atd/apps/macos/SIGNING.md`, `scripts/development-signing.mjs`). Bundle-ID festlegen (Vorschlag: `at.reflex.app`, Debug `at.reflex.app.dev`).
- [x] **0.4 `[mensch]` Zugänge.** Anthropic- und Jev-Key sind vorhanden (15.12.2026). Sie werden erst auf dem Mac eingegeben (Onboarding → Keychain), nie ins Repo und nicht auf dem VPS.

## Phase 1: Treiber übernehmen (deckt M2 zum großen Teil ab)

- [x] (8d1c8a1) **1.1 `[vps]` Vendoring Atd-Treiber.** Nach `Vendor/AtdDriver/` kopieren: `Sources/AIComputerDriverKit/`, `Sources/AIComputerDriver/`, `Sources/AtdComputerDriverCLI/` (umbenannt `ReflexDriverCLI`). Eigenes `Package.swift` (Produkte `AIComputerDriverKit`, `AIComputerDriver`, Executable `reflex-driver`; `swiftSettings` wie bei Atd: Treiber `nonisolated`). `UPSTREAM.md` mit Commit `c35e749e` und leerer Patch-Liste. MIT-Text in `THIRD_PARTY_NOTICES.md`.
- [x] (5df909b) **1.2 `[vps]` Mini-CLI `reflex-driverctl`.** Startet `reflex-driver`, schickt `hello` → `probe` → `snapshot(app)` und druckt die Elemente als Tabelle; `perform` mit `--press <index>`, `--type <text>`, `--menu "Ablage>Neu"`.
- [x] (75900e9, 98f33e7) **1.3 `[mac]` Bauen und testen.** `swift build -c release` in `Vendor/AtdDriver`, dann mit `reflex-driverctl`: Snapshot von Finder, Notizen, TextEdit; in Notizen „Neue Notiz“ drücken; in TextEdit Text einfügen; Menüpfad auslösen. Fähigkeiten aus `probe` notieren.
  Ergebnis (macOS 27.2, Xcode 27.3): alle sechs Fähigkeiten ✓ (accessibility, windowEvents, keyScope, occlusionKeepAlive, offSpaceCapture, windowServerQueries). Finder: Snapshot 70 ms, Menü „Go>Applications“ per axMenu. Notizen: „New Note“ (Toolbar-Index ~830, daher `--max 2000`) per axAction, Text landet im AXTextArea. TextEdit: Text per axText, „File>Save“ per axMenu, Datei geprüft. Zwei Patches: WindowLocator überspringt unbenannte Hilfsfenster; driverctl tippt nur in fokussierte Textrollen.
  - **Abnahme:** Die drei Apps liefern Elemente mit Rolle, Label und Frame; press, Text und Menü wirken sichtbar.
  - Hinweis: Das Terminal braucht dafür selbst die Berechtigung „Bedienungshilfen“.
- [ ] **1.4 `[vps]` Patches nachziehen**, falls 1.3 Fehler zeigt (jeweils `// REFLEX PATCH`).

## Phase 2: Gerüst, Cursor, Eingabe (M0 + M1)

- [x] (c8e35dd) **2.1 `[vps]` Paket-Gerüst.** `Package.swift` (Swift 6.2, macOS 26) mit den Targets `ReflexCore`, `Perception`, `Actuation`, `DriverHost`, `Minds`, `OverlayUI`, `InputUI`; `project.yml` (XcodeGen) mit dünnem App-Target `Reflex` (`LSUIElement`, keine Sandbox, Hardened Runtime) und eingebettetem Tool-Target `reflex-driver` in `Contents/MacOS`, nach Vorlage `references/Atd/apps/macos/project.yml`. `os.Logger` mit Subsystem `at.reflex`.
- [x] (7130e20) **2.2 `[vps]` Schnittstellen (§11).** In `ReflexCore`: `SpeechToText`, `DecisionModel`, `ReasoningModel`, dazu die Modelle `Plan`, `Step`, `Action`, `Question`, `Answers`, `Transcript`, `ModelSettings` (Anbieter, Modell-ID, Endpunkt, Schwellen pro Modell).
- [x] (d1f5e02) **2.3 `[vps]` `DriverHost`.** `DriverClient` + `DriverProcess` aus Atd adaptieren (`AICore`-Bezüge ersetzen), als `Actor`. Neustart nach Absturz, Timeouts.
- [x] (dfc19c5) **2.4 `[vps]` Vendoring Cursor.** Nach `Vendor/OCUCursor/`: `SoftwareCursorOverlay.swift`, `CursorMotionModel.swift`, `SoftwareCursorGlyphRenderer.swift`, `CursorWindowAnchor.swift` + `MouseButtonKind`. Patches: Konfiguration statt `OPEN_COMPUTER_USE_*`, nötige Typen `public`. `UPSTREAM.md` mit Commit `9cd68cd`.
- [x] (42df74a) **2.5 `[vps]` Onboarding.** Fenster, das Bedienungshilfen, Bildschirmaufnahme und Mikrofon prüft und die passenden Einstellungsseiten öffnet (Vorlagen: OCU `PermissionOnboardingApp.swift`, Atd `PermissionGuide/`).
- [x] (840888b) **2.6 `[vps]` Eingabe-Panel + Hotkeys.** `NSPanel` (nicht aktivierend, alle Spaces, über Vollbild), ⌥Space über KeyboardShortcuts, Kill-Switch ⌃⌥⎋, rechte ⌥ halten per `flagsChanged`-Monitor.
- [x] (aa65a31) **2.7 `[vps]` Status-Pille.** SwiftUI in eigenem `NSPanel` oben mittig: Statuspunkt (Farben laut §7), Text „Tätigkeit · Ziel“, Stop-Button, Bestätigen/Abbrechen-Zustand. Eigene Fenster für Screenshots markieren (Ausschluss in §8.3).
- [x] (6db09fd, cc38526, b7da415) **2.8 `[mac]` Bauen + Rechte prüfen.** `xcodegen && xcodebuild`, App starten, Onboarding durchklicken, neu bauen, prüfen, dass die Rechte bleiben.
  - **Abnahme M0:** App ohne Dock-Icon, Berechtigungen überleben einen Rebuild.
  - Ergebnis: `scripts/build-app.sh` mit Apple-Development-Identität (Team QT5FADU87P). Drei Build-Fehler, die nur macOS zeigt, behoben (`Observation`→`AppObservation`, KeyboardShortcuts 1.10.0 nicht Sendable/kein variadisches enable, `FluidAudio.WordTiming`). Kein Dock-Icon, Onboarding mit drei Rechten und zwei Schlüsseln bestätigt; nach Rebuild mit neuem cdhash (3241…→81c8…) blieben alle Rechte. Live-Checks: `reflex-smoke jev` ok (jev-1.14.0, 299 ms), `reflex-smoke claude` ok (claude-sonnet-5-5, 4,0 s, 3-Schritt-Plan).
- [ ] **2.9 `[mensch]` Sichtprüfung M1.** Hotkey öffnet Panel; Debug-Menü „Cursor-Demo“ fliegt zu einer Koordinate; Pille zeigt Demo-Zustände; Stop und ⌃⌥⎋ brechen ab.

## Phase 3: Sprache (Teil von M1)

- [x] (8cfd42b) **3.1 `[vps]` FluidAudio einbinden** (SPM, Version festpinnen). Adapter `CohereSpeechToText` (Nano, `q8`, Sprache aus Einstellungen, Modus `clean`) und `AppleSpeechToText` (SpeechAnalyzer) hinter `SpeechToText`.
- [x] (a0ebb3d) **3.2 `[vps]` `LiveTranscriber`.** Port von `references/cohere-transcribe-ui/server.py` (`LiveSession`) mit Silero-VAD aus FluidAudio: Zwischenstand alle 0,3 s, Festschreiben nach 1 s Pause, Teilung bei 20 s, Loslassen = sofort festschreiben. Parameter in den Einstellungen.
- [x] (c26419a) **3.3 `[vps]` Mikrofon.** `AVAudioEngine` mit Voice-Processing (Echo-Unterdrückung), 16 kHz mono.
- [ ] **3.4 `[mac]` Messen.** Zuerst `swift run -c release fluidaudiocli cohere-transcribe test.wav --model 2.0-nano …` in `references/FluidAudio`, dann in der App: Zeit pro Zwischenstand, Zeit bis zum festen Text, Speicher.
  - **Abnahme:** Zwischenstand < 300 ms; deutscher Satz von 3 s wird richtig erkannt.
- [ ] **3.5 `[mensch]` Gefühlsprüfung.** Fühlt es sich an wie die Spracheingabe der Claude-App? Notizen in `docs/VOICE.md`.

## Phase 4: System 1 (M3)

- [x] (d4e8f21) **4.1 `[vps]` `CandidateBuilder`.** `DriverElement[]` → ≤ 255 Kandidaten (Regel aus agent-desktop `INTERACTIVE_ROLES` + Primäraktion), Labels `e17 → "AXButton 'Neue Notiz' · Toolbar · x=812,y=44"`, eigene PID raus.
- [x] (675ddee) **4.2 `[vps]` `JevDecisionModel`.** Adapter auf `DecisionModel`: ein gebündelter Request, Fragetypen `choice`/`score`/`noul`/`box`, Bilder (Header `TypeSafe-Danger-Zone-Images`), Box-Koordinaten zurückrechnen. Unit-Tests gegen aufgezeichnete Antworten.
- [x] (17979fd) **4.3 `[vps]` `ScreenCaptureService`.** SCK, eigene Fenster ausschließen, auf ≤ 1568 px skalieren, Skalierung merken.
- [x] (b902b0c) **4.4 `[vps]` Orchestrator (ohne System 2).** State Machine aus §6.3 mit handgeschriebenem Plan; `ActionMapper` Plan-Aktion → `DriverPrimitive`; DecisionLog (JSONL, inkl. Modell-ID).
- [ ] **4.5 `[mac]` Notizen-Aufgabe mit festem Plan.**
  - **Abnahme M3:** läuft durch; Latenz pro Jev-Call im Log.

## Phase 5: System 2 (M4)

- [x] (c2efdf9) **5.1 `[vps]` `ClaudeReasoningModel`.** `plan()`/`repair()` mit festem JSON-Schema per Tool-Use, Validierung + ein Retry. Modell-ID aus den Einstellungen.
- [x] (d8218f5) **5.2 `[vps]` Eskalationsregeln §6.4** (Schwellen pro Modell), Bestätigung riskanter Schritte in der Pille.
- [ ] **5.3 `[mac]` Benchmark-Aufgaben 1–8 (§10).**
  - **Abnahme M4:** Erfolg, Dauer, Anzahl der Jev- und Claude-Calls und Eskalationsgründe pro Aufgabe in `docs/BENCHMARKS.md`.

## Phase 6: Feinschliff (M5)

- [x] (cf132a0) **6.1 `[vps]`** Einstellungen (Modelle pro Rolle, Hotkeys, Schwellen, App-Sperrliste), Verlauf.
- [x] (28fcb50) **6.2 `[vps]`** Replay-Tool: DecisionLog gegen ein anderes `DecisionModel` laufen lassen.
- [ ] **6.3 `[mac]`** Abschlusstest, Testanleitung für Menschen.

## Arbeitsweise

- Pro Schritt ein Commit, pro Phase ein PR. Übergabe-Notiz nach `CLAUDE.md` (`.handoff/<task>.md`), sobald zwischen VPS und Mac gewechselt wird.
- Der VPS kann die `[vps]`-Schritte einer Phase vorziehen, aber eine Phase gilt erst nach ihrem `[mac]`-Schritt als fertig. Fehler aus dem Mac-Test fließen als Patch-Schritt zurück.
- Kritischer Pfad: **0.1 → 1.3**. Solange der Treiber auf dem Mac nicht nachweislich läuft, wird nichts darauf gestapelt, was ihn voraussetzt.
