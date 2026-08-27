# Nvmm Agent Guide

## Scope

This repository is Nvmm, a native macOS Neovim GUI written in Swift with
AppKit, CoreText, and Metal. Work from the implementation that exists in this
checkout. Do not assume plans for a downstream product or introduce unrelated
architecture.

Before editing:

- Read `README.md` and inspect `git status --short`.
- Preserve user changes and keep patches focused on the requested behavior.
- Trace the relevant code and tests before proposing a new abstraction.
- Do not commit, push, change remotes, or modify signing identities unless the
  user explicitly asks.

## NvimMate Work

- Read [`nvimmate-docs/README.md`](nvimmate-docs/README.md) before making
  NvimMate-specific product or UI changes.
- Keep fork-specific plans and decisions under `nvimmate-docs/`. Do not add
  them to the upstream Nvmm README or present them as existing upstream
  behavior.
- Preserve the boundary between reusable Neovim UI support and optional
  plugin-specific integrations. A native surface may integrate deeply with a
  plugin without moving that plugin's engine into the macOS app.

## Command Policy

- Do not build, launch Nvmm, download Neovim, run `xcodebuild`, or run the test
  suite unless the user explicitly asks.
- Do not run `Scripts/download_nvim.sh`, `Scripts/release.sh`, or signing scripts
  without explicit authorization. They download artifacts or affect release
  output.
- Prefer static verification: targeted file inspection, `rg`,
  `git diff --check`, property-list linting when relevant, and review of the
  final diff.
- If meaningful verification requires a build, app launch, or Metal-backed
  test, state that boundary and ask first.
- A sandboxed `xcodebuild` may falsely report a missing Metal Toolchain because
  it cannot read or update Xcode's component mapping under
  `~/Library/Developer/Xcode`. Before downloading anything, inspect
  `xcodebuild -showComponent MetalToolchain -json` outside the sandbox. If it
  reports `"status": "installed"`, rerun the explicitly authorized build
  outside the sandbox. Download the component only with explicit permission.

## Repository Map

- `Nvmm/App/`: application lifecycle, settings, CLI control server, clipboard,
  logging, and termination coordination.
- `Nvmm/Window/`: editor window ownership, the Metal-backed grid view,
  scrolling, cursor effects, lookup, progress, and file-menu integration.
- `Nvmm/RPC/`: bundled/remote Neovim process management, MessagePack-RPC,
  spawn and transport code, file operations, and resource limits.
- `Nvmm/UI/`: the mirrored Neovim UI model. `UIController` defensively applies
  redraw events to the supported grid and publishes snapshots on `flush`.
- `Nvmm/Render/`: CoreText shaping and rasterization, glyph caches, frame
  buffers, Metal render state, and shaders.
- `Nvmm/Input/`: key, mouse, marked-text/composition, and undo/redo forwarding.
- `Tools/nvmm/`: the command-line helper shipped inside the app bundle.
- `Tests/`: XCTest coverage organized by the production concept under test.
- `Config/`: Info.plist, entitlements, and shared signing configuration.
- `Scripts/`: Neovim bundling, signing, indexing, and release utilities.

## Runtime Architecture

- `AppDelegate` owns application-wide services and creates registered
  `WindowController` instances.
- Each editor window owns one `NeovimProcess`. It either spawns the bundled
  Neovim or connects to an existing server. Preserve the distinction between
  owned and borrowed servers: closing a borrowed server window must detach,
  not quit the external Neovim.
- `NeovimProcess` is an actor. It owns RPC state, pending requests, decoding,
  and the connection lifecycle. Byte-level transport is serialized separately
  and reports ordered inbound events to the actor.
- Redraw notifications pass through `UIController`. Neovim is authoritative;
  Nvmm mirrors the protocol and rejects malformed or excessive input.
- Complete grid snapshots are streamed with newest-only buffering. A renderer
  may skip superseded frames, but protocol order and the newest complete state
  must remain correct.
- `WindowController` forwards input through one ordered command stream. Avoid
  introducing independent paths that can reorder key, mouse, focus, or resize
  commands.
- CoreText shapes and rasterizes text into mask or color glyph textures. Metal
  draws the fixed-cell grid into a Display P3 target.

## Important Invariants

- Treat all MessagePack and Neovim UI data as untrusted. Validate shapes,
  integer conversions, grid bounds, allocation sizes, diagnostic strings, and
  resource counts before use. Keep `RPCResourceLimits` effective.
- Keep AppKit and view mutations on the main actor. Do not bypass actor
  isolation around RPC state with ad-hoc locks or detached mutable state.
- Preserve stream buffering intent. Grid and scalar-state streams generally
  want the newest value; discrete events may require bounded retention.
- Nvmm currently attaches without `ext_multigrid`; the UI model supports only
  the main grid. Do not silently interpret unsupported grids as grid 1.
- Window size is authoritative over grid size. Live resizing deliberately
  avoids partial cells and suppresses resize feedback during app-driven layout
  changes.
- Startup waits for a useful first grid and normally for `VimEnter`, with
  fallbacks that prevent an indefinitely hidden window. Do not casually remove
  those gates or backstops.
- Font identity participates in glyph caching. Changes to descriptors, font
  fallback, scale, traits, cell metrics, or `guifontwide` need corresponding
  cache and rendering analysis.
- Preserve mask-versus-color glyph behavior: ordinary text uses reusable
  coverage masks; actual color-font runs use RGBA textures.
- Keep user-facing strings localized with `String(localized:)` where the
  surrounding code does so.
- The default signing setup is intentional ad-hoc signing. Developer-specific
  values belong in ignored `Config/Signing.local.xcconfig`, not the shared
  Xcode project.

## Change Guidance

- Prefer small value types and pure parsing/geometry helpers when behavior can
  be separated from AppKit, process I/O, or Metal. These are easier to test.
- Add focused regression coverage in the corresponding `Tests/*Tests.swift`
  file. Create a new test file only when it represents a distinct production
  concept.
- Rendering tests may require a real Metal device and can skip without one.
  Do not describe static inspection as runtime or rendering validation.
- Keep comments focused on non-obvious policy, ordering, ownership, coordinate
  systems, or safety constraints. The existing code intentionally documents
  why delicate behavior exists.
- Avoid broad formatting or mechanical rewrites while making a behavioral
  change.

## Useful Starting Points

- App/window lifecycle: `Nvmm/App/AppDelegate.swift` and
  `Nvmm/Window/WindowController.swift`
- RPC lifecycle and reverse requests: `Nvmm/RPC/NeovimProcess.swift`
- MessagePack implementation and limits: `Nvmm/RPC/MessagePack.swift` and
  `Nvmm/RPC/RPCResourceLimits.swift`
- Redraw semantics: `Nvmm/UI/UIController.swift`, `Grid.swift`, and `Cell.swift`
- Grid drawing: `Nvmm/Window/GridView.swift` and `Nvmm/Render/RenderContext.swift`
- Fonts and glyphs: `Nvmm/Render/FontManager.swift`, `Guifont.swift`,
  `GlyphRasterizer.swift`, `GlyphManager.swift`, and `LigatureShaper.swift`
- Input and IME behavior: `Nvmm/Input/KeyInput.swift` and
  `Nvmm/Input/Composition.swift`
- CLI/open behavior: `Nvmm/App/ControlServer.swift`, `CLIProtocol.swift`, and
  `Tools/nvmm/NvmmCLI.swift`
