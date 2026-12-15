# Benchmarks

## Planen (Phase 7, 15.12.2026)

`reflex-smoke planbench --image <1568×980 JPEG> --variants current,planner,or-qwen-cerebras-noimg --reps 2`
auf dem MacBook (macOS 27.2). 9 feste Anfragen (Benchmark-Aufgaben §10 und echte Befehle aus dem
DecisionLog), Varianten abwechselnd im selben Lauf, je 18 Calls. „Checks“ = grobe Prüfung pro
Anfrage (richtige App, Text getippt, Mail nicht gesendet …). Ausführung auf dem Mac nicht enthalten,
nur der Planungs-Call.

| Variante | Modell | Bild | Pläne gültig | Checks | Median | p90 | Ausgabe-Tokens | $/Plan |
|---|---|---|---|---|---|---|---|---|
| vorher (`current`) | `claude-sonnet-5-5`, effort medium | ja | 18/18 | 18/18 | 3,70 s | 5,50 s | 885 | 0,0153 |
| **neu (`planner`)** | `deepseek/deepseek-v4.1-flash-1214` über OpenRouter (Fireworks ultrafast u. a.), Reasoning aus, striktes JSON-Schema | nein | 18/18 | 18/18 | **1,08 s** | **2,46 s** | 536 | 0,0010 |
| verworfen | `qwen/qwen3.8-27b` über OpenRouter → Cerebras, Schema nur im Prompt | nein | 13/18 | 12/18 | 0,81 s | 1,41 s | 807 | 0,0022 |

Weitere Läufe (je 1–2 Runden, nicht im selben Lauf wie oben, daher nur zur Richtung):
- Sonnet effort `low` 4,0 s, ohne Bild 4,0 s; Haiku 5.5 ohne Denken 3,6 s (schreibt mehr Tokens). Claude-Varianten bleiben bei 3,5–4,5 s: die Zeit steckt in der Ausgabe (~200 Tokens/s).
- Kompaktes Schema (optionale Felder bzw. `anyOf` je Aktionsart) bei Claude: schlechtere Pläne (fehlende Pflichtangaben, abgebrochene Pläne) → verworfen.
- DeepSeek V4.1 Flash mit Bild: Median 1,14 s, p90 3,9 s; ohne Bild 0,95 s / 2,0 s, Checks gleich → erster Plan standardmäßig ohne Bild (`planScreenshot`), Reparaturen mit Bild.
- GLM 5.3 Flash: Reasoning nicht abschaltbar (400). Nemotron 3.5 Super VL: 2,2 s, 6/9 Checks.
- Prompt-Caching (System + Tools) wirkt: ~2.200 Tokens Cache-Lesen pro Claude-Call.

Qualität: Pläne von DeepSeek sind vergleichbar, mit Macken (erfindet bei „Mail an mich selbst“ den Empfänger „me“). Abgefedert durch: Anfragen mit Senden/Löschen/Zahlen u. ä. plant direkt Sonnet; enthält ein schneller Plan einen `irreversible`-Schritt, plant Sonnet neu; Fehler des Planers → Sonnet; Reparaturen bleiben bei Sonnet/Opus.

Noch nicht gemessen: Wirkung von Vorabruf (Kontext + Verbindung beim Öffnen des Panels) und Plan-Cache in der laufenden App; Gesamtdauer echter Aufgaben (5.3).
