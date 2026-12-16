# Vendor/AtdDriver

Computer-use driver taken 1:1 from **Atd**.

| | |
|---|---|
| Repository | https://github.com/JUNERDD/Atd |
| Commit | `c35e749e` |
| License | MIT (Copyright (c) 2026 JUNER), text in `/THIRD_PARTY_NOTICES.md` |
| Vendored on | 2026-12-15 |

## Files

| Here | Upstream |
|---|---|
| `Sources/AIComputerDriverKit/` | `apps/macos/Sources/AIComputerDriverKit/` (unchanged) |
| `Sources/AIComputerDriver/` | `apps/macos/Sources/AIComputerDriver/` (unchanged) |
| `Sources/ReflexDriverCLI/main.swift` | `apps/macos/Sources/AtdComputerDriverCLI/main.swift` (unchanged, directory renamed) |
| `Package.swift` | written for Reflex; settings mirror upstream `apps/macos/Package.swift` |

Renames that are not code changes: the executable product is called `reflex-driver` (upstream
`atd-computer-driver`), its target `ReflexDriverCLI` (upstream `AtdComputerDriverCLI`).

Not vendored but adapted on the host side (lives in Reflex's own `Sources/DriverHost/`, not here):
`apps/macos/Sources/AIShell/Computer/Engines/Driver/DriverClient.swift`, `DriverProcess.swift`
and `apps/macos/Sources/AICore/Computer/Native/DriverFrameCodec.swift`.

## Patches

Every change is marked in code with `// REFLEX PATCH: <reason>`.

1. `Engine/PerformEvents.swift`, `Events/KeyboardRecipes.swift`: keys and text are posted only
   through SkyLight for Chromium-family targets (Chrome, Electron, CEF). The dual post
   (SkyLight + public `postToPid`) delivered every key twice there: `cmd+t` in Obsidian opened
   two tabs (Mac test 2.9). AppKit targets keep the dual post.
2. `AX/AXSnapshotBuilder.swift`: subtrees whose frame lies entirely outside the window are
   walked after the on-screen tree, so off-screen content (the ~14,000 page elements of a long
   PDF in Preview) no longer uses up `maxElements` before the toolbar is reached.
3. `AIComputerDriverKit/DriverElement.swift`, `AX/AXSnapshotBuilder.swift`: elements carry
   `expanded` (`AXExpanded`) for disclosure-like roles, so the host sees whether a section is
   already open before pressing its toggle (Canvas: "Modul 3" was closed by a second press).
4. `Events/EventFactory.swift`, `Events/KeyboardRecipes.swift`, `Engine/PerformEvents.swift`:
   text primitives post each 64-UTF-16 unicode chunk exactly once. Upstream posted every chunk
   through the dual post (SkyLight + public `postToPid`) for AppKit/Catalyst targets, so long
   draft text in the WhatsApp composer arrived doubled. Chromium-family targets keep the SkyLight
   post alone (unchanged); all other toolkits get the public post alone (`PostRoute.publicOnly`).
   `typeText` now returns posted/total chunks, and a partial delivery is thrown as
   `noRoute` with `mayHaveDispatched` set when any chunk went out, so the host never re-types.
   Keys and clicks keep their upstream posting. **Not verified live** (no typing test was run):
   the public post alone is assumed to reach WhatsApp's composer; if it does not, text is
   dropped silently and the readback reports it, nothing is resent.

5. Optional `skipWebTreeWait` on prepare re-enables accessibility without polling for
   three seconds. The host ignores the immediate outcome and checks the next snapshot.

Known upstream strings left as they are (no functional effect for Reflex):
- `DriverLog.computer` logs under subsystem `com.junerdd.ai`, stderr lines are prefixed
  `[atd-computer-driver]`.
- The generation is read from `AI_COMPUTER_DRIVER_GENERATION`; Reflex's `DriverHost` sets it.

## Updating

Only deliberately: diff upstream `apps/macos/Sources/AIComputerDriver{,Kit}` between `c35e749e`
and the new commit, re-apply the patches listed above, update the commit here.
