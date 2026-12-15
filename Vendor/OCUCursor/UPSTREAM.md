# Vendor/OCUCursor

Virtual cursor overlay (glide, click pulse, idle wobble) taken from **open-computer-use**.

| | |
|---|---|
| Repository | https://github.com/iFurySt/open-codex-computer-use |
| Commit | `9cd68cd` |
| License | MIT (Copyright (c) 2026 Leo), copy in `LICENSE`, text also in `/THIRD_PARTY_NOTICES.md` |
| Vendored on | 2026-12-15 |

## Files

All upstream paths are under `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/`.

| Here | Upstream |
|---|---|
| `SoftwareCursorOverlay.swift` | `SoftwareCursorOverlay.swift` (4 patches, below) |
| `CursorMotionModel.swift` | `CursorMotionModel.swift` (unchanged) |
| `SoftwareCursorGlyphRenderer.swift` | `SoftwareCursorGlyphRenderer.swift` (unchanged) |
| `CursorWindowAnchor.swift` | `CursorWindowAnchor.swift` (unchanged) |
| `MouseButtonKind.swift` | `InputSimulation.swift` lines 1–4 and 6–43 (enum `MouseButtonKind`, verbatim) |
| `VisualCursorTarget.swift` | `ComputerUseService.swift` lines 6–14, 105–148, 185–231 (verbatim) |
| `ReflexCursorAPI.swift` | new: `VisualCursorConfiguration`, public façade `VirtualCursor` |
| `Package.swift` | written for Reflex; platform and Swift 6 mode as upstream |

## Reflex patches

Every change carries `// REFLEX PATCH: <reason>` in the source.

1. `SoftwareCursorOverlay.swift`, `VisualCursorSupport.isEnabled`: reads
   `VisualCursorConfiguration.current.enabled` instead of `OPEN_COMPUTER_USE_VISUAL_CURSOR`.
2. `SoftwareCursorOverlay.swift`, `SoftwareCursorOverlay.burstTempoFloor`: computed from
   `VisualCursorConfiguration.current` instead of `OPEN_COMPUTER_USE_CURSOR_BURST_FLOOR`
   (`static let` became `static var`, so a change applies to the next action).
3. `SoftwareCursorOverlay.swift`, `writeObservationSnapshot`: reads
   `VisualCursorConfiguration.current.observationFile` instead of
   `OPEN_COMPUTER_USE_VISUAL_CURSOR_OBSERVATION_FILE`.
4. `MouseButtonKind.swift`, `VisualCursorTarget.swift`: extracts, marked in their headers.
5. `ReflexCursorAPI.swift`: new file.
6. `SoftwareCursorOverlay.swift`, `configureOrdering`: without a target window the panel floats
   (`.floating`) and is ordered with `orderFrontRegardless()`. Upstream used `.normal` and
   `orderFront(nil)`, which leaves the cursor behind the frontmost app when the host is an agent
   app that never becomes active (found in Mac test 2.9).
7. `SoftwareCursorGlyphRenderer.swift`, `pointerPath`: the pixel-row contour is replaced by a clean
   arrowhead with a shallow notch and rounded corners in the same source frame (the reference PNG
   is not shipped, so this fallback glyph is what users see), and
   `SoftwareCursorView` sets `contentsScale` from the window's backing scale (Mac test 2.9).
   `drawPointer` shifts the glyph so its rotated tip always sits on `tipAnchor`, the point the
   panel places on the click target. (Fallback only since patch 8.)
8. `SoftwareCursorGlyphRenderer.swift`, `OpenAraGlyph`: draws the OpenAra cursor PNG
   (`Resources/openara-cursor-graphite-256.png` from reason-machines/OpenAra e3663ad, MIT,
   Ara Software Inc.; license in `LICENSE-OpenAra`) instead of the procedural glyph. Upright
   (points up-left), no fog, tip measured from the artwork and pinned to `tipAnchor`, rotation and
   click pulse pivot on the tip. `Package.swift` declares the resource.

The now unused upstream helpers `visualCursorEnabled(environment:)`,
`visualCursorBurstFloor(environment:)` and `visualCursorObservationFileURL(environment:)`
stay in place so the diff against upstream stays small.

## Not vendored

- The reference cursor bitmap `official-software-cursor-window-252.png`
  (`docs/references/codex-computer-use-reverse-engineering/...`). Upstream extracted it from
  another product; its license is unclear. `loadReferenceCursorWindowImage()` returns `nil`
  without it and `SoftwareCursorGlyphRenderer` draws the vector glyph instead. The
  `#filePath` fallback in that function points at a path that does not exist in Reflex,
  which is harmless.
- Everything else of OpenComputerUseKit (input simulation, AX snapshot, MCP server).

## Updating

Copy the four files again from a newer commit, re-apply patches 1–3, 6 and 7 (search for the
environment variable names), re-extract the two helper files from the line ranges above,
and update the commit here.
