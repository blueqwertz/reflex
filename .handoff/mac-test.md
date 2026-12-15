# Übergabe: Mac-Test (dev/vps-build)

Stand 2026-12-15, macOS 27.2, Xcode 27.3, Swift 6.4.4.

## Läuft
- **1.3** Treiber (`Vendor/AtdDriver`, release) mit `reflex-driverctl`: Finder, Notizen, TextEdit. Alle sechs Fähigkeiten ✓.
  Patches: `WindowLocator` überspringt unbenannte Hilfsfenster (75900e9); driverctl `perform` mit `--max 2000` und Tippen nur in fokussierte Textrollen (98f33e7).
- **2.8 / M0** App baut signiert (`REFLEX_CODE_SIGN_IDENTITY`, `REFLEX_DEVELOPMENT_TEAM=QT5FADU87P`), kein Dock-Icon, Rechte überleben Rebuild.
  Build-Fixes: 6db09fd, cc38526, b7da415.
- Live-Checks `reflex-smoke jev` und `reflex-smoke claude` grün (Schlüssel aus Keychain).

## Befunde
- Notizen: Toolbar-Elemente liegen im AX-Baum bei Index ~830, Standard-Snapshot (600) schneidet sie ab. Betrifft auch den Orchestrator, falls er mit Standard-`maxElements` arbeitet.
- Notizen meldet `AXFocused` auf vielen Seitenleisten-Zellen.
- Reflex (LSUIElement) reagiert nicht auf AppleScript `quit`; Beenden über Menüleisten-Icon oder SIGTERM.
- `xcodebuild` meldet CoreDevice-/CoreSimulator-Plugin-Fehler; harmlos für macOS-Builds.

## Nächster Schritt
- **2.9** Sichtprüfung M1 (Hotkey ⌥Space, Debug → Cursor-Demo, Pille, Stop und ⌃⌥⎋) durch den Menschen.
- Dann 3.4/3.5 (Sprache), 4.5, 5.3.

## Offen
- Keine Issues angelegt.
