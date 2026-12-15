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
- [x] (75900e9, 98f33e7, 2f43351) **1.4 `[vps]` Patches nachziehen**, falls 1.3 Fehler zeigt (jeweils `// REFLEX PATCH`).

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
  - CLI-Teil erledigt: deutscher 3,9-s-Clip („Öffne einen neuen Tab in Obsidian und lege eine Notiz an.") wortgenau, warm ~0,30 s pro Durchlauf, Spitzenspeicher ~470 MB. Offen: Messung in der App (Zwischenstände < 300 ms).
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

## Phase 7: Schnelle Planung

Befund (DecisionLog 15.12.2026, 13 Pläne mit `claude-sonnet-5-5`, effort `medium`, Screenshot + 80 Elemente): Planen dauert 2,6–9,1 s, Median ~3 s, bei Aufgaben von 5–9 s Gesamtzeit. Die Planung ist damit der größte Einzelposten; Jev-Schritte kosten je ~0,5–1 s. Ziel: **Planen im Median < 1,5 s, wiederholte Befehle < 0,1 s**, ohne schlechtere Pläne.

Wo die Zeit hingeht: (a) Modellwahl und Denkaufwand (Sonnet mit adaptivem Denken schreibt Denk-Tokens vor dem Tool-Call), (b) Eingabe (Screenshot ~1.500 Tokens + Systemprompt + Tool-Schema, nichts davon gecacht), (c) Ausgabe (der Plan als JSON, ~300–800 Tokens), (d) Arbeit vor dem Call (AX-Snapshot, Screenshot, TLS-Aufbau), die erst nach dem Absenden beginnt.

Hebel, in dieser Reihenfolge:
- **Schnelles Planungsmodell.** Eigene Rolle `planner`. Erster Ansatz Haiku 5.5 brachte nichts (schreibt mehr Tokens, ~200 Tokens/s wie Sonnet); gewählt wurde ein Modell auf schneller Inferenz-Hardware über OpenRouter (DeepSeek V4.1 Flash, ~400–500 Tokens/s). Sonnet bleibt `reasoning` für Reparaturen und als Rückfall, wenn der schnelle Plan ungültig ist oder der Call scheitert; Opus bleibt für schwierige Reparaturen. 
- **Prompt-Caching.** Tools + Systemprompt sind fest (≥ 512 Tokens, Mindestgröße der aktuellen Modelle), daher `cache_control` auf dem Systemblock; Zeit und Zustand stehen erst in der Nutzernachricht. Nutzung (Eingabe, Cache-Lesen, Ausgabe) ins Log.
- **Weniger Eingabe.** Screenshot beim ersten Plan abschaltbar (`planScreenshot`), Reparaturen behalten ihn; Elementliste begrenzt.
- **Vorarbeit beim Öffnen des Panels.** Sobald ⌥Space oder rechte ⌥ das Panel öffnet: TLS-Verbindung zur API vorwärmen und den Kontext (Vorderste App, AX-Umriss, Screenshot) vorab erfassen; der Plan-Call nimmt ihn, wenn er < 10 s alt ist und dieselbe App vorne ist.
- **Plan-Cache.** Erfolgreich ausgeführte Pläne ohne `irreversible`-Schritt werden unter (normalisierte Anfrage, vorderste App) gespeichert; derselbe Befehl läuft dann ohne Modell-Call. Jev prüft jeden Schritt wie sonst; scheitert ein Plan aus dem Cache, fliegt er raus und es wird neu geplant.
- Später, falls nötig: Plan streamen und den ersten Schritt (meist `open_app`) starten, bevor der Rest da ist; Fast Mode (nur Opus, teuer) nicht.

- [x] (7b763c4) **7.1 `[mac]` Plan-Bench.** `reflex-smoke planbench`: feste Anfragen mit Kontexten (Benchmark §10 + echte Befehle aus dem Log), Varianten abwechselnd, je Variante Median/p90 der Zeit, Tokens (inkl. Cache-Lesen), gültige Pläne, Pläne nebeneinander zum Vergleich. Baseline: Sonnet `medium` wie heute.
- [x] (c0f0661) **7.2 `[vps]` Claude-Adapter:** Parameter `thinking` (adaptive/disabled), `cache_control` auf dem Systemblock, Nutzung pro Call ins Log.
- [x] (ffd71d9) **7.3 `[vps]` Rolle `planner`** in Einstellungen, Orchestrator plant mit `planner` und fällt auf `reasoning` zurück; Einstellungsfenster; Tests. Geändert nach Messung: Standard ist nicht Haiku (nicht schneller als Sonnet), sondern DeepSeek V4.1 Flash (1214) über OpenRouter mit neuem Adapter für OpenAI-kompatible Endpunkte (OpenRouter, Cerebras, Groq). Riskante Anfragen (Senden, Löschen, Zahlen …) und Pläne mit `irreversible`-Schritt plant Sonnet.
- [x] (ffd71d9) **7.4 `[vps]` `planScreenshot`** und Elementgrenze für den ersten Plan, Standard nach Messung aus 7.1: aus.
- [x] (ffd71d9) **7.5 `[vps]` Vorarbeit beim Panel-Öffnen:** API-Verbindung vorwärmen, Kontext vorab erfassen und wiederverwenden.
- [x] (ffd71d9) **7.6 `[vps]` Plan-Cache** mit Tests (Treffer, Fehlschlag löscht, kein Cache bei `irreversible`).
- [x] **7.7 `[mac]` Messung nachher.** Plan-Bench alt gegen neu im selben Lauf, Ergebnis in `docs/BENCHMARKS.md`.
  - **Abnahme:** Median Planen < 1,5 s, kein Rückgang bei gültigen Plänen auf dem Bench.
  - Ergebnis: Median 3,70 s → 1,08 s, p90 5,50 s → 2,46 s, 18/18 gültig, Checks 18/18 (Details `docs/BENCHMARKS.md`). Offen: Wirkung von Vorabruf und Plan-Cache in der App, OpenRouter-Schlüssel im Onboarding eintragen.

## Phase 8: Anbieter verbinden

Ziel: Im Onboarding beliebig viele Anbieter verbinden (Anthropic, OpenAI, OpenRouter, Google Gemini, Groq, Cerebras, dazu Jev); in den Einstellungen wählt man pro Rolle (Planer, System 2, schwierige Reparaturen) ein Modell aus allen verbundenen Anbietern.

- [x] **8.1 `[vps]` Anbieterkatalog** (`ProviderCatalog`): Anbieter sind Daten (Schlüssel, API-Art, Endpunkt, Modell-Liste, Schlüssel-Link, Rollen, Vorschläge, Startparameter). `ModelFactory` wählt den Adapter nach API-Art, nicht nach Anbieter-ID. Neue Schlüssel: OpenAI, Gemini, Groq.
- [x] **8.2 `[vps]` Modell-Listen laden** (`ProviderModels`, `GET /models`), gespeichert in `knownModels`; Auswahl je Rolle nur aus verbundenen Anbietern. Tests.
- [x] **8.3 `[mac]` Onboarding und Einstellungen:** Abschnitt „Anbieter verbinden" mit Link zum Schlüssel; fertig erst mit Jev und mindestens einem Sprachmodell-Anbieter. Einstellungen: pro Rolle Anbieter, Modell-ID frei oder aus Vorschlägen, „Modelle laden".
  - Offen `[mensch]`: in der App durchklicken (Schlüssel eintragen, Modelle laden, Planer wechseln).

## Phase 9: Rückmeldungen aus dem ersten Alltagstest (2026-12-15/16)

- [x] (2b09700) **9.1 Stop und Kill-Kombi** beenden den Task: ein abgebrochener Modell-Call (`URLError.cancelled`) zählt nicht als Planer-Fehler, kein Rückfall auf System 2, keine Reparatur.
- [x] **9.2 Stop bei „Rückfrage"/Fehler:** der Task ist dann schon fertig; Stop und Kill-Kombi blenden die Pille aus. Die Rückfrage verschwindet nach 20 s von selbst.
- [x] (12d60ca) **9.3 Pille:** festes Fenster, Breite federt, Text schiebt sich ein, Punkt pulsiert nur. Während System 2 plant oder repariert, wechseln die Begriffe alle 2–3 s („Überlege…", „Wäge ab…", …).
- [x] (9afb2d5) **9.4 Cursor:** 66 statt 88 pt, leichter Schatten; liegt direkt über dem Zielfenster (auch wenn die App im Hintergrund ist) statt über allem.
- [x] (9afb2d5) **9.5 Gedächtnis** (`AgentMemory`, `memory.json`): eine Reparatur kann eine Lehre mitliefern (`lesson`), gespeichert wenn der Task gelingt; „merk dir …" landet über `Plan.remember`. Passende Notizen gehen in jeden Plan- und Reparatur-Prompt. Einstellungen → Gedächtnis: an/aus, ansehen, löschen.
- [x] **9.6 Diktat bereinigen:** vor dem Absenden korrigiert ein schnelles Modell (Standard: das Planer-Modell mit kurzem Timeout) falsch erkannte Namen und Domains („oif.at" → „orf.at"), mit laufenden Apps und Gedächtnis-Notizen als Hinweis. Antworten oder Umformulierungen werden verworfen. Echttest DeepSeek V4.1 Flash: 5/5 korrekt, 0,4–1,0 s.
- [x] **9.7 Eingabefeld:** Live-Text blendet neue und geänderte Wörter weich ein, pulsiert während der Bereinigung; ab der zweiten Zeile wächst das Feld weich nach unten (Icon und erste Zeile bleiben), bis 5 Zeilen, dann scrollt es.
- [x] **9.8 Mehr Jev:** jeder Erfolgscheck (Nachbedingung) bekommt standardmäßig ein Bildschirmfoto, nicht nur bei dünnem AX-Baum (Einstellung „Erfolg jedes Schritts auch am Bildschirmfoto prüfen").
- [x] **9.11 Stop/Kill sofort:** HTTP-Anfragen (Jev, Planer, Claude) werden beim Stop wirklich abgebrochen (vorher lief jede Anfrage zu Ende); die Pille zeigt sofort „Gestoppt", späte Meldungen des alten Tasks werden verworfen, der Treiber wird beendet (laufende Eingabe endet mit), ein neuer Task kann sofort starten.
- [x] **9.12 „Fehler: orf.at ist bereits geöffnet":** Jev sagte `next = done` mit 0,93, die zusammengesetzte Nachbedingung aber nur 0,55 → Warten, Eskalation; die Reparatur erkannte „Ziel erreicht", hatte aber nur `abort`. Jetzt: `done` ≥ 0,85 bei Nachbedingung ≥ 0,45 zählt als erledigt; Reparatur kann `done` melden (Erfolg); Planer-Regel: eine Nachbedingung = ein sichtbarer Fakt (Adressleiste, Fenstertitel).
- [x] (dbf7010) **9.13 Keine Repairs mehr? Weiter versuchen:** statt „Fehler: Aktion nicht ausführbar (3 Repairs)" fragt die Pille „Weiter versuchen / Aufhören"; verweigerte AX-Wege (Chrome-Scroll, WhatsApp-Text) laufen über Ereignisse.
- [x] (68cac49) **9.14 Generieren und Anzeigen:** Schritte `generate` (Modell schreibt aus dem Fensterinhalt, z. B. Zusammenfassung) und `show` (Antwort in der Pille, die dafür wächst).
- [x] (ce3cabf) **9.15 Erfolgscheck:** Jev bekommt zusätzlich „Hat der Schritt gewirkt?"; stark ja oder `next = done` ≥ 0,9 zählt, solange die Nachbedingung nicht fast 0 ist.
- [x] (d18039c) **9.16 Tippen/Enter:** Chromium/Electron bekommen Tastatur-Ereignisse statt AX-Text (Omnibox nahm Text an, Enter tat nichts; Google-Suchfeld ignorierte ihn); ein `\n` am Ende drückt Return.
- [x] (9f2ab70) **9.17 Direkte Antworten:** Fragen ohne Aktion (Jev ≥ 0,9) werden unter dem Eingabefeld gestreamt beantwortet (OpenRouter mit Websuche); Abschnitt abgesetzt (Linie, Tönung, „Antwort"-Label, kleinere Schrift), tippt sich weich aus.
- [x] **9.18 Terminal-Agent:** Schritt `terminal` (Ziel in Worten); Modell schlägt Befehl für Befehl vor, Ausgabe geht zurück. Lesende Befehle laufen sofort, ändernde brauchen „Ausführen" in der Pille (Befehl darunter sichtbar), `sudo`/Pipe-in-Shell u. a. nie. Arbeitsordner = offenes Finder-Fenster. Echttest „Diesen Ordner aufräumen": 3 Aufrufe, ~2 s, eine Bestätigung.
- [x] **9.19 Kontext über mehrere Befehle:** jede Anfrage fragt Jev, ob sie auf frühere (≤ 30 min, ≤ 6) aufbaut; nur dann gehen diese mit Ergebnis in Plan, Antwort und Terminal.
- [x] **9.20 Hintergrund:** `open_app`/`open_url` holen die App nur beim letzten Schritt nach vorn (Einstellung „Apps im Hintergrund bedienen"); Reparaturen sehen die Ziel-App statt der vordersten; Klicks/Tasten warten, bis der Nutzer kurz nicht tippt.
- [x] **9.21 Panel wie Spotlight:** Klick daneben blendet aus, Text bleibt; beim Öffnen ist er ganz markiert. Pille: S1/S2 wieder als Text, Knöpfe brechen nie um.
- [ ] **9.9 `[mensch]` in der App prüfen:** Stop/Kill, Cursor über Hintergrund-App, Gedächtnis mit „Canvas WU", Diktat „orf.at", mehrzeilige Eingabe, Klicks neben Pille und Panel gehen durch.
- [ ] **9.10 Vorschlag: Ziel-Check mit Jev** nach dem letzten Schritt („Ist das Ziel erreicht?" mit Bildschirmfoto); bei Nein Reparatur statt „Fertig". Würde falsche Erfolge abfangen und dem Gedächtnis mehr Lehren geben. Wartet auf Entscheidung.

## Arbeitsweise

- Pro Schritt ein Commit, pro Phase ein PR. Übergabe-Notiz nach `CLAUDE.md` (`.handoff/<task>.md`), sobald zwischen VPS und Mac gewechselt wird.
- Der VPS kann die `[vps]`-Schritte einer Phase vorziehen, aber eine Phase gilt erst nach ihrem `[mac]`-Schritt als fertig. Fehler aus dem Mac-Test fließen als Patch-Schritt zurück.
- Kritischer Pfad: **0.1 → 1.3**. Solange der Treiber auf dem Mac nicht nachweislich läuft, wird nichts darauf gestapelt, was ihn voraussetzt.
