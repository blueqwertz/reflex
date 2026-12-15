# Prompt: Reflex auf dem Mac bauen, testen, nachbessern

Du arbeitest auf dem Mac (macOS 26, Xcode 26) im Repo `blueqwertz/reflex`. Auf dem Linux-Server wurde der Code geschrieben, aber **nichts davon wurde auf macOS gebaut oder getestet**. Deine Aufgabe: alle `[mac]`-Schritte aus `docs/EXECUTION-PLAN.md` abarbeiten und die Fehler beheben, die dabei auftauchen.

## Zuerst
0. `git status`: Gibt es unverfolgte oder nicht committete Änderungen, diese zuerst in einem eigenen Commit sichern (`Stand vor Start: …`). Keine Secrets committen.
1. `git fetch && git checkout dev/vps-build && git pull` (oder den Branch, den die Übergabe-Notiz nennt)
2. `.handoff/vps-build.md` **vollständig** lesen, dann `docs/EXECUTION-PLAN.md`, `docs/HANDOFF.md`, `docs/REUSE-ANALYSIS.md`, `docs/VOICE.md`
3. `scripts/fetch-references.sh` ausführen (Referenz-Code in `references/`)
4. Prüfen: `xcodebuild -version` ≥ 26, `swift --version` ≥ 6.2, `xcodegen --version`

## Reihenfolge (kritischer Pfad zuerst)
1. **1.3**: `Vendor/AtdDriver` bauen, mit `reflex-driverctl` Finder, Notizen, TextEdit testen. Erst wenn das läuft, weiter.
2. **2.8 / 2.9**: App bauen, Onboarding, Rechte nach Rebuild prüfen, Cursor-Demo, Pille, Hotkeys.
3. **3.4 / 3.5**: Spracheingabe messen (erst `fluidaudiocli`, dann in der App).
4. Keys: Der Mensch gibt Jev- und Anthropic-Key im Onboarding ein (Keychain, nie ins Repo, nie in Logs). Dann zuerst `reflex-smoke jev` und `reflex-smoke claude`, danach **4.5** und **5.3**.

## Regeln
- Fehler im übernommenen Code (Atd-Treiber, OCU-Cursor): minimal patchen, `// REFLEX PATCH: <Grund>`, in `Vendor/<Name>/UPSTREAM.md` eintragen.
- Oft committen: ein Commit pro behobenem Problem und bei jedem Zwischenergebnis (z. B. Target baut, Test grün). Gepusht wird am Ende.
- Plan-Schritte erst abhaken, wenn die Abnahme wirklich erfüllt ist (`- [x] (<commit>)`).
- GUI, Berechtigungen und Overlays kannst du nicht selbst sehen: Schreibe für jeden Sichtprüfungs-Schritt eine kurze Anleitung für den Menschen (was klicken, was soll passieren) und **warte auf seine Rückmeldung**, bevor du ihn abhakst.
- Messwerte (Latenzen, Speicher) in `docs/VOICE.md` bzw. `docs/BENCHMARKS.md` eintragen.
- Probleme, die du nicht lösen kannst, als GitHub-Issue anlegen (Titel mit Plan-Schritt, Schritte zum Nachstellen, Log-Auszug ohne Secrets).

## Abschluss
Übergabe-Notiz `.handoff/mac-test.md` aktualisieren (was läuft, was nicht, nächster Schritt, offene Issues), committen, **dann pushen** (bei Netzwerkfehlern bis zu 4 Versuche).
