<div align="center">

# ⚡ Reflex

**Ein macOS-Agent, der denkt wie ein Mensch: einmal bewusst planen, dann reflexartig handeln.**

![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)
![UI](https://img.shields.io/badge/UI-SwiftUI-0A84FF)
![Status](https://img.shields.io/badge/status-Code%20(VPS)%20fertig%20%2F%20Mac--Test%20ausstehend-yellow)

</div>

---

Hotkey drücken, Aufgabe tippen oder sagen, zusehen:

> „Leg in Notizen eine Notiz *Einkauf* mit Milch und Brot an.“

Oben am Bildschirm erscheint eine schlichte Status-Pille, ein virtueller Cursor fährt zu den Zielen, und der Agent bedient die App über die **macOS Accessibility-API**. Pixel-Klicks nutzt er nur als Fallback.

## 🧠 Die Idee: System 2 + System 1

Reflex wählt nicht zwischen einem „klugen, langsamen“ und einem „schnellen, dummen“ Modell, sondern lässt beide zusammenarbeiten:

| | Rolle | Modell | Tempo |
|---|---|---|---|
| **System 2** | *Der Compiler.* Versteht die Absicht, plant die Schritte, schreibt für jeden Schritt die Prüffragen und repariert den Plan, wenn etwas schiefgeht. | Claude (Anthropic) | Sekunden, selten |
| **System 1** | *Der Executor-Verstand.* Wählt das richtige Element, prüft Vor- und Nachbedingungen, erkennt Risiko und Anomalien. | Jev (TypeSafe AI) | ~100–150 ms, pro Schritt |

```
 Anfrage ──► System 2: Plan + Prüffragen
                │
                ▼
     ┌──► Wahrnehmung (AX-Baum, Screenshot)
     │          │
     │          ▼
     │    System 1: Welches Element? Riskant? Vorbedingung ok?
     │          │
     │          ▼
     │    Aktion (AXPress / setValue / Tastatur …)  ── riskant? ──► Nutzer bestätigt
     │          │
     │          ▼
     │    System 1: Erledigt? Anomalie? done / wait / retry / escalate
     │          │
     └──────────┤
                └── escalate ──► System 2: Plan-Patch, Rückfrage oder Abbruch
```

Wie beim Menschen: Eine Überweisung überlegt man sich einmal bewusst, das Klicken danach läuft automatisch. Erst wenn etwas Ungewohntes passiert, denkt man wieder nach.

## ✨ Geplante Features (MVP)

- **Spotlight-artiges Eingabefeld** per globalem Hotkey (⌥Space), Text oder Push-to-talk mit **lokaler Live-Transkription** (Cohere Transcribe 2, Text läuft beim Sprechen mit)
- **Status-Badge oben mittig** mit farbigem Statuspunkt, aktuellem Schritt („Klicke · Neue Notiz“) und Stop-Button
- **Virtueller Cursor** mit Bezier-Animation und Klick-Ring; die echte Maus bleibt unberührt
- **Bestätigung riskanter Aktionen** (senden, löschen, zahlen) direkt im Badge
- **Kill-Switch** über Stop-Button, ⌃⌥⎋ oder Escape
- **DecisionLog** (JSONL) für jede Entscheidung, Grundlage zum Tunen der Schwellen
- **Datenschutz:** Sperrliste für Apps (Passwortmanager, Banking), API-Keys nur im Keychain

## 🔄 Modelle austauschbar

Sprache, Entscheiden und Denken laufen hinter eigenen Schnittstellen (`SpeechToText`, `DecisionModel`, `ReasoningModel`). Welches Modell dahinter steckt, ist eine Einstellung. So kann Reflex immer das beste aktuelle Modell nutzen.

## 🏗️ Architektur

| Modul | Aufgabe |
|---|---|
| `InputUI` | Hotkey, Command-Panel (`NSPanel`), Spracheingabe |
| `OverlayUI` | Status-Pille, virtueller Cursor (1:1 aus open-computer-use) |
| `ReflexCore` | Modelle, Orchestrator (State Machine), Eskalationsregeln |
| `Minds` | `System2Client` (Claude), `System1Client` (Jev) |
| `Perception` | CandidateBuilder (≤ 255 Kandidaten), ScreenCaptureKit |
| `Actuation` | Plan-Aktion → Treiber-Primitive, App öffnen / URL |
| `DriverHost` | Verbindung zu `reflex-driver`: AX-Snapshot, AX-Aktionen, CGEvent-Fallback (Treiber 1:1 aus Atd) |

**Übernommen (1:1, vendored):** Computer-use-Treiber aus [Atd](https://github.com/JUNERDD/Atd) · virtueller Cursor aus [open-computer-use](https://github.com/iFurySt/open-codex-computer-use)
**Pakete:** [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) · [FluidAudio](https://github.com/FluidInference/FluidAudio) (Cohere Transcribe 2) · ScreenCaptureKit · XcodeGen
**Referenz-Code (nur lesen):** [Peekaboo](https://github.com/openclaw/Peekaboo) · [agent-desktop](https://github.com/vercel-labs/agent-desktop) · [Spit](https://github.com/Draxo-io/spit)

Selbst gebaut wird nur das Verbindungsstück: Orchestrator, CandidateBuilder, Jev- und Claude-Client, Status-Pille, Eingabe-Panel.

Alle Quellen mit Lizenz und Zweck: [`docs/SOURCES.md`](docs/SOURCES.md). Lokal holen mit `scripts/fetch-references.sh`.

## 🗺️ Roadmap

| | Meilenstein | Abnahme |
|---|---|---|
| ⬜ | **M0** Gerüst | App startet ohne Dock-Icon, Berechtigungen überleben Rebuilds |
| ⬜ | **M1** Eingabe + Overlay | Text/Sprache landen im Orchestrator, Cursor fliegt zu Test-Koordinate |
| ⬜ | **M2** Wahrnehmung + Ausführung | „Drücke Element X in App Y“ klappt in Finder, Notizen, TextEdit |
| ⬜ | **M3** System 1 (Jev) | Handgeschriebener Plan läuft in Notizen durch, Latenz geloggt |
| ⬜ | **M4** System 2 (Claude) + Eskalation | Benchmark-Aufgaben laufen Ende-zu-Ende |
| ⬜ | **M5** Feinschliff | Einstellungen, Verlauf, Replay-Tool |

## 📋 Anforderungen

- macOS 26+, Apple Silicon
- Xcode 26+, Swift 6.2 (Strict Concurrency)
- API-Keys: `ANTHROPIC_API_KEY`, `TYPESAFE_API_KEY` (werden beim ersten Start abgefragt und im Keychain gespeichert)
- Berechtigungen: Bedienungshilfen, Bildschirmaufnahme, Mikrofon

> [!IMPORTANT]
> Bauen und Testen geht nur auf einem Mac. Die App läuft **ohne Sandbox**, weil sie andere Apps über die Accessibility-API steuert.

## 📚 Dokumentation

Die vollständige Spezifikation (Architektur, Jev-API, Plan-Schema, Eskalationsregeln, UI, Stolperfallen, Benchmarks) steht in **[`docs/HANDOFF.md`](docs/HANDOFF.md)**, der Ausführungsplan in [`docs/EXECUTION-PLAN.md`](docs/EXECUTION-PLAN.md), die Referenz-Projekte in [`docs/SOURCES.md`](docs/SOURCES.md), und was wir daraus übernehmen in [`docs/REUSE-ANALYSIS.md`](docs/REUSE-ANALYSIS.md).

---

<div align="center"><sub>Status: Alle VPS-Schritte (Phasen 1–6) sind gebaut und auf Linux getestet, soweit Linux das kann. Der Build auf macOS und alle Tests am Mac stehen aus.</sub></div>
