# VPS-Lauf am 16. Dezember 2026

Branch `dev/s1-s2-hand-brain`. Ausgangspunkt war `f88e21f`.

Jev wählt die Aktion für einfache Aufträge aus der aktuellen Oberfläche und den in der Anfrage genannten Parametern. Claude plant komplexe Aufträge als Folge überprüfbarer Teilziele. Jev führt die Teilziele aus und fordert bei Bedarf eine Reparatur an. Die Ladeprüfung nutzt ein einstellbares Zeitbudget und Backoff. Die Pipeline führt eindeutig adressierte AX-Schreibvorgänge parallel zur Auswertung der vorigen Beobachtung aus. Sie prüft bei einem Fehler die Wiederherstellung des alten Feldwerts, bevor sie sequenziell fortfährt. Der Verlauf zeigt die Aufrufe und ihre Details aus dem JSONL-Trace.

## Commits

| Commit | Änderung |
|---|---|
| `5fcf461` | FoundationNetworking für den Streaming-Adapter importiert |
| `ba76527` | Streaming-Ausgabe des Smoke-Tools auf Swift 6.2 umgestellt |
| `cbf6ba1` | Jev-Routing, Claude-Teilziele, Ladeprüfung, spekulative Fokusprüfung und Trace |
| `149a8b8` | Unabhängige AX-Feldänderungen, Wiederherstellung und Zeitstempel mit Nachkommastellen |
| `8a9078c` | Aufklappbarer Verlauf und Einstellung für die maximale Ladezeit |
| `2edf2a8` | Reparatur bei spekulativer Eingabe mit unklarem Ausgang |

## Geprüft

- Swift 6.2.4 für Ubuntu 24.04 auf ARM64 unter `~/.local/opt/swift-6.2.4` installiert. Der Build lief im regulären Repo mit den Linux-fähigen Zielen einschließlich ReflexCore, Minds, ReflexReplay, Perception, Actuation und DriverHost.
- `swift test --jobs 6` mit 196 Tests in 33 Suites. Die neuen Tests verwenden Fake-Minds und einen simulierten Treiber. Sie prüfen S1 ohne Claude, geordnete Teilziele, Reparatur mit abgeschlossenen Schritten, Lade-Backoff und eine abbrechbare Deadline, parallele Ausführung und Rollback, sequenzielle Ausführung bei Abhängigkeit sowie persistierte Replay-Daten.
- `reflex-replay` mit gemischtem JSONL aus alten und neuen Zeitstempeln und einem lokalen Jev-Testendpunkt. Ein Fall mit übereinstimmender Antwort, keine Fehler und keine übersprungenen Entscheidungen. Es wurden keine Live-Modellanfragen für diesen Smoke-Test gesendet.
- Geänderte macOS-Dateien mit dem Swift-Parser für `arm64-apple-macosx26.0` geprüft. Der Parser prüft die Syntax. Der echte Build und die Typprüfung gegen AppKit und SwiftUI brauchen das macOS-SDK.

## Mac-Abnahme

Auf dem Mac `scripts/build-app.sh Debug` ausführen. Die App mit echtem Treiber und verbundenen Modellen anhand von [Handoff §6.7](HANDOFF.md#67-betrieb-und-mac-abnahme-revision-3) prüfen. Besonders offen sind die Qualität der Live-Routing-Schwellen, die AX-Schreibwege in nativen und Web-basierten Apps, der Ablauf bei Stop während einer bereits begonnenen Eingabe und die Darstellung des Verlaufs. Zum Schreiben auf Web-Oberflächen bleiben die bestehenden sequenziellen Ereignispfade aktiv, wenn das Ziel keinen stabilen AX-Schreibweg anbietet.
