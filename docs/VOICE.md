# Spracheingabe: lokal und live mit Cohere Transcribe 2

> Stand 15.12.2026. Ergebnis aus dem Lesen von Code und Doku. Gebaut und gemessen wurde nichts (Linux-Rechner, kein Mac).
> Quellen lokal in `references/` (nicht getrackt): `FluidAudio` (`e2097ea`), `cohere-transcribe-ui` (simonw), `earshot` (rjwittams).

## Ziel

So wie die Spracheingabe in der Claude-App: Man spricht, der Text erscheint **sofort und läuft mit**, wird während des Sprechens noch korrigiert und steht nach einer Pause fest. Das Ganze **lokal**, weil es schneller ist und nichts das Gerät verlässt.

## Entscheidung

| | Wahl | Begründung |
|---|---|---|
| Modell | **Cohere Transcribe 2.0 Nano** (450M, Apache 2.0, seit 07.12.2026), optional **2.0** (2B) | Laut Modellkarte genauer als das alte Transcribe bei einem Viertel der Größe, 14 Sprachen inkl. Deutsch, Spracherkennung, Modus *verbatim*/*clean*, Wort-Zeitstempel, halluziniert kaum bei Stille. |
| Laufzeit | **FluidAudio** (Swift-Paket, Apache 2.0) mit `CoherePipeline`, Core ML auf der Neural Engine | Läuft nativ in unserer Swift-App, ohne Python und ohne Server. Unterstützt beide Varianten: `model: .transcribe2Nano` und `.transcribe2`. Lädt die Core-ML-Modelle selbst von Hugging Face. |
| Pausen-Erkennung (VAD) | **Silero-VAD aus FluidAudio** (`VadManager.processStreamingChunk`) | Neuronal und damit robuster als die Energie-Schwelle, die simonw und Earshot nutzen. Ist im selben Paket schon drin. |
| Live-Logik | **eigen, ~200 Zeilen**, 1:1 nach `cohere-transcribe-ui/server.py` (`LiveSession`) bzw. Earshot `js/live.js` | Weder FluidAudio noch ein anderes Swift-Paket hat einen Live-Modus für Cohere. Die Logik ist aber klein und bei beiden Vorlagen identisch. |
| Fallback | Apple `SpeechAnalyzer` (macOS 26) | Falls das Modell noch lädt oder der Download fehlt. Kein Fremdpaket. |

**Damit ersetzt Cohere Transcribe 2 den bisher geplanten SpeechAnalyzer als Hauptweg.** WhisperKit und die SFSpeechRecognizer-Vorlage aus Spit fallen weg.

## So funktioniert „live“ (aus den Vorlagen übernommen)

Cohere Transcribe ist kein Streaming-Modell, es schreibt immer einen ganzen Abschnitt auf einmal. Der Live-Eindruck entsteht durch einen Trick, den simonw und Earshot gleich umsetzen:

1. Das Mikrofon liefert 16-kHz-Mono-Audio. Die VAD erkennt, wann ein Satz („Äußerung“) beginnt; 0,5 s davor werden mitgenommen.
2. Solange gesprochen wird, wird die **offene Äußerung alle 0,3 s komplett neu transkribiert**. Das ist der vorläufige Text, er erscheint grau bzw. halbtransparent und darf sich noch ändern.
3. Nach **1 s Stille** wird die Äußerung ein letztes Mal transkribiert und **festgeschrieben** (Text wird solide).
4. Wird eine Äußerung länger als **20 s**, wird an der leisesten Stelle in den letzten 5–2 s geteilt; der Rest läuft als neue Äußerung weiter (erstes Wort klein, wenn der Satz nicht endete).
5. Äußerungen mit weniger als 0,25 s Sprache werden verworfen.
6. Festschreiben hat Vorrang vor neuen Zwischenständen. Rechnet das Gerät zu langsam, gibt es weniger Zwischenstände (Earshot: höchstens 60 % der Zeit für Zwischenstände).

Parameter aus `server.py`: `END_SILENCE = 1.0`, `MIN_SPEECH = 0.25`, `PARTIAL_EVERY = 0.3`, `MAX_SEGMENT = 20.0`, `COMMIT_HOLDBACK = 2.0`. Bei uns in den Einstellungen, nicht hart codiert.

## Passt das ins Zeitbudget?

Der Core-ML-Encoder hat ein **festes 35-s-Fenster**: Jeder Zwischenstand kostet ungefähr einen vollen Encoder-Lauf, egal wie lang die Äußerung ist. Laut FluidAudio-Doku (M5 Pro, Neural Engine):

| | 2.0 Nano | 2.0 (2B) |
|---|---|---|
| Encoder pro 35-s-Fenster | 70–95 ms | ~1,3 s |
| Decoder pro Token | ~2,5 ms | ~8,5 ms |
| Grob für einen Satz (~25 Tokens) | **~150 ms** | **~1,5 s** |
| Speicher | ~80 MB RSS, Download ~560 MB (INT8-Encoder + FP16-Decoder + Zeitstempel-Köpfe) | ~4,2 GB RSS, Download ~4 GB (nur FP16; INT8 zerstört das Modell laut FluidAudio) |

Folgerung:
- **Nano schafft 0,3-s-Zwischenstände locker.** Das ist der Standard.
- **Das große Modell ist für Live-Zwischenstände zu langsam.** Sinnvoll ist eine Mischform: Zwischenstände mit Nano, das **Festschreiben** nach der Pause mit 2.0. Dafür müssen beide Modelle geladen sein (~4,3 GB). Als Einstellung „Genauigkeit: Standard / Hoch“, Standard = nur Nano.
- Diese Zahlen sind von FluidAudio, nicht von uns gemessen. Auf dem Mac zuerst mit `fluidaudiocli cohere-transcribe` nachmessen.

## Stolperfallen

1. **Sprache vorgeben.** Die automatische Erkennung ist erst ab etwa 4 s Audio zuverlässig; Befehle an Reflex sind oft kürzer. → Sprache aus den Einstellungen setzen (Standard: Deutsch), „automatisch“ nur als Option. Bei gemischten Befehlen („Öffne Safari und geh auf *github.com*“) bleibt die Sprache Deutsch; das ist unproblematisch.
2. **Modus.** Für Befehle `clean` (ohne „äh“), für Diktat-Text eher `verbatim`. Standard: `clean`.
3. **Erster Start.** Modelle werden beim ersten Mal geladen und für die Neural Engine kompiliert (kann einige Sekunden dauern). → Im Onboarding vorab laden, Fortschritt zeigen, bis dahin SpeechAnalyzer als Fallback.
4. **Mikrofon-Berechtigung** (`NSMicrophoneUsageDescription`) gehört ins Onboarding (M0).
5. **Echo.** Mikrofon mit Echo-Unterdrückung öffnen (Voice-Processing-I/O von `AVAudioEngine`), sonst hört das Modell Systemtöne mit.
6. **FluidAudio ≠ FluidVoice.** Das Handoff schließt *FluidVoice* (GPLv3-App) aus. *FluidAudio* ist das separate Swift-SDK unter Apache 2.0 und darf als Abhängigkeit genutzt werden. FluidAudio bezeichnet die Cohere-Integration selbst als **Beta**.

## UI (Eingabe-Panel)

- Rechte ⌥ halten: Panel öffnet sich, Mikrofon an, ein kleiner Pegel zeigt, dass zugehört wird.
- Vorläufiger Text in Sekundärfarbe, festgeschriebener Text in Primärfarbe. Korrekturen kurz hervorheben (simonw lässt sie aufblitzen).
- Loslassen: Die offene Äußerung wird sofort festgeschrieben (nicht auf 1 s Stille warten), dann geht der Text an den Orchestrator. Optional: Text vor dem Absenden noch editierbar lassen (Setting).

## Aufwand

| Teil | Quelle | Zeilen |
|---|---|---|
| Modell laden, transkribieren, VAD | FluidAudio (SPM) | 0 |
| Live-Schleife (`LiveTranscriber`) | Port von `server.py` `LiveSession` | ~200 |
| Mikrofon (AVAudioEngine, 16 kHz, Echo-Unterdrückung) | eigen | ~80 |
| Panel-Anzeige vorläufig/fest | eigen | ~80 |
| Fallback SpeechAnalyzer | eigen | ~80 |

## Alternativen (geprüft, nicht gewählt)

- **MLX** (`mlx-audio` ab 0.6.10 in Python; `soniqo/speech-swift` hat Cohere Transcribe 2B in MLX für Swift): läuft auf der GPU statt der Neural Engine, kein Live-Modus, und für Nano gibt es in Swift-MLX keinen Beleg. FluidAudio ist für unseren Fall direkter.
- **Earshot** (ONNX Runtime Web im Browser) und **simonw/cohere-transcribe-ui** (Python/transformers bzw. Zig+Metal): beides keine Option für eine native App, aber die Vorlagen für die Live-Logik.
- **transcribe.cpp / GGUF**: zusätzliche C++-Abhängigkeit ohne Vorteil gegenüber Core ML.

## Quellen

- Modell: [CohereLabs/cohere-transcribe-2.0-nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano), [CohereLabs/cohere-transcribe-2.0](https://huggingface.co/CohereLabs/cohere-transcribe-2.0), [Cohere-Blog](https://cohere.com/blog/transcribe-2)
- Laufzeit: [FluidAudio](https://github.com/FluidInference/FluidAudio), Doku `Documentation/ASR/Cohere.md`; Modelle [FluidInference/cohere-transcribe-2.0-nano-coreml](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml), [FluidInference/cohere-transcribe-2.0-coreml](https://huggingface.co/FluidInference/cohere-transcribe-2.0-coreml)
- Live-Vorlagen: [simonw/cohere-transcribe-ui](https://github.com/simonw/cohere-transcribe-ui) (`server.py`, `LiveSession`), [rjwittams/earshot](https://huggingface.co/spaces/rjwittams/earshot) (`js/live.js`)
- Alternativen: [soniqo/speech-swift](https://github.com/soniqo/speech-swift), [Spokenly zu Cohere Transcribe](https://spokenly.app/blog/cohere-transcribe)
