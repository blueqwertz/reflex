# Übergabe: Mac Computer-Use-Agent „Reflex“ (Arbeitstitel)

> Zweck dieses Dokuments: vollständiger Kontext für einen Coding Agent, der die erste lauffähige Version baut.
> Stand: 16.12.2026. Alles mit **(prüfen)** ist nicht verifiziert und muss vor der Nutzung gegen Doku/Code geprüft werden.
>
> **Revision 1 (15.12.2026):** §2–§4 (und abhängige Stellen in §6.5, §7, §8, §9, §12, §13) nach der Code-Analyse der Referenz-Projekte überarbeitet (Details und Begründung: [`REUSE-ANALYSIS.md`](REUSE-ANALYSIS.md)). Kurz: Wahrnehmung und Ausführung kommen 1:1 aus dem **Computer-use-Treiber von Atd** (eigener Hilfsprozess), der virtuelle Cursor 1:1 aus **open-computer-use**. **AXorcist entfällt.** Die Status-Pille bauen wir selbst.
>
> **Revision 2 (15.12.2026):** Spracheingabe lokal und live mit **Cohere Transcribe 2** über **FluidAudio** (Details: [`VOICE.md`](VOICE.md)); §3, §4, §7, §9 angepasst. Neuer Grundsatz in **§11: Jedes Modell (Sprache, Entscheidung, Denken) ist austauschbar**, damit wir immer das beste aktuelle Modell nutzen können.

> **Revision 3 (16.12.2026):** §6 beschreibt Jev-Routing, delegierte Teilziele, Ladebudget, spekulative AX-Schreibvorgänge und den aufklappbaren Verlauf. Die Mac-Abnahme steht in §6.7.

---

## 1. Ziel in einem Absatz

Eine native macOS-App (SwiftUI), die per Hotkey ein Spotlight-artiges Eingabefeld (Text oder Push-to-talk) öffnet. Der Nutzer beschreibt eine Aufgabe („Leg in Notizen eine Notiz ‚Einkauf‘ mit Milch und Brot an“). Ein schlichter **Status-Badge oben mittig** am Bildschirm (Pille mit Statuspunkt, aktuellem Schritt und Stop-Button) zeigt, was der Agent gerade tut, und ein **virtueller Cursor** fährt sichtbar zu den Zielen. Eine eigene animierte Agent-Bubble (Orb) ist für das MVP **nicht** vorgesehen, sondern kommt später. Die Steuerung läuft über die macOS Accessibility-API, nicht über Pixel-Klicks, wo immer möglich.

Kern-Idee (das eigentlich Neue): **System 2 und System 1 arbeiten zusammen**, nicht entweder/oder.

- **System 2 = Claude** (generativ, „Thinking“): versteht die Absicht, plant den Ablauf, formuliert für jeden Schritt, *woran* man Erfolg erkennt, und greift ein, wenn etwas Unerwartetes passiert.
- **System 1 = Jev** von TypeSafe AI (Entscheidungsmodell, ~100–150 ms, liefert typisierte Antworten mit Wahrscheinlichkeiten): wählt bei einfachen Aufträgen Aktion und Ziel, führt Teilziele aus und prüft das Ergebnis.

Analogie Mensch: Man überlegt sich einmal bewusst, wie man eine Überweisung macht (System 2). Das Klicken, Erkennen und Weitermachen läuft danach automatisch (System 1). Nur wenn etwas Ungewohntes auftaucht, denkt man wieder bewusst nach.

---

## 2. Grundsatzentscheidung: eigene schlanke App statt Peekaboo umbiegen

Geprüft wurde, ob man auf **Peekaboo** (github.com/openclaw/Peekaboo, MIT, Swift 6.2, ~5,4k Stars) aufbauen soll. Peekaboo kann Screenshots, AX-Inspektion mit Element-IDs, Klicks im Hintergrund, hat einen Visualizer mit gleitendem Cursor und Klick-Ringen und eine eigene Agent-Laufzeit.

**Entscheidung: NICHT darauf aufbauen. Stattdessen einzelne Bausteine als Pakete nutzen und den Rest schlank selbst bauen. Peekaboo dient als Referenz-Code zum Nachlesen und gezielten Übernehmen einzelner Dateien (MIT: Lizenzhinweis beibehalten).**

Begründung:

1. **Eigene Agent-Laufzeit kollidiert mit unserem Kern.** Peekaboo bringt `PeekabooAgentRuntime` und Tachikoma (LLM-SDK) mit. Unsere System-1/2-Schleife ist genau der Teil, den wir anders bauen wollen. Wir würden gegen deren Architektur arbeiten.
2. **Nicht sauber als Paket einbindbar.** `PeekabooCore/Package.swift` hängt per lokalem Pfad von `../../Tachikoma` u. a. ab. Man müsste das ganze Monorepo (~3.900 Commits) als Submodule mitschleppen.
3. **API im Umbau.** Peekaboo wird gerade von einem monolithischen PeekabooCore in Schichten zerlegt (PeekabooCapture, PeekabooAutomation, …). Interne APIs sind instabil.
4. **Falsches Datenmodell für Jev.** Peekaboos Snapshot/Session-Modell ist für CLI + LLM gebaut. Jev braucht eine kompakte, vorgefilterte Kandidatenliste (max. 255 Optionen, siehe §5). Diese Aufbereitung ist ohnehin unser eigener Code.
5. **Latenz.** System 1 lebt von ~100 ms pro Entscheidung. In-Process-Aufrufe über eine schlanke AX-Bibliothek sind besser als Umwege über CLI/XPC.
6. **Verständlichkeit.** Eine kleine Codebasis, die man komplett versteht, ist für Iteration und Debugging wertvoller.

Was wir trotzdem von Peekaboo lernen können (Code lesen, nicht importieren):
- Visualizer-Details für später: `ClickAnimationView`, `ElementHighlightView`, Liquid-Glass-Werte in `VisualizerDesign` (`docs/visualizer.md`).
- Umgang mit veralteten Element-IDs.

**Ergänzung (Revision 1):** Dieselbe Abwägung wurde für **open-computer-use** und **Atd** gemacht. Beide als Ganzes einzubinden passt aus denselben Gründen nicht (eigene Laufzeit, Text-Ausgabe für LLMs, viel Ballast). Je ein klar abgegrenzter Teil passt aber 1:1:
- **Atd** (MIT): `AIComputerDriver` + `AIComputerDriverKit` + das 6-Zeilen-CLI, ~3.700 Zeilen, nur Apple-Frameworks. Festes Codable-Protokoll (`snapshot`, `perform`, `capture`, `probe`, `cancel`), strukturierte Elemente, Aktionen inkl. Menüpfad, Text, Scrollen, CGEvent- und SkyLight-Wege.
- **open-computer-use** (MIT): `SoftwareCursorOverlay`, `CursorMotionModel`, `SoftwareCursorGlyphRenderer`, `CursorWindowAnchor` (+ Enum `MouseButtonKind`), ~3.100 Zeilen.

---

## 3. Bausteine (recyceln statt selbst schreiben)

| Bereich | Baustein | Lizenz | Einbindung | Anmerkung |
|---|---|---|---|---|
| AX lesen/handeln, CGEvent-Fallback, Off-Space-Capture | **Atd-Treiber** (`JUNERDD/Atd`, `apps/macos/Sources/AIComputerDriver{,Kit}`, `AtdComputerDriverCLI`) | MIT | **Vendoring 1:1** nach `Vendor/AtdDriver`, gebaut als Hilfsprozess `reflex-driver` in `Contents/MacOS` | Eigener Prozess: Absturz in privaten AX/SkyLight-Aufrufen trifft die App nicht; erbt die TCC-Rechte, weil die App ihn startet. Kommunikation über stdin/stdout mit längen-präfixierten JSON-Frames. |
| Host-Seite des Treibers | Atd `AIShell/Computer/Engines/Driver/DriverClient.swift` + `DriverProcess.swift` | MIT | **adaptieren** (~390 Z.) | `AICore`-Bezüge (Logging, Hilfstypen) durch eigene ersetzen. |
| Globaler Hotkey | **KeyboardShortcuts** (sindresorhus) | MIT | SPM | Für ⌥Space und den Kill-Switch, mit Recorder-UI für Einstellungen. |
| Push-to-talk (Modifier halten) | eigen (~80 Z.), Vorlage Atd `Hotkeys/ModifierTapMonitor.swift` und Spit `HotkeyManager.swift` | – | Code lesen | Reine Modifier-Tasten (rechte ⌥) gehen nicht mit KeyboardShortcuts: globaler `NSEvent`-Monitor auf `.flagsChanged` (braucht Bedienungshilfen, haben wir ohnehin). |
| Spracheingabe | **Cohere Transcribe 2.0 Nano** (optional 2.0) über **FluidAudio** (`FluidInference/FluidAudio`, `CoherePipeline`, Core ML / Neural Engine) + Silero-VAD aus FluidAudio | Apache 2.0 (Modell und Paket) | SPM | Lokal, ~150 ms pro Zwischenstand mit Nano. Live-Schleife selbst (~200 Z.) nach simonw `cohere-transcribe-ui/server.py`. Fallback: Apple `SpeechAnalyzer`. Siehe [`VOICE.md`](VOICE.md). Hinter dem Protokoll `SpeechToText` (§11). |
| Screenshots | **ScreenCaptureKit** | Apple SDK | – | Eigene Fenster per `SCContentFilter` ausschließen (siehe §8). Für Fenster auf anderen Spaces: `capture` des Atd-Treibers. |
| Virtueller Cursor | **open-computer-use** (`iFurySt/open-codex-computer-use`, Cursor-Dateien s. §2) | MIT | **Vendoring 1:1** nach `Vendor/OCUCursor` | Einzige Patches: Steuerung über eigene Konfiguration statt `OPEN_COMPUTER_USE_*`-Umgebungsvariablen, nötige Typen `public`. |
| Eingabe-Panel | eigen (~150 Zeilen) | – | – | `NSPanel` mit `.nonactivatingPanel`, `.floating`, randlos, schließt bei Fokusverlust/Escape. |
| Status-Pille | eigen (SwiftUI, ~300 Zeilen) | – | – | Siehe §7. Optik abschauen bei Atd `Island/IslandWorkingGlow`, `IslandLoadingGlow`, `IslandSpinnerView`; **nicht** übernehmen (Atds Island ~18k Zeilen, eng verwoben). Agent-Bubble/Orb erst nach dem MVP. |
| Onboarding / Berechtigungen | eigen, Vorlagen open-computer-use `PermissionOnboardingApp.swift`, Atd `PermissionGuide/StaleGrantRecovery.swift` | MIT | Code lesen/adaptieren | Erkennung „veralteter“ TCC-Rechte nach Rebuild (§8.1). |
| System 2 | Anthropic Messages API, eigener schlanker Client (URLSession) | – | – | Kein LLM-Framework nötig. Tool-Use / JSON-Output für Pläne. |
| System 1 | Jev REST API, eigener Client (URLSession) | – | – | Es gibt nur Python- und TS-SDKs; REST ist trivial. |
| Projektdatei | **XcodeGen** (`project.yml`) **(prüfen)** | MIT | brew | Damit der Coding Agent nie `.pbxproj` von Hand editiert. Atd nutzt dasselbe Muster (SPM-Paket mit aller Logik + dünnes XcodeGen-App-Target, das den Treiber als Tool-Target einbettet) → `apps/macos/project.yml` als Vorlage. |

**Vendoring-Regeln:** Übernommener Code liegt unverändert unter `Vendor/<Name>/` als lokales SPM-Paket. Jede Änderung ist mit `// REFLEX PATCH: <Grund>` markiert. `Vendor/<Name>/UPSTREAM.md` nennt Repo, Commit und Patch-Liste; `THIRD_PARTY_NOTICES.md` enthält die Lizenztexte. Updates nur bewusst per Diff gegen den festgehaltenen Commit.

Bewusst **nicht** verwenden:
- **AXorcist**: entfällt (Revision 1). Der Atd-Treiber bringt seine eigene AX-Schicht mit; zwei AX-Schichten wären doppelter Code. Nur wieder aufnehmen, falls wir AX-Observer fürs Warten nach Aktionen brauchen (§8.6) und sie nicht in ~50 Zeilen selbst schreiben wollen.
- open-computer-use **als Ganzes** (`OpenComputerUseKit`): liefert Text für LLMs, strukturierte Elemente sind `internal`, zieht Locked-Use, einen C-Target und libwebp mit.
- Atds **Island**, **Pointer**, Agent-Service (TypeScript), Web-UI.
- mac-cua (Python), agent-desktop (Rust, nur via C-FFI; bleibt Referenz für §6.5), FluidVoice (GPLv3 → kein Code übernehmen; **nicht verwechseln** mit dem Swift-SDK FluidAudio, Apache 2.0, das wir nutzen).
- Tachikoma / andere LLM-Abstraktionen: unnötige Abhängigkeit für zwei HTTP-Clients.

---

## 4. Architektur

```
┌──────────────── Reflex.app (SwiftUI, LSUIElement, nicht sandboxed) ────────────────┐
│                                                                                       │
│  InputUI                         OverlayUI                                            │
│   ├ HotkeyService (KeyboardSh.)   ├ StatusPill (eigen: Status, Schritt, Stop,         │
│   ├ PushToTalk (flagsChanged)     │   Bestätigung riskanter Aktionen)                 │
│   ├ CommandPanel (NSPanel)        └ VirtualCursor  ◄── Vendor/OCUCursor (1:1)         │
│   └ VoiceService: LiveTranscriber + SpeechToText (Cohere/FluidAudio; Fallback Apple)  │
│                                                                                       │
│  ReflexCore: Orchestrator (State Machine)  ◄──── Kill-Switch (Hotkey/Stop) ────►      │
│   └ Minds: System2Client (Claude) · System1Client (Jev)                               │
│                                                                                       │
│  Perception                           Actuation                                       │
│   ├ CandidateBuilder (≤255, eigen)     ├ ActionMapper: Plan-Aktion → DriverPrimitive  │
│   └ ScreenCaptureService (SCK, eigen)  └ SystemActions: App öffnen, URL (NSWorkspace) │
│              │                                   │                                    │
│              └────────────► DriverHost ◄─────────┘  (adaptiert aus Atd DriverClient)  │
│                                 │  stdin/stdout, JSON-Frames                          │
│  DecisionLog (JSONL)  Keychain  Settings                                              │
└─────────────────────────────────┼─────────────────────────────────────────────────────┘
                                  ▼
┌────── Contents/MacOS/reflex-driver  ◄── Vendor/AtdDriver (1:1) ──────────────────────┐
│  snapshot (AX → DriverElement[]) · perform (axAction/axSetValue/axInsertText/axFocus/ │
│  axMenu/axScroll/pointer/scroll/keys/text/drag) · capture (Off-Space) · probe         │
│  AX-Engine · CGEvent-Rezepte · SkyLight (dlsym, optional) · eine Queue pro PID        │
└───────────────────────────────────────────────────────────────────────────────────────┘
```

Zuordnung Plan-Aktion (§6.2) → Treiber: `press` → `axAction(press)` (Fallback `pointer`), `type` → `axInsertText` (Fallback `text`), `set_value` → `axSetValue`, `key` → `keys(chord:)`, `scroll` → `axScroll`/`scroll`, `menu` → `axMenu(path:)`, `open_app`/`open_url` → `NSWorkspace`, `wait` → Orchestrator.

Swift-Module (lokale SPM-Targets im Repo): `ReflexCore` (Modelle, Orchestrator), `Perception`, `Actuation`, `DriverHost`, `Minds` (System1/System2-Clients), `OverlayUI`, `InputUI`, App-Target `Reflex`, Tool-Target `reflex-driver`. Vendor-Pakete: `Vendor/AtdDriver` (Produkte `AIComputerDriverKit`, `AIComputerDriver`), `Vendor/OCUCursor`. Ein eigenes Gerüst-Paket und ein dünnes XcodeGen-App-Target wie bei Atd.

---

## 5. Jev – was wir wissen (Stand 15.12.2026)

- Endpoint: `POST https://api.typesafe.ai/v1/systemone`, Header `Authorization: Bearer <KEY>`, `Content-Type: application/json`. Modell `jev-latest`.
- Request: `state` (Text, kann Bild-Referenzen enthalten) + `questions` (Objekt, Keys = eigene Frage-IDs). Mehrere Fragen beliebigen Typs in **einem** Request; sie werden parallel und unabhängig gegen denselben Zustand ausgewertet. Mehr Fragen erhöhen die Latenz laut Doku kaum.
- Fragetypen:
  - `choice`: `criteria` als benanntes Objekt (Label → Beschreibung). Antwort: `choice`, `probabilities`, `confidence`. **Max. 255 Optionen** (laut Dritt-Quelle, **(prüfen)**).
  - `score`: `criteria` als Liste (Rubrik). Antwort: `score`, `probabilities`, `confidence`, `legend`.
  - `noul`: Ja/Nein-Aussage. Antwort: `noul` ∈ [0,1].
  - `box`: lokalisiert etwas in einem Bild. Antwort: `box` {top,bottom,left,right} + `confidence`. Benötigt Jev ≥ 1.14.
- Antwort: `answers` (nach Frage-ID), `model` (z. B. `jev-1.14.0`), `usage`.
- **Bilder**: in allen Fragetypen erlaubt. Bilder im Top-Level-`assets`-Map unter einer Referenz, die im `state` vorkommt; base64 (`data_base64` + `format` png/jpg/jpeg) oder Multipart (empfohlen). Header `TypeSafe-Danger-Zone-Images: true` **Pflicht** (= experimentell). Grenzen: jede Seite 280–1568 px, Gesamtpixel 78.400–2.458.624, ≤16 MiB/Datei, Request ≤32 MiB. → **Screenshots vor dem Senden auf ≤1568 px lange Seite skalieren** und Koordinaten der `box`-Antwort zurückrechnen.
- Preis: 0,042 $ pro Mio. Input-Tokens, Output gratis; Bilder zählen als Input-Tokens.
- Unbekannt **(prüfen)**: max. Größe von `state`, Latenz mit Bildern, Rate-Limits, Early-Access-Bedingungen. Genaues Format von `assets` und der Bild-Referenz in `state` aus https://docs.typesafe.ai/images übernehmen.

**Abgleich mit `https://api.typesafe.ai/openapi.json` und docs.typesafe.ai (15.12.2026, Build-Agent auf dem VPS).** Abweichungen und Präzisierungen zu den Punkten oben; der Adapter `Sources/Minds/Jev/` folgt diesen:
- **255-Grenze bestätigt**: `choice.criteria` hat `maxProperties: 255`, `score.criteria` 1–10 Stufen (`maxItems: 10`).
- **`noul` hat keine `confidence`**: Antwort ist nur `{type, noul}`. Optional `criteria: {true, false}` (Beschreibung von Ja/Nein).
- **`box` hat keine `criteria`**, nur `instructions`. Das Bild wird über seine Referenz im Text gefunden: Referenzen werden als Klartext in `state`, `instructions` oder `criteria` gesucht, und **jedes** Asset muss irgendwo referenziert sein (nicht nur im `state`). Der Adapter hängt die Referenz an die Box-Anweisung bzw. an den `state`, falls sie fehlt.
- **Box-Koordinaten sind normiert** (0–1, Anteil von Bildhöhe/-breite, Ursprung oben links), keine Pixel. `confidence` der Box kann `null` sein.
- **Header `TypeSafe-Danger-Zone-Images: true`** ist bei Bildern **und** bei `box`-Fragen Pflicht.
- **Multipart**: erster Teil heißt `request` (application/json), Bildteile werden im Asset per `part: "<name>"` statt `data_base64` angegeben. EXIF-Orientierung wird nicht angewandt.
- **`score`-Antwort**: `probabilities` mit Schlüsseln `"0"`, `"1"`, …; `score` ist der Erwartungswert (kann zwischen Stufen liegen).
- **Modelle**: `jev-1.14.0` (mit `box`) und `jev-1.13.0`; `jev-latest` → `jev-1.14.0`; Liste über `GET /v1/models`. Kontext 64k Tokens; längerer Kontext mit Header `TypeSafe-Danger-Zone-Long-Context: true`.
- **Fehlercodes**: 400, 401, 413, 415, 422 (`detail` als Liste mit `loc`/`msg`), 429, 529 (überlastet, wiederholen). Der Adapter wiederholt 429/529/5xx und Netzfehler einmal (`parameters.retries`).
- Weiter offen **(prüfen)**: Latenz mit Bildern, konkrete Rate-Limits.

Beispiel (aus der Quickstart-Doku, gekürzt):
```json
{
  "state": "<text>",
  "model": "jev-latest",
  "questions": {
    "department": { "type": "choice", "instructions": "Which team should handle this",
                    "criteria": { "billing": "...", "technical": "...", "sales": "..." } },
    "is_urgent":  { "type": "noul", "instructions": "The message conveys urgency" }
  }
}
```

---

## 6. Zusammenspiel System 2 ↔ System 1 (Kernlogik)

### 6.1 Rollen

**Einstieg seit Revision 3.** Nach Sonderpfaden und gegebenenfalls einem Cache-Treffer fragt der Orchestrator Jev nach einer einzelnen Aktion für die volle Anfrage. Die Auswahl enthält ausführbare lokale Alternativen aus der aktuellen AX-Ansicht und expliziten Namen, Adressen oder Textliteralen. Jev kann die Auswahl ablehnen. Bei unterstütztem Score muss auch die Schwierigkeit klar am einfachen Ende der Skala liegen. Bekannte Risikosignale gehen direkt zur Planung. Eine unsichere erste Auswahl führt zu einem Claude-Plan. Scheitert eine bereits gewählte Aktion, erhält die Reparatur den aktuellen Zustand und die bisherigen Prüfungen.

**System 2 (Claude) erzeugt bei Bedarf einen geordneten JSON-Plan.** Die Schritte geben je ein überprüfbares Teilziel vor. `delegate` lässt Jev dafür Aktion und Ziel im aktuellen Fenster bestimmen. Explizite Aktionen bleiben für Navigation, Tastenkürzel, riskante Wirkungen und Spezialwerkzeuge verfügbar. Der Orchestrator arbeitet die Teilziele der Reihe nach ab. Falls ein Schritt endgültig scheitert oder der Plan nicht mehr passt, erhält Claude die abgeschlossenen Schritt-IDs und kann den verbleibenden Ablauf ersetzen.

**System 1 (Jev) prüft vor der Aktion.** Ein gebündelter Aufruf bewertet:
1. **Grounding**: Welches Element ist gemeint? (`choice` über Kandidaten aus dem AX-Baum; sonst `box` auf dem Screenshot)
2. **Risiko**: Ist die Aktion senden/löschen/zahlen/irreversibel? (`noul`)
3. **Vorbedingung**: Ist der erwartete Zustand gegeben (richtige App/Fenster/Dialog)? (`noul`)

Nach der Aktion prüft Jev den Zustand und empfiehlt das weitere Vorgehen:
4. **Verifikation**: Ist die Nachbedingung erfüllt? (`noul`)
5. **Anomalie**: Ist ein unerwarteter Dialog oder Fehler sichtbar? (`noul`)
6. **Weiter**: `choice` {`done`, `wait`, `retry`, `escalate`}

**Eskalation (System 1 → System 2)** nur bei Bedarf, mit vollem Kontext (Plan, Schritt, AX-Kandidaten, Screenshot, Jev-Antworten). Claude antwortet mit einem **Plan-Patch** (Schritte ersetzen/einfügen), einer Rückfrage an den Nutzer einem bestätigten Erfolg oder Abbruch.

### 6.2 Plan-Schema

```json
{
  "goal": "Notiz 'Einkauf' mit Milch und Brot in Notizen anlegen",
  "steps": [
    {
      "id": "s1",
      "intent": "Notizen-App öffnen",
      "action": { "kind": "open_app", "bundleId": "com.apple.Notes" },
      "precondition": "—",
      "postcondition": "Ein Notizen-Fenster ist sichtbar",
      "risk": "none"
    },
    {
      "id": "s2",
      "intent": "Neue Notiz anlegen",
      "action": { "kind": "delegate" },
      "target": { "description": "Button zum Erstellen einer neuen Notiz", "roleHint": "AXButton", "textHints": ["Neue Notiz", "New Note"] },
      "precondition": "Notizen ist aktiv, keine modale Abfrage offen",
      "postcondition": "Eine leere neue Notiz ist geöffnet und hat den Textcursor",
      "risk": "none"
    },
    {
      "id": "s3",
      "intent": "Text eingeben",
      "action": { "kind": "type", "text": "Einkauf\nMilch\nBrot" },
      "target": { "description": "Textbereich der geöffneten Notiz", "roleHint": "AXTextArea" },
      "postcondition": "Die Notiz enthält 'Einkauf', 'Milch' und 'Brot'",
      "risk": "none"
    }
  ]
}
```

`action.kind`: `delegate`, `open_app`, `press`, `type`, `set_value`, `key`, `scroll`, `menu`, `open_url`, `wait`, `generate`, `show`, `terminal`. `risk`: `none` | `reversible` | `irreversible` (senden, löschen, zahlen, veröffentlichen, Formular absenden).

### 6.3 Ausführungsschleife (Pseudocode)

```
plan = cachedPlan(request, app)
if no plan and request seems safe:
    plan = System1.chooseSingleAction(request, currentUI)
if no plan:
    plan = System2.plan(request, context)

while plan has remaining steps:
    step = nextStep(plan)
    if step.kind == delegate: step = System1.chooseLocalAction(step, currentUI)
    if step ready:
        target = groundWithAXOrBox(step)
        checkPreconditionAndConfirmRisk(step, target)
        perform(step, target)
        if successor eligible: checkPreviousStateWhileWritingSuccessor()
        result = verifyWithBackoffUntilDoneRetryOrDeadline()
        repeat only known repeatable actions within their retry budget
    if step permanently failed or plan no longer fits:
        apply System2.repair(plan, step, completed, currentUI, checks)
```

### 6.4 Eskalationsregeln (Startwerte, per Log tunen)

| Signal | Startschwelle | Folge |
|---|---|---|
| Grounding `confidence` | < 0,85 | zuerst `box` auf Screenshot versuchen; dann System 2 |
| Abstand Top-1 zu Top-2 in `probabilities` | < 0,30 | Box-Fallback versuchen, danach System 2 (mehrdeutig) |
| `precondition` | < 0,5 | System 2 (falscher Zustand) |
| `risk` | > 0,5 oder Plan sagt `irreversible` | **immer Nutzerbestätigung**, nie automatisch |
| `postcondition` nach Aktion | < 0,8 nach 2 Versuchen | System 2 |
| `anomaly` | > 0,6 | System 2 |
| Laden dauert bis zur Deadline | `maxWaitSeconds` (10 s) | System 2 mit `loadingTimedOut` |

Schwellen als Konfiguration, nicht hart codiert.

### 6.5 CandidateBuilder (wichtig für Jev-Qualität)

- Eingabe ist das `DriverElement[]` aus dem `snapshot` des Treibers (Rolle, Subrolle, Label, Wert, `enabled`, `frame`, `actions`, `settableAttributes`).
- Nur Elemente der Ziel-App (eigene PID ausschließen!), nur sichtbare, aktivierbare Elemente. Regel nach agent-desktop (`crates/core/src/tree/roles.rs`): interaktiv = Rolle in `INTERACTIVE_ROLES` (AXButton, AXTextField, AXTextArea, AXMenuItem, AXCheckBox, AXRadioButton, AXPopUpButton, AXLink, AXCell, AXRow …) **oder** das Element bietet eine Primäraktion an (`actions` enthält z. B. `Press`).
- Vorsortierung per Heuristik gegen `target.roleHint` / `textHints` (Titel, Beschreibung, Wert, Hilfe-Text), dann auf ≤255 (praktisch eher ≤60) kürzen.
- Jedes Kandidaten-Label kurz und eindeutig: `e17` → `"AXButton 'Neue Notiz' · Toolbar · x=812,y=44"`.
- Kontext in `state`: App, Fenstertitel, fokussiertes Element, Schritt-Intent, Ziel-Beschreibung.
- Wenn AX dünn ist (Canvas, manche Electron-Apps): `box`-Frage auf skaliertem Screenshot mit `target.description`; Klick per CGEvent auf das Zentrum.

### 6.6 Später (nicht v1): „Gewohnheiten“

Erfolgreich abgelaufene Pläne als parametrisierte **Routinen** speichern. Beim nächsten ähnlichen Auftrag wählt Jev (`choice` über bekannte Routinen + `none`) direkt eine Routine aus, und System 2 wird übersprungen. So entsteht echte Automatisierung durch Wiederholung, wie beim Menschen.

---

### 6.7 Betrieb und Mac-Abnahme (Revision 3)

- `maxWaitSeconds` steht unter Einstellungen → Datenschutz bei den Bildschirmprüfungen. Standard sind 10 Sekunden pro Aktion ab Rückkehr des Treibers, einstellbar von 0 bis 120. Das Backoff startet mit `settleDelay` und verdoppelt sich bis auf 2 Sekunden. Bei 0 gibt es eine Prüfung ohne Polling. Während Jev Laden meldet, wird beobachtet, ohne die Aktion erneut zu senden. Eine bestätigte Wirkung, ein Fehler und ausgeschöpfte Ladezeit erscheinen als eigene Ergebnisse im Verlauf. Der Start einer App kann schon im Treiber warten.
- Visuelles Grounding behält die gesamte Box in globalen Bildschirmkoordinaten. Der Treiber leitet den Klickpunkt daraus ab. Die Prüfung kann die Lage des ursprünglichen Ziels berücksichtigen. Bei spekulativem Fokus kann Jev zusätzlich die Box des fokussierten Feldes liefern und Reflex vergleicht sie mit dem AX-Ziel.
- Die spekulative Ausführung unterstützt einen Fokus-Klick mit nachfolgendem AX-Schreiben ins eindeutig identifizierte Feld sowie zwei unabhängige Wertänderungen in unterschiedlichen AX-Textfeldern. Bei einem leeren Feld ist dabei auch eine gewöhnliche Texteingabe ohne Zeilenumbruch möglich. Jev prüft eine Aufnahme von vor dem zweiten Schreibvorgang. Bei negativer Prüfung setzt Reflex den vorherigen Wert am selben Feld zurück, prüft die Wiederherstellung und fährt sequenziell fort. Bei unklarem Schreibausgang oder unbestätigter Wiederherstellung erhält System 2 den Zustand zur Reparatur. Schritte mit Vorbedingung, Tastatur- und Submit-Ereignisse und visuell allein adressierte Eingaben laufen sequenziell. Ein Nutzungsstopp beendet den Lauf und startet keine weitere Eingabe, auch wenn bereits ein spekulativer Wert geschrieben wurde.
- Der Menüleistenpunkt **Verlauf** öffnet die Läufe. Der Lauf und seine einzelnen Ereignisse lassen sich aufklappen. Die Daten stammen aus den bisherigen JSONL-Dateien unter `Logs`; vorhandene Einträge bleiben lesbar. Die Bilder selbst hängen weiterhin von der Einstellung zum Speichern von Protokollbildern ab. Diktatkorrektur und direkt gestreamte Antworten liegen außerhalb des Orchestrator-Verlaufs.

**Auf dem Mac prüfen**

1. Branch `dev/s1-s2-hand-brain` holen. `scripts/build-app.sh Debug` und anschließend `open build/DerivedData/Build/Products/Debug/Reflex.app` ausführen. AX- und Bildschirmaufnahme-Rechte für den Build prüfen.
2. In einem sichtbaren Fenster einen einzelnen ungefährlichen Klick oder Scrollauftrag eingeben. Im Verlauf zunächst S1 `route`, dann Aktion und Prüfung erwarten. Einen mehrteiligen Auftrag in Notizen ausführen und einen geordneten Plan mit Teilzielen sowie S2-Reparaturen nur bei einem endgültigen Fehlschlag beobachten.
3. Eine Seite mit verzögertem Zustandswechsel öffnen. Bei einem kurzen Ladebudget auf `loadingTimedOut` achten und bei längerem Budget prüfen, dass Jev erneut beobachtet, ohne erneut zu klicken. Während einer Ladeprüfung Stop testen.
4. Eine geplante Sequenz mit zwei sichtbaren, eindeutig adressierbaren AX-Feldern und eine Fokus-plus-Text-Sequenz prüfen. Im Verlauf auf `speculative-post` beziehungsweise `speculative-focus`, `speculative-write` und bei negativer Prüfung auf `speculative-rollback` achten. Zusätzlich Chromium/Electron mit abhängiger Eingabe und Return prüfen.
5. Alte und neue Läufe aufklappen. S1-Fragen und Antworten, S2-Plan und Reparatur, Aktionsparameter, Boxkoordinaten, Zeitstempel, Dauer und Wartezeiten prüfen. Live-Qualität und Latenz der Jev-Auswahl und der Claude-Teilziele gehören in die Mac-Messung.


## 7. UI-Spezifikation

**Eingabe-Panel**
- Globaler Hotkey (Default ⌥Space, konfigurierbar) öffnet ein zentriertes, randloses `NSPanel` (nicht aktivierend, über Vollbild-Apps, `canJoinAllSpaces` + `fullScreenAuxiliary`), ca. 640×56 px, Glas-Optik.
- Enter startet die Aufgabe, Escape schließt.
- Push-to-talk: rechte ⌥ halten. Geklärt (Revision 1): Mit KeyboardShortcuts nicht machbar, weil es keine reinen Modifier-Kürzel kennt. Stattdessen globaler `NSEvent`-Monitor auf `.flagsChanged` (Vorlagen: Atd `ModifierTapMonitor`, Spit `HotkeyManager`). Live-Transkript im Panel wie bei der Claude-App: vorläufiger Text läuft mit (alle ~0,3 s neu), wird nach ~1 s Pause fest; Loslassen schreibt sofort fest und sendet ab. Details: [`VOICE.md`](VOICE.md).

**Status-Badge (MVP, statt Agent-Bubble)**
- Vorbild (Referenz-Screenshot vom Nutzer): dunkle, abgerundete Pille oben mittig am Bildschirm, ca. 36–44 px hoch. Links ein farbiger Statuspunkt, daneben eine Zeile Text im Format „Tätigkeit · Ziel“ (z. B. „Opening an app · Calculator“, auf Deutsch „Öffne App · Rechner“, „Klicke · Neue Notiz“, „Prüfe Ergebnis…“, „Plane…“), rechts ein abgesetzter **Stop**-Button (Quadrat-Icon + „Stop“).
- Statuspunkt-Farben: orange = handelt (System 1), violett/blau = denkt (System 2), gelb = wartet auf Bestätigung, rot = Fehler, grün = fertig (Badge blendet nach ~2 s aus).
- Optional klein „S1“/„S2“ hinter dem Text als Debug-Hinweis (per Setting abschaltbar).
- Erscheint nur, solange eine Aufgabe läuft. Eigenes nicht aktivierendes `NSPanel` (über Vollbild-Apps, alle Spaces), das Klicks annimmt (für Stop/Bestätigen), aber nie den Fokus stiehlt.
- Bestätigung riskanter Schritte im selben Badge: Text „Senden an X?“ + Buttons **Bestätigen** / **Abbrechen**.
- Alternative während der Entwicklung: dieselben Infos im Eingabe-Panel anzeigen, solange es offen ist.
- **Später (nicht MVP):** animierter Agent-Orb (leuchtende Kugel, z. B. pulsierend beim Denken/Handeln), der neben dem virtuellen Cursor sichtbar ist.

**Virtueller Cursor**
- Kommt 1:1 aus open-computer-use (`Vendor/OCUCursor`): Cursor auf eigenem Overlay mit Bewegungsmodell nach Codex Computer Use, Klick-Animation beim Auslösen. Ziel-Koordinate = Mittelpunkt von `DriverElement.frame`. Die echte Maus bleibt unberührt, wenn die Aktion über AX läuft. Bei CGEvent-Fallback wird die echte Maus bewegt; dann den virtuellen Cursor ausblenden.

**Bestätigung**
- Bei riskanten Schritten im Status-Badge (siehe oben). Ohne Antwort kein Fortschritt.

**Kill-Switch**
- Stop-Button im Badge, globaler Hotkey (Default ⌃⌥⎋) und Escape, solange das Panel offen ist. Alle drei brechen sofort ab.

---

## 8. Stolperfallen (vorab bekannt)

1. **TCC-Berechtigungen hängen an der Code-Signatur.** Bedienungshilfen + Bildschirmaufnahme gehen bei jedem Rebuild verloren, wenn ad hoc signiert wird. → Von Anfang an mit festem „Apple Development“-Zertifikat + fester Bundle-ID signieren. App immer vom selben Pfad starten.
2. **Keine App-Sandbox** (AX-Steuerung anderer Apps ist in der Sandbox nicht möglich). Hardened Runtime ist ok.
3. **Overlay darf nicht in die Wahrnehmung leaken.** Eigene Fenster per `SCContentFilter` aus Screenshots ausschließen und eigene PID aus AX-Kandidaten filtern. Sonst „sieht“ Jev das eigene Status-Badge.
4. **Overlay darf keine Klicks schlucken:** Cursor-Overlay mit `ignoresMouseEvents = true`; nur das Status-Badge nimmt Klicks an (klein halten, damit es nichts verdeckt).
5. **Veraltete Elemente:** Element-Tokens des Treibers (`<snapshotId>.e<index>`) verfallen mit dem nächsten Snapshot. Nach jeder Aktion neu `snapshot`en; nie ein Token aus einem älteren Snapshot an `perform` geben.
6. **Timing:** Nach Aktionen kurzes Polling per `snapshot` (Treiber hat keine AX-Observer) statt fixer Sleeps. Erst wenn das zu langsam ist: eigener AX-Observer (~50 Z.).
7. **Electron/Chromium:** AX-Baum oft leer, bis `AXManualAccessibility`/`AXEnhancedUserInterface` gesetzt ist **(prüfen)**. Für v1 native Apps priorisieren.
8. **Retina/Koordinaten:** Screenshot-Pixel ≠ Punkte; Skalierung (Retina + Jev-Downscaling) sauber zurückrechnen; Multi-Monitor-Koordinaten beachten.
9. **Secrets** (Anthropic- und TypeSafe-Key) nur im Keychain, nie in Logs.
10. **Datenschutz:** Screenshots und AX-Texte gehen an externe APIs. In den Einstellungen anzeigen; Sperrliste für Apps (z. B. Passwortmanager, Banking) → dort nie Screenshots/AX senden.
11. **Treiber-Prozess:** Stürzt `reflex-driver` ab, schlägt ein laufendes `perform` mit `exited` fehl und hat die Aktion **vielleicht schon ausgeführt**. Dann nicht blind wiederholen, sondern neu snapshotten und System 1 die Nachbedingung prüfen lassen. Fähigkeiten (z. B. SkyLight verfügbar) beim Start per `probe` loggen.
12. **Pflichtlektüre vor M2:** in `references/open-codex-computer-use/docs/`: `click-outcomes.md`, `set-value-verification.md`, `macos-snapshot-geometry.md`, `tree-budget.md`, `password-fields.md`.

---

## 9. Meilensteine mit Abnahmekriterien

**M0 – Gerüst**
- XcodeGen-Projekt, Module laut §4, Vendor-Pakete eingebunden, `reflex-driver` als eingebettetes Tool-Target, signiert, startet als Agent-App ohne Dock-Icon.
- Onboarding-Fenster prüft/öffnet Bedienungshilfen + Bildschirmaufnahme (+ Mikrofon).
- ✔ App startet, Berechtigungen bleiben nach Rebuild erhalten.

**M1 – Eingabe + Overlay (ohne KI)**
- Hotkey öffnet Panel; Push-to-talk mit Live-Transkription (Cohere Transcribe 2 Nano über FluidAudio, Fallback SpeechAnalyzer); Status-Badge oben mittig mit Stop-Button; virtueller Cursor (`Vendor/OCUCursor`) mit Demo-Animation; Kill-Switch.
- ✔ Text/Sprache landet als String im Orchestrator; Cursor fliegt zu einer Test-Koordinate.

**M2 – Wahrnehmung + Ausführung (ohne KI)**
- Zuerst `Vendor/AtdDriver` allein bauen und mit einem Mini-CLI (`snapshot`/`perform`) gegen Finder, Notizen, TextEdit testen. Danach `DriverHost` in der App.
- Snapshot der aktiven App → Kandidatenliste (JSON, Debug-Ansicht); Aktionen press/type/set_value/key/menu/open_app über den Treiber; Screenshot mit Ausschluss eigener Fenster, skaliert ≤1568 px.
- ✔ Debug-Befehl „drücke Element mit Titel X in App Y“ funktioniert in Finder, Notizen, TextEdit.

**M3 – System 1 (Jev)**
- System1Client mit gebündelten Fragen (§6.1), Bild-Upload, Box-Koordinaten-Rückrechnung; DecisionLog (JSONL: Zeit, Schritt, State-Hash, Fragen, Antworten, Latenz).
- ✔ Mit handgeschriebenem Plan (ohne Claude) läuft die Notizen-Aufgabe durch; Latenz pro Jev-Call geloggt.

**M4 – System 2 (Claude) + Eskalation**
- System2Client: `plan()` und `repair()` mit festem JSON-Schema (Tool-Use), Validierung + ein Retry bei ungültigem JSON; Eskalationsregeln §6.4; Bestätigungsdialog.
- ✔ Benchmark-Aufgaben (§10) laufen Ende-zu-Ende; Eskalationen erscheinen im Log mit Grund.

**M5 – Feinschliff**
- Einstellungen (Hotkeys, Schwellen, Modelle pro Rolle laut §11, App-Sperrliste), Verlauf, Fehlermeldungen im Status-Badge.
- Replay-Tool: DecisionLog-Einträge erneut gegen Jev schicken, um Schwellen/Fragetexte offline zu vergleichen.

---

## 10. Benchmark-Aufgaben (v1)

1. Notizen: neue Notiz „Einkauf“ mit drei Zeilen anlegen.
2. TextEdit: neues Dokument, Text einfügen, als `test.txt` auf dem Schreibtisch sichern.
3. Finder: Ordner „Reflex-Test“ im Downloads-Ordner anlegen.
4. Systemeinstellungen: zur Seite „Bildschirm“ navigieren (nichts ändern).
5. Safari: URL öffnen und Seitentitel in einer Notiz festhalten.
6. Kalender: Termin morgen 10:00 „Test“ anlegen (**Bestätigung erforderlich**, da Kalender ggf. synchronisiert).
7. Mail: Entwurf an sich selbst erstellen, **nicht senden** (Senden muss als `irreversible` erkannt werden und Bestätigung auslösen).
8. Absichtlich gestört: während Aufgabe 2 erscheint ein Dialog → Anomalie muss erkannt und an System 2 eskaliert werden.

Für jede Aufgabe loggen: Erfolg, Gesamtdauer, Anzahl Jev-Calls, Anzahl Claude-Calls, Eskalationsgründe.

---

## 11. Modelle & Konfiguration

### Grundsatz: Jedes Modell ist austauschbar

Modelle werden schnell besser. Reflex muss jederzeit auf das beste aktuelle Modell wechseln können, **ohne Umbau**, im Idealfall nur durch eine Einstellung. Das gilt für alle drei Rollen:

| Rolle | Protokoll (in `ReflexCore`) | Standard heute | Austausch durch |
|---|---|---|---|
| Sprache (Hören) | `SpeechToText` | Cohere Transcribe 2.0 Nano (FluidAudio, lokal) | anderes Cohere-Modell, anderes FluidAudio-Modell (Parakeet, Canary …), Apple `SpeechAnalyzer`, Cloud-API |
| Entscheiden (System 1) | `DecisionModel` | Jev `jev-latest` (TypeSafe) | neue Jev-Version, anderes Entscheidungs-/Klassifikationsmodell, kleines LLM mit strukturierter Ausgabe |
| Denken (System 2) | `ReasoningModel` | Claude (`claude-sonnet-5-5`, für schwierige Reparaturen `claude-opus-5-5`) | neueres Claude-Modell per ID, anderer Anbieter |

Regeln:
1. **Der Orchestrator kennt nur die Protokolle**, nie einen konkreten Anbieter. Anbieter-Code liegt in eigenen Adaptern (`Minds/Adapters/<Anbieter>`, `InputUI/Speech/<Backend>`).
2. **Die Protokolle beschreiben unsere Bedürfnisse, nicht die API eines Anbieters.**
   - `SpeechToText`: `transcribe(audio, language?, mode) async -> Transcript` (mit optionalen Wort-Zeitstempeln). Fähigkeiten (Sprachen, Zeitstempel, Geschwindigkeit) als Metadaten, damit die Live-Schleife z. B. die Zwischenstand-Rate anpasst.
   - `DecisionModel`: `decide(state, questions) async -> Answers` mit unseren eigenen Fragetypen (`choice`, `score`, `yesNo`, `box`) und Wahrscheinlichkeiten. Jev ist ein Adapter darauf. Ein Adapter darf melden, welche Fragetypen er kann.
   - `ReasoningModel`: `plan(request, context) async -> Plan` und `repair(...) async -> PlanPatch` mit unserem JSON-Schema aus §6.2. Wie das Schema durchgesetzt wird (Tool-Use, strukturierte Ausgabe), ist Sache des Adapters.
3. **Modell-IDs, Endpunkte und Parameter stehen in den Einstellungen**, nicht im Code. Pro Rolle: Anbieter, Modell-ID, ggf. Endpunkt-URL, Schwellen. Neue Modell-IDs eines bekannten Anbieters brauchen **keinen** neuen Build.
4. **Lokale Modelle** (Sprache) werden über eine Modell-Registry nachgeladen (FluidAudio lädt von Hugging Face); die Liste der angebotenen Modelle ist Konfiguration, kein Code.
5. **Eskalationsschwellen (§6.4) gehören zum Modell**, nicht global: Ein neues Entscheidungsmodell ist anders kalibriert. Schwellen pro Modell-ID speichern.
6. **Vergleichbarkeit:** Das DecisionLog speichert pro Eintrag Rolle, Anbieter und Modell-ID. Das Replay-Tool (M5) kann denselben Log gegen ein anderes Modell laufen lassen. So prüfen wir ein neues Modell, bevor wir umstellen.
7. Mindestens zwei Adapter pro Rolle früh einbauen (z. B. Sprache: Cohere + Apple), damit die Abstraktion von Anfang an echt ist und nicht nur auf dem Papier steht.

### Standardwerte

- System 2: `claude-sonnet-5-5` (Planen/Reparieren), optional `claude-opus-5-5` für schwierige Reparaturen.
- System 1: `jev-latest`.
- Sprache: Cohere Transcribe 2.0 Nano (`FluidInference/cohere-transcribe-2.0-nano-coreml`, `q8`), Sprache Deutsch, Modus `clean`; optional 2.0 zum Festschreiben.
- Keys: `ANTHROPIC_API_KEY`, `TYPESAFE_API_KEY` → beim ersten Start abfragen, im Keychain speichern. Weitere Anbieter-Keys ebenso.

---

## 12. Rahmen für den Coding Agent

- **Build-Umgebung:** Eine macOS-App mit AppKit/SwiftUI lässt sich **nur auf einem Mac mit Xcode 26+** bauen und testen. Läuft der Coding Agent auf einem Linux-Server, muss er per SSH auf einem Mac bauen (`xcodebuild`) oder direkt auf dem Mac laufen. Ohne Mac nur Code schreiben, nicht verifizieren.
- Zielplattform: macOS 26+, Apple Silicon, Swift 6.2, Strict Concurrency.
- GUI, Berechtigungen und Overlays kann der Agent nicht selbst „sehen“. Nach jedem Meilenstein: kurze Testanleitung für den Menschen schreiben (was klicken, was soll passieren).
- Logs über `os.Logger` mit Subsystem `at.reflex` (o. ä.), Kategorien pro Modul.
- Kleine Commits pro Meilenstein; `THIRD_PARTY_NOTICES.md` für übernommenen MIT-Code (Atd, open-computer-use, ggf. Vorlagen aus Peekaboo/Spit). Vendoring-Regeln aus §3 einhalten.
- Referenz-Code liegt lokal in `references/` (nicht getrackt), holen mit `scripts/fetch-references.sh`.
- Keine neuen Abhängigkeiten über §3 hinaus ohne Begründung im PR/Commit.

---

## 13. Quellen

- Jev: https://typesafe.ai · https://docs.typesafe.ai/introduction · https://docs.typesafe.ai/quickstart · https://docs.typesafe.ai/images
- Atd (Treiber, Vorlagen): https://github.com/JUNERDD/Atd · `apps/macos/Sources/AIComputerDriver{,Kit}`
- agent-desktop (Referenz CandidateBuilder): https://github.com/vercel-labs/agent-desktop
- Wiederverwendungs-Analyse: [`REUSE-ANALYSIS.md`](REUSE-ANALYSIS.md)
- AXorcist (verworfen, Revision 1): https://github.com/openclaw/AXorcist
- KeyboardShortcuts: https://github.com/sindresorhus/KeyboardShortcuts
- open-computer-use: https://github.com/iFurySt/open-codex-computer-use (Fork: https://github.com/Aradotso/OpenAra)
- Peekaboo (Referenz): https://github.com/openclaw/Peekaboo · Visualizer: `docs/visualizer.md`
- Spit (Diktat-Referenz): https://github.com/Draxo-io/spit
- Spracheingabe: [`VOICE.md`](VOICE.md) · FluidAudio https://github.com/FluidInference/FluidAudio · Cohere Transcribe 2.0 Nano https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano · Live-Vorlagen https://github.com/simonw/cohere-transcribe-ui und https://huggingface.co/spaces/rjwittams/earshot
- OpenAI Skydive (Vorbild): https://openai.com/index/meet-skydive/
