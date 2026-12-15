# Quellen & Referenz-Projekte

> Was davon konkret übernommen wird: [`REUSE-ANALYSIS.md`](REUSE-ANALYSIS.md).

Diese Projekte werden **gelesen, nicht importiert**, außer wo ausdrücklich als SPM-Paket vermerkt.
Lokal holen: `scripts/fetch-references.sh` (shallow clones nach `references/`, nicht eingecheckt).
Wer Code übernimmt, trägt ihn mit Lizenz in `THIRD_PARTY_NOTICES.md` ein.

| Projekt | Lizenz | Sprache | Nutzung in Reflex | Worauf schauen |
|---|---|---|---|---|
| [AXorcist](https://github.com/openclaw/AXorcist) | MIT | Swift | ~~SPM-Abhängigkeit~~ **verworfen** | Ersetzt durch den Atd-Treiber. Nur Reserve, falls AX-Observer gebraucht werden. |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) | MIT | Swift | **SPM-Abhängigkeit** | Globale Hotkeys, Push-to-talk |
| [Peekaboo](https://github.com/openclaw/Peekaboo) | MIT | Swift | Referenz | Visualizer (`docs/visualizer.md`), Input im Hintergrund, veraltete Element-IDs |
| [open-computer-use](https://github.com/iFurySt/open-codex-computer-use) | MIT | Swift | **Vendoring 1:1** (Cursor) + Referenz | `SoftwareCursorOverlay`, `CursorMotionModel`, Glyph-Renderer, `CursorWindowAnchor` → `Vendor/OCUCursor`. Docs zu Klick-/Wert-Verifikation. |
| [OpenAra](https://github.com/reason-machines/OpenAra) | MIT | Swift | Asset + Referenz | Fork von open-computer-use. Cursor-Grafik `openara-cursor-graphite-256.png` → `Vendor/OCUCursor/Sources/OCUCursor/Resources` (Lizenz in `Vendor/OCUCursor/LICENSE-OpenAra`); Vorbild für aufrechtes Zeichnen ohne Nebel. |
| [Atd](https://github.com/JUNERDD/Atd) | MIT | Swift / TypeScript | **Vendoring 1:1** (Treiber) + Referenz | `AIComputerDriver{,Kit}` → `Vendor/AtdDriver` als Hilfsprozess `reflex-driver`; `DriverClient` adaptiert. Außerdem Vorlage für: Panel-UX (⌘⇧Space), Berechtigungs-Onboarding, Computer-use-Steuerung und Freigaben pro App, Signierung/Notarisierung. Siehe `DESIGN.md`, `apps/`, `crates/`. |
| [agent-desktop](https://github.com/vercel-labs/agent-desktop) | Apache-2.0 | Rust | Referenz | AX-Baum als JSON mit Refs pro Element, Snapshot→Act→Snapshot-Schleife, Filter für interaktive Elemente (`-i`), Umgang mit Permissions. Gute Vorlage für den **CandidateBuilder** (§6.5). Optional als Notfall-CLI. |
| [Spit](https://github.com/Draxo-io/spit) | MIT | Swift | Referenz | Modifier-Hotkey |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Apache-2.0 | Swift | **SPM-Abhängigkeit** | `CoherePipeline` (Cohere Transcribe 2.0 / Nano auf Core ML), Silero-VAD. Siehe `VOICE.md`. |
| [Cohere Transcribe 2.0 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) | Apache-2.0 | Modell | **Modell** (über FluidAudio) | Lokale Spracherkennung, 14 Sprachen |
| [cohere-transcribe-ui](https://github.com/simonw/cohere-transcribe-ui) | Apache-2.0 | Python/JS/Zig | Referenz | Live-Schleife `server.py` `LiveSession` → Vorlage für `LiveTranscriber` |
| [earshot](https://huggingface.co/spaces/rjwittams/earshot) | Apache-2.0 | JS (ONNX Web) | Referenz | `js/live.js`: dieselbe Live-Logik, plus Drosselung der Zwischenstände |

## Hinweise

- **agent-desktop**: Das Handoff (§3) schließt es als *Abhängigkeit* aus (Rust, nur via C-FFI). Das gilt weiter: Wir binden es nicht ein, lesen aber den Code für Snapshot-Format und Element-Filterung. Apache-2.0: bei übernommenem Code NOTICE-Datei und Änderungsvermerk beachten.
- **Atd**: konkurrierendes Produkt mit ähnlichem Ziel. Der Agent läuft in TypeScript, die macOS-Shell ist aber natives Swift (~196k Zeilen); daraus stammt der Treiber.
