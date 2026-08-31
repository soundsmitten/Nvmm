# Native Extensions

## Goal

Keep Nvmm core close to upstream while allowing NvimMate to ship opinionated
native editor experiences. Extensions are compiled into the app and registered
explicitly. This is an internal modularity boundary, not a dynamic plugin SDK.

## Current Shape

The app owns one `EditorExtensionRegistry` and gives each editor window an
`EditorExtensionHost`. A registered factory describes the extension and makes
one session per attached Neovim UI. Settings reads the same registry and stores
one enabled flag per extension. A factory may also contribute its own settings
view, indented beneath its enabled toggle, for extension-specific preferences.
A shared Interface Size preference offers Compact, Automatic, and Comfortable
native presentation densities; changing it notifies live sessions without
restarting their Neovim integrations.

The generic host surface is intentionally small:

- lifecycle: start, stop, and editor-surface updates;
- exact-name subscriptions to custom Neovim RPC notifications;
- arbitrary RPC requests for installation and inspection;
- ordered notifications for user actions that must not race editor input;
- mount and unmount of AppKit overlays at one of two stacking levels: `chrome`,
  for reserved window furniture such as per-split status bars, and `panel`,
  which always renders above `chrome` so hover, completion, and signature
  surfaces can never be covered by a newly mounted chrome view;
- one exclusive bottom accessory slot that reserves window chrome height from
  the editor grid and releases it on unmount;
- the current shared native interface size; and
- editor bounds, font, cell size, active-window state, and cursor-relative
  cell anchors.

Nvmm core publishes one bounded stream of otherwise-unhandled custom RPC
notifications. The extension host owns exact-name filtering and fan-out, so
provider method names never enter the process or renderer layers.

Disabling an extension removes its views, cancels its observation, restores any
wrapped provider behavior, and discards its per-window state. Re-enabling it
creates a fresh session. Window teardown drains ordered restoration actions
before disconnecting, including for borrowed Neovim servers.

## Completion Ownership

`BlinkCompletionExtension` owns Blink discovery, Lua installation, exact RPC
method names, payload decoding limits, suppression and restoration of Blink's
windows, and translation of native actions back into Blink operations.

The completion and signature models, placement helpers, and AppKit views know
nothing about Blink. They consume bounded presentation state and emit
generation-checked user intent. Blink and Neovim remain authoritative for
ranking, selection, acceptance, edits, snippets, triggers, and documentation
state.

Nvmm core does not parse completion payloads, install Blink Lua, or own native
completion views. `WindowController` exposes only generic overlay geometry and
routes extension actions through its existing ordered input stream.

## Deliberate Non-Abstractions

Do not add dynamic bundle discovery, dependency resolution, extension-to-
extension messaging, a public binary compatibility promise, a generic command
registry, arbitrary renderer access, provider-neutral Lua discovery, or a
universal native UI schema yet.

Add a new host capability only when a concrete second extension cannot be
implemented safely with the existing surface. Native pickers, documentation,
status UI, notifications, and detached panels may reuse this lifecycle, but
their repeated needs should determine any future protocols.
