# Übergabe: Mac Computer-Use-Agent „Reflex“ (Arbeitstitel)

> Zweck dieses Dokuments: vollständiger Kontext für einen Coding Agent, der die erste lauffähige Version baut.
> Stand: 15.12.2026. Alles mit **(prüfen)** ist nicht verifiziert und muss vor der Nutzung gegen Doku/Code geprüft werden.

---

## 1. Ziel in einem Absatz

Eine native macOS-App (SwiftUI), die per Hotkey ein Spotlight-artiges Eingabefeld (Text oder Push-to-talk) öffnet. Der Nutzer beschreibt eine Aufgabe („Leg in Notizen eine Notiz ‚Einkauf‘ mit Milch und Brot an“). Ein schlichter **Status-Badge oben mittig** am Bildschirm (Pille mit Statuspunkt, aktuellem Schritt und Stop-Button) zeigt, was der Agent gerade tut, und ein **virtueller Cursor** fährt sichtbar zu den Zielen. Eine eigene animierte Agent-Bubble (Orb) ist für das MVP **nicht** vorgesehen, sondern kommt später. Die Steuerung läuft über die macOS Accessibility-API, nicht über Pixel-Klicks, wo immer möglich.

Kern-Idee (das eigentlich Neue): **System 2 und System 1 arbeiten zusammen**, nicht entweder/oder.

- **System 2 = Claude** (generativ, „Thinking“): versteht die Absicht, plant den Ablauf, formuliert für jeden Schritt, *woran* man Erfolg erkennt, und greift ein, wenn etwas Unerwartetes passiert.
- **System 1 = Jev** von TypeSafe AI (Entscheidungsmodell, ~100–150 ms, liefert typisierte Antworten mit Wahrscheinlichkeiten): führt die Schritte aus, also *welches Element*, *ist es erledigt*, *ist das riskant*, *ist etwas schiefgelaufen*.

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

Was wir trotzdem von Peekaboo lernen sollen (Code lesen, nicht importieren):
- Visualizer: gleitender Cursor + Klick-Ring-Animationen, Liquid-Glass-Styling auf macOS 26 (`docs/visualizer.md`, Views wie `ClickAnimationView`, `MouseTrailView`).
- Strategie für Input-Zustellung im Hintergrund (ohne Fokus zu stehlen) und Umgang mit veralteten Element-IDs.
- Optional als **Notfall-Werkzeug**: die Peekaboo-CLI kann zur Laufzeit für Spezialfälle aufgerufen werden. Nicht für v1 nötig.

---

## 3. Bausteine (recyceln statt selbst schreiben)

| Bereich | Baustein | Lizenz | Einbindung | Anmerkung |
|---|---|---|---|---|
| AX lesen/handeln | **AXorcist** (github.com/openclaw/AXorcist) | MIT | SPM `from: "0.2.2"` **(Version prüfen)** | macOS 14+. Query mit Matching (exact/contains/regex/prefix/suffix), Aktionen inkl. AXPress, `setFocusedValue`, Observer (AXValueChanged, AXFocusedUIElementChanged), rekursives `collectAll`. Einzige Abhängigkeit: Commander 0.3.0. |
| Globaler Hotkey | **KeyboardShortcuts** (sindresorhus) | MIT | SPM | `onKeyDown`/`onKeyUp` → Push-to-talk (halten = aufnehmen). Mit Recorder-UI für Einstellungen. |
| Spracheingabe | **Apple SpeechAnalyzer / SpeechTranscriber** (macOS 26, **(prüfen)**) | Apple SDK | – | Kein Fremdpaket, on-device. Fallback: **WhisperKit** (argmaxinc, MIT **(prüfen)**). Referenz-App: **Spit** (Draxo-io/spit, MIT, Hotkey + WhisperKit). |
| Screenshots | **ScreenCaptureKit** | Apple SDK | – | Eigene Fenster per `SCContentFilter` ausschließen (siehe §8). |
| Virtueller Cursor | eigen, Vorlage **open-computer-use** (iFurySt/open-codex-computer-use, MIT, `SoftwareCursorOverlay`, Cursor-Motion-Model aus Reverse Engineering von Codex Computer Use) und Peekaboo-Visualizer (MIT) | MIT | Code lesen/adaptieren | Lizenzhinweise bei übernommenem Code im Repo ablegen (`THIRD_PARTY_NOTICES.md`). |
| Eingabe-Panel | eigen (~50–100 Zeilen) | – | – | `NSPanel` mit `.nonactivatingPanel`, `.floating`, randlos, schließt bei Fokusverlust/Escape. |
| Status-Badge | eigen (SwiftUI) | – | – | Siehe §7. Agent-Bubble/Orb erst nach dem MVP. |
| System 2 | Anthropic Messages API, eigener schlanker Client (URLSession) | – | – | Kein LLM-Framework nötig. Tool-Use / JSON-Output für Pläne. |
| System 1 | Jev REST API, eigener Client (URLSession) | – | – | Es gibt nur Python- und TS-SDKs; REST ist trivial. |
| Projektdatei | **XcodeGen** (`project.yml`) **(prüfen)** | MIT | brew | Damit der Coding Agent nie `.pbxproj` von Hand editiert. |

Bewusst **nicht** verwenden:
- mac-cua (Python), agent-desktop (Rust, nur via C-FFI), FluidVoice (GPLv3 → kein Code übernehmen).
- Tachikoma / andere LLM-Abstraktionen: unnötige Abhängigkeit für zwei HTTP-Clients.

---

## 4. Architektur

```
┌──────────────── Reflex.app (SwiftUI, LSUIElement, nicht sandboxed) ────────────────┐
│                                                                                       │
│  InputUI                         Overlay                                              │
│   ├ HotkeyService                 ├ StatusPill (oben mittig: Status, Schritt, Stop,   │
│   ├ CommandPanel (NSPanel)        │   Bestätigung riskanter Aktionen)                 │
│   └ VoiceService                  └ VirtualCursorView (Bezier-Animation, Klick-Ring;  │
│                                       transparentes Fenster pro Bildschirm)           │
│                                                                                       │
│  Orchestrator (State Machine)  ◄──────────── Kill-Switch (Hotkey) ────────────►       │
│   ├ System2Client (Claude)   plant, repariert, beantwortet Rückfragen                 │
│   └ System1Client (Jev)      wählt, prüft, bewertet Risiko, erkennt Abweichungen      │
│                                                                                       │
│  Perception                      Actuation                                            │
│   ├ AXSnapshotService (AXorcist)  ├ ActionExecutor: AXPress / setValue / Menü         │
│   ├ ScreenCaptureService (SCK)    ├ Fallback: CGEvent (Maus/Tastatur)                 │
│   └ CandidateBuilder (≤255)       └ Systemaktionen: App öffnen, URL, AppleScript      │
│                                                                                       │
│  DecisionLog (JSONL)   Keychain (API-Keys)   Settings                                 │
└───────────────────────────────────────────────────────────────────────────────────────┘
```

Swift-Module (lokale SPM-Targets im Repo): `ReflexCore` (Modelle, Orchestrator), `Perception`, `Actuation`, `Minds` (System1/System2-Clients), `OverlayUI`, `InputUI`, App-Target `Reflex`.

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

**System 2 (Claude) ist der „Compiler“.** Aus der Nutzeranfrage + aktuellem Kontext (aktive App, Fensterliste, ggf. Screenshot) erzeugt Claude einen **Plan** als JSON. Der Plan beschreibt nicht nur *was* zu tun ist, sondern liefert System 1 auch die **Prüffragen** für jeden Schritt. Claude schreibt also die Jev-Fragen.

**System 1 (Jev) ist der „Executor-Verstand“.** Pro Schritt beantwortet ein einziger gebündelter Jev-Call:
1. **Grounding**: Welches Element ist gemeint? (`choice` über Kandidaten aus dem AX-Baum; sonst `box` auf dem Screenshot)
2. **Risiko**: Ist die Aktion senden/löschen/zahlen/irreversibel? (`noul`)
3. **Vorbedingung**: Ist der erwartete Zustand gegeben (richtige App/Fenster/Dialog)? (`noul`)

Nach der Aktion ein zweiter Call:
4. **Verifikation**: Ist die Nachbedingung erfüllt? (`noul`)
5. **Anomalie**: Ist ein unerwarteter Dialog, Fehler oder Ladezustand sichtbar? (`noul`)
6. **Weiter**: `choice` {`done`, `wait`, `retry`, `escalate`}

**Eskalation (System 1 → System 2)** nur bei Bedarf, mit vollem Kontext (Plan, Schritt, AX-Kandidaten, Screenshot, Jev-Antworten). Claude antwortet mit einem **Plan-Patch** (Schritte ersetzen/einfügen), einer Rückfrage an den Nutzer oder Abbruch.

### 6.2 Plan-Schema (Vorschlag)

```json
{
  "goal": "Notiz 'Einkauf' mit Milch und Brot in Notizen anlegen",
  "steps": [
    {
      "id": "s1",
      "intent": "Notizen-App öffnen",
      "action": { "kind": "open_app", "bundleId": "com.apple.Notes" },
      "precondition": "—",
      "postcondition": "Das Notizen-Fenster ist im Vordergrund sichtbar",
      "risk": "none"
    },
    {
      "id": "s2",
      "intent": "Neue Notiz anlegen",
      "action": { "kind": "press" },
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

`action.kind` (v1): `open_app`, `press`, `type`, `set_value`, `key` (Tastenkürzel), `scroll`, `menu` (Menüpfad), `open_url`, `wait`. `risk`: `none` | `reversible` | `irreversible` (senden, löschen, zahlen, veröffentlichen, Formular absenden).

### 6.3 Ausführungsschleife (Pseudocode)

```
plan = System2.plan(request, context)
for step in plan.steps:
    attempts = 0
    loop:
        snap   = Perception.snapshot(focusApp)          // AX + optional Screenshot
        cands  = CandidateBuilder.build(snap, step.target) // ≤ 255, siehe 6.5
        r1     = System1.decide(state(snap, step, cands), questions: grounding, risk, precondition)
        if needsEscalation(r1): patch = System2.repair(...); apply; continue
        if step.risk == irreversible || r1.risk > 0.5: await User.confirm(step) else abort
        UI.moveCursor(to: target); Actuation.perform(step.action, target)
        snap2  = Perception.snapshot(focusApp) (nach kurzer Settle-Zeit / AX-Observer)
        r2     = System1.decide(state(snap2, step), questions: postcondition, anomaly, next)
        switch r2.next:
            done     -> break
            wait     -> sleep(backoff); continue
            retry    -> attempts += 1; if attempts > 2 -> escalate
            escalate -> patch = System2.repair(...); apply
```

### 6.4 Eskalationsregeln (Startwerte, per Log tunen)

| Signal | Startschwelle | Folge |
|---|---|---|
| Grounding `confidence` | < 0,85 | zuerst `box` auf Screenshot versuchen; dann System 2 |
| Abstand Top-1 zu Top-2 in `probabilities` | < 0,30 | System 2 (mehrdeutig) |
| `precondition` | < 0,5 | System 2 (falscher Zustand) |
| `risk` | > 0,5 oder Plan sagt `irreversible` | **immer Nutzerbestätigung**, nie automatisch |
| `postcondition` nach Aktion | < 0,8 nach 2 Versuchen | System 2 |
| `anomaly` | > 0,6 | System 2 |

Schwellen als Konfiguration, nicht hart codiert.

### 6.5 CandidateBuilder (wichtig für Jev-Qualität)

- Nur Elemente der Ziel-App (eigene PID ausschließen!), nur sichtbare, aktivierbare Rollen (AXButton, AXTextField, AXTextArea, AXMenuItem, AXCheckBox, AXRadioButton, AXPopUpButton, AXLink, AXCell, AXRow …).
- Vorsortierung per Heuristik gegen `target.roleHint` / `textHints` (Titel, Beschreibung, Wert, Hilfe-Text), dann auf ≤255 (praktisch eher ≤60) kürzen.
- Jedes Kandidaten-Label kurz und eindeutig: `e17` → `"AXButton 'Neue Notiz' · Toolbar · x=812,y=44"`.
- Kontext in `state`: App, Fenstertitel, fokussiertes Element, Schritt-Intent, Ziel-Beschreibung.
- Wenn AX dünn ist (Canvas, manche Electron-Apps): `box`-Frage auf skaliertem Screenshot mit `target.description`; Klick per CGEvent auf das Zentrum.

### 6.6 Später (nicht v1): „Gewohnheiten“

Erfolgreich abgelaufene Pläne als parametrisierte **Routinen** speichern. Beim nächsten ähnlichen Auftrag wählt Jev (`choice` über bekannte Routinen + `none`) direkt eine Routine aus, und System 2 wird übersprungen. So entsteht echte Automatisierung durch Wiederholung, wie beim Menschen.

---

## 7. UI-Spezifikation

**Eingabe-Panel**
- Globaler Hotkey (Default ⌥Space, konfigurierbar) öffnet ein zentriertes, randloses `NSPanel` (nicht aktivierend, über Vollbild-Apps, `canJoinAllSpaces` + `fullScreenAuxiliary`), ca. 640×56 px, Glas-Optik.
- Enter startet die Aufgabe, Escape schließt.
- Push-to-talk: zweiter Hotkey (Default: rechte ⌥ halten **(prüfen, ob mit KeyboardShortcuts machbar, sonst CGEventTap)**). Live-Transkript im Panel, Loslassen = absenden.

**Status-Badge (MVP, statt Agent-Bubble)**
- Vorbild (Referenz-Screenshot vom Nutzer): dunkle, abgerundete Pille oben mittig am Bildschirm, ca. 36–44 px hoch. Links ein farbiger Statuspunkt, daneben eine Zeile Text im Format „Tätigkeit · Ziel“ (z. B. „Opening an app · Calculator“, auf Deutsch „Öffne App · Rechner“, „Klicke · Neue Notiz“, „Prüfe Ergebnis…“, „Plane…“), rechts ein abgesetzter **Stop**-Button (Quadrat-Icon + „Stop“).
- Statuspunkt-Farben: orange = handelt (System 1), violett/blau = denkt (System 2), gelb = wartet auf Bestätigung, rot = Fehler, grün = fertig (Badge blendet nach ~2 s aus).
- Optional klein „S1“/„S2“ hinter dem Text als Debug-Hinweis (per Setting abschaltbar).
- Erscheint nur, solange eine Aufgabe läuft. Eigenes nicht aktivierendes `NSPanel` (über Vollbild-Apps, alle Spaces), das Klicks annimmt (für Stop/Bestätigen), aber nie den Fokus stiehlt.
- Bestätigung riskanter Schritte im selben Badge: Text „Senden an X?“ + Buttons **Bestätigen** / **Abbrechen**.
- Alternative während der Entwicklung: dieselben Infos im Eingabe-Panel anzeigen, solange es offen ist.
- **Später (nicht MVP):** animierter Agent-Orb (leuchtende Kugel, z. B. pulsierend beim Denken/Handeln), der neben dem virtuellen Cursor sichtbar ist.

**Virtueller Cursor**
- Eigener Cursor auf dem Overlay, bewegt sich auf einer Bezier-Kurve zum Ziel (Dauer ~250–450 ms, Ease-in-out), Klick-Ring beim Auslösen. Die echte Maus bleibt unberührt, wenn die Aktion über AX läuft. Bei CGEvent-Fallback wird die echte Maus bewegt; dann den virtuellen Cursor ausblenden.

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
5. **Veraltete Elemente:** AX-Referenzen nach jeder Aktion neu holen; vor der Aktion prüfen, ob das Element noch existiert.
6. **Timing:** Nach Aktionen auf AX-Notifications (Observer) oder kurzes Polling warten statt fixer Sleeps.
7. **Electron/Chromium:** AX-Baum oft leer, bis `AXManualAccessibility`/`AXEnhancedUserInterface` gesetzt ist **(prüfen)**. Für v1 native Apps priorisieren.
8. **Retina/Koordinaten:** Screenshot-Pixel ≠ Punkte; Skalierung (Retina + Jev-Downscaling) sauber zurückrechnen; Multi-Monitor-Koordinaten beachten.
9. **Secrets** (Anthropic- und TypeSafe-Key) nur im Keychain, nie in Logs.
10. **Datenschutz:** Screenshots und AX-Texte gehen an externe APIs. In den Einstellungen anzeigen; Sperrliste für Apps (z. B. Passwortmanager, Banking) → dort nie Screenshots/AX senden.

---

## 9. Meilensteine mit Abnahmekriterien

**M0 – Gerüst**
- XcodeGen-Projekt, Module laut §4, signiert, startet als Agent-App ohne Dock-Icon.
- Onboarding-Fenster prüft/öffnet Bedienungshilfen + Bildschirmaufnahme (+ Mikrofon).
- ✔ App startet, Berechtigungen bleiben nach Rebuild erhalten.

**M1 – Eingabe + Overlay (ohne KI)**
- Hotkey öffnet Panel; Push-to-talk mit SpeechAnalyzer; Status-Badge oben mittig mit Stop-Button; virtueller Cursor mit Demo-Animation; Kill-Switch.
- ✔ Text/Sprache landet als String im Orchestrator; Cursor fliegt zu einer Test-Koordinate.

**M2 – Wahrnehmung + Ausführung (ohne KI)**
- AXSnapshot der aktiven App → Kandidatenliste (JSON, Debug-Ansicht); Aktionen press/type/set_value/key/open_app; Screenshot mit Ausschluss eigener Fenster, skaliert ≤1568 px.
- ✔ Debug-Befehl „drücke Element mit Titel X in App Y“ funktioniert in Finder, Notizen, TextEdit.

**M3 – System 1 (Jev)**
- System1Client mit gebündelten Fragen (§6.1), Bild-Upload, Box-Koordinaten-Rückrechnung; DecisionLog (JSONL: Zeit, Schritt, State-Hash, Fragen, Antworten, Latenz).
- ✔ Mit handgeschriebenem Plan (ohne Claude) läuft die Notizen-Aufgabe durch; Latenz pro Jev-Call geloggt.

**M4 – System 2 (Claude) + Eskalation**
- System2Client: `plan()` und `repair()` mit festem JSON-Schema (Tool-Use), Validierung + ein Retry bei ungültigem JSON; Eskalationsregeln §6.4; Bestätigungsdialog.
- ✔ Benchmark-Aufgaben (§10) laufen Ende-zu-Ende; Eskalationen erscheinen im Log mit Grund.

**M5 – Feinschliff**
- Einstellungen (Hotkeys, Schwellen, Modelle, App-Sperrliste), Verlauf, Fehlermeldungen im Status-Badge.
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

- System 2: `claude-sonnet-5-5` als Standard (Planen/Reparieren), optional `claude-opus-5-5` für schwierige Reparaturen. Modell-IDs in Settings, nicht hart codieren.
- System 1: `jev-latest`.
- Keys: `ANTHROPIC_API_KEY`, `TYPESAFE_API_KEY` → beim ersten Start abfragen, im Keychain speichern.

---

## 12. Rahmen für den Coding Agent

- **Build-Umgebung:** Eine macOS-App mit AppKit/SwiftUI lässt sich **nur auf einem Mac mit Xcode 26+** bauen und testen. Läuft der Coding Agent auf einem Linux-Server, muss er per SSH auf einem Mac bauen (`xcodebuild`) oder direkt auf dem Mac laufen. Ohne Mac nur Code schreiben, nicht verifizieren.
- Zielplattform: macOS 26+, Apple Silicon, Swift 6.2, Strict Concurrency.
- GUI, Berechtigungen und Overlays kann der Agent nicht selbst „sehen“. Nach jedem Meilenstein: kurze Testanleitung für den Menschen schreiben (was klicken, was soll passieren).
- Logs über `os.Logger` mit Subsystem `at.reflex` (o. ä.), Kategorien pro Modul.
- Kleine Commits pro Meilenstein; `THIRD_PARTY_NOTICES.md` für übernommenen MIT-Code (open-computer-use, Peekaboo).
- Keine neuen Abhängigkeiten über §3 hinaus ohne Begründung im PR/Commit.

---

## 13. Quellen

- Jev: https://typesafe.ai · https://docs.typesafe.ai/introduction · https://docs.typesafe.ai/quickstart · https://docs.typesafe.ai/images
- AXorcist: https://github.com/openclaw/AXorcist
- KeyboardShortcuts: https://github.com/sindresorhus/KeyboardShortcuts
- open-computer-use: https://github.com/iFurySt/open-codex-computer-use (Fork: https://github.com/Aradotso/OpenAra)
- Peekaboo (Referenz): https://github.com/openclaw/Peekaboo · Visualizer: `docs/visualizer.md`
- Spit (Diktat-Referenz): https://github.com/Draxo-io/spit
- OpenAI Skydive (Vorbild): https://openai.com/index/meet-skydive/
