# Quellen & Referenz-Projekte

> Was davon konkret übernommen wird: [`REUSE-ANALYSIS.md`](REUSE-ANALYSIS.md).

Diese Projekte werden **gelesen, nicht importiert**, außer wo ausdrücklich als SPM-Paket vermerkt.
Lokal holen: `scripts/fetch-references.sh` (shallow clones nach `references/`, nicht eingecheckt).
Wer Code übernimmt, trägt ihn mit Lizenz in `THIRD_PARTY_NOTICES.md` ein.

| Projekt | Lizenz | Sprache | Nutzung in Reflex | Worauf schauen |
|---|---|---|---|---|
| [AXorcist](https://github.com/openclaw/AXorcist) | MIT | Swift | **SPM-Abhängigkeit** | AX-Query, Aktionen, Observer |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) | MIT | Swift | **SPM-Abhängigkeit** | Globale Hotkeys, Push-to-talk |
| [Peekaboo](https://github.com/openclaw/Peekaboo) | MIT | Swift | Referenz | Visualizer (`docs/visualizer.md`), Input im Hintergrund, veraltete Element-IDs |
| [open-computer-use](https://github.com/iFurySt/open-codex-computer-use) | MIT | Swift | Referenz | `SoftwareCursorOverlay`, Cursor-Motion-Model |
| [Atd](https://github.com/JUNERDD/Atd) | MIT | TypeScript / Rust | Referenz | Fertiger macOS-Desktop-Agent: Panel-UX (⌘⇧Space), Berechtigungs-Onboarding, Computer-use-Steuerung und Freigaben pro App, Signierung/Notarisierung. Siehe `DESIGN.md`, `apps/`, `crates/`. |
| [agent-desktop](https://github.com/vercel-labs/agent-desktop) | Apache-2.0 | Rust | Referenz | AX-Baum als JSON mit Refs pro Element, Snapshot→Act→Snapshot-Schleife, Filter für interaktive Elemente (`-i`), Umgang mit Permissions. Gute Vorlage für den **CandidateBuilder** (§6.5). Optional als Notfall-CLI. |
| [Spit](https://github.com/Draxo-io/spit) | MIT | Swift | Referenz | Hotkey + Diktat |
| [WhisperKit](https://github.com/argmaxinc/WhisperKit) | MIT (prüfen) | Swift | Fallback für Sprache | – |

## Hinweise

- **agent-desktop**: Das Handoff (§3) schließt es als *Abhängigkeit* aus (Rust, nur via C-FFI). Das gilt weiter: Wir binden es nicht ein, lesen aber den Code für Snapshot-Format und Element-Filterung. Apache-2.0: bei übernommenem Code NOTICE-Datei und Änderungsvermerk beachten.
- **Atd**: konkurrierendes Produkt mit ähnlichem Ziel, aber TypeScript/Electron-Stack. Wertvoll für UX- und Produktentscheidungen, nicht für Swift-Code.
