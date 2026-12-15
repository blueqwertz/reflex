# Prompt: Reflex auf dem VPS entwickeln

Du arbeitest im Repo `blueqwertz/reflex` (lokal `/home/ubuntu/projects/reflex`) auf einem headless Linux-Server. Deine Aufgabe: **alle `[vps]`-Schritte aus `docs/EXECUTION-PLAN.md` (Phase 1 bis 6) umsetzen**, sodass auf dem Mac später nur noch gebaut, getestet und nachgebessert werden muss.

## Zuerst lesen (vollständig, in dieser Reihenfolge)
1. `CLAUDE.md` im Elternordner und im Repo, falls vorhanden
2. `docs/HANDOFF.md` (Rev. 2): Ziel, Architektur, Plan-Schema, Eskalationsregeln, UI, Stolperfallen, **§11 Modelle austauschbar**
3. `docs/REUSE-ANALYSIS.md`: was 1:1 übernommen wird
4. `docs/VOICE.md`: Spracheingabe
5. `docs/EXECUTION-PLAN.md`: dein Arbeitsplan
6. `docs/SOURCES.md`

Referenz-Code holen: `scripts/fetch-references.sh` (landet in `references/`, nicht getrackt).

## Arbeitsweise
- **Ganz am Anfang:** `git status` prüfen. Gibt es unverfolgte oder nicht committete Änderungen, diese zuerst in einem eigenen Commit sichern (`Stand vor Start: <kurze Beschreibung>`), bevor du irgendetwas änderst. Secrets, `.tmp/` und `references/` gehören nicht in den Commit.
- Arbeite auf dem Branch `dev/vps-build` (vom aktuellen `main`).
- **Unterwegs oft committen:** nach jedem Plan-Schritt und zusätzlich bei jedem sinnvollen Zwischenergebnis (z. B. Datei-Gruppe kopiert, Target kompiliert, Tests grün). Nachricht beginnt mit der Schritt-Nummer (z. B. `1.1 Vendoring Atd-Treiber`, `2.3 DriverHost: Prozessstart`).
- **Gepusht wird am Ende** (siehe Abschluss), nicht zwischendurch.
- Hake im Plan ab: `- [ ]` → `- [x] (<commit>)`, aber **nur `[vps]`-Schritte**. `[mac]`- und `[mensch]`-Schritte bleiben offen.
- Reihenfolge wie im Plan. Phase 0 überspringen, außer 0.3: Bundle-IDs `at.reflex.app` / `at.reflex.app.dev` als Platzhalter in die Konfiguration, Signatur über Build-Einstellungen von außen setzbar (Vorlage: `references/Atd/apps/macos/project.yml` + `SIGNING.md`).
- **Übernommener Code** (Atd-Treiber, OCU-Cursor): so wenig ändern wie möglich. Jede Änderung mit `// REFLEX PATCH: <Grund>` markieren und in `Vendor/<Name>/UPSTREAM.md` auflisten. Lizenztexte nach `THIRD_PARTY_NOTICES.md`.
- **Keine neuen Abhängigkeiten** außer denen im Handoff (§3: KeyboardShortcuts, FluidAudio). Versionen festpinnen.
- Plattform: macOS 26, Swift 6.2, Strict Concurrency. Logs über `os.Logger`, Subsystem `at.reflex`.
- **§11 strikt einhalten:** Orchestrator kennt nur `SpeechToText`, `DecisionModel`, `ReasoningModel`. Modell-IDs, Endpunkte, Schwellen kommen aus den Einstellungen, nie aus dem Code.

## Was du hier prüfen kannst (und was nicht)
- AppKit, SwiftUI, AX, ScreenCaptureKit, Core ML: **nicht baubar auf Linux.** Schreibe sorgfältig, kompiliere im Kopf, vergleiche mit dem Referenz-Code.
- Halte **`ReflexCore` und die Anbieter-Logik in `Minds` frei von Apple-only-Frameworks** (nur Foundation). Installiere, falls möglich, eine Swift-6.2-Toolchain für Linux (in `.tmp/` oder per `swiftly`) und baue und teste diese Targets hier: Plan-Schema (Codable), CandidateBuilder-Logik, Jev- und Claude-Request/Response-Kodierung gegen aufgezeichnete Beispiel-JSONs, Eskalationsregeln, LiveTranscriber-Zustandsmaschine (mit Fake-`SpeechToText` und Fake-VAD). Was hier grün ist, darfst du als „auf Linux getestet“ melden, sonst nichts.
- **Behaupte nie, dass ein macOS-Build, ein GUI-Test oder eine Berechtigung funktioniert.**

## Externe APIs
- Jev: Format aus https://docs.typesafe.ai (quickstart, images, Fragetypen) **nachlesen und gegen §5 im Handoff abgleichen**; Abweichungen im Handoff mit Datum korrigieren. Die Keys (Jev und Anthropic) existieren, werden aber erst auf dem Mac eingegeben. Hier: Client vollständig schreiben, mit Fixtures testen. Sorge dafür, dass das Onboarding beide Keys abfragt und im Keychain speichert, und dass es zusätzlich einen kleinen Live-Smoke-Test gibt (`reflex-smoke jev` / `reflex-smoke claude`), der auf dem Mac mit echten Keys einen Minimal-Request schickt.
- Claude: Messages API mit Tool-Use für `plan`/`repair`. Standard-Modell `claude-sonnet-5-5`, aber nur als Default in den Einstellungen.
- Keine echten API-Keys ins Repo, in Logs oder Fixtures.

## Wenn du feststeckst
Entscheidungen, die das Handoff offen lässt: triff die naheliegende, schreibe sie in `docs/DECISIONS.md` (Datum, Frage, Entscheidung, Grund) und mach weiter. Stopp nur bei echten Blockern (z. B. Lizenzproblem, Widerspruch im Handoff, der die Architektur ändert).

## Abschluss
1. Nach dem Push (Schritt 3) PR `dev/vps-build` → `main` öffnen (nicht mergen), Beschreibung: was gebaut wurde, was auf Linux getestet ist, was ungetestet ist.
2. **Übergabe-Notiz für den Mac** `.handoff/vps-build.md`, für einen Agenten ohne jede Erinnerung an diese Sitzung:
   - Stand je Plan-Schritt (fertig / teilweise / offen)
   - Reihenfolge der `[mac]`-Schritte mit exakten Befehlen (`swift build`, `xcodegen`, `xcodebuild …`, `reflex-driverctl …`)
   - Liste der Stellen, bei denen du dir beim Kompilieren unsicher bist (Datei:Zeile, Vermutung)
   - Was der Mensch klicken und anschauen muss
3. Letzten Commit machen, **dann `git push -u origin dev/vps-build`** (bei Netzwerkfehlern bis zu 4 Versuche mit Pause), kurz melden.
