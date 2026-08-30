# Native Completion

## Decision

NvimMate will explore a native macOS completion surface. Blink remains
responsible for completion behavior; NvimMate owns the presentation.

The first implementation must not fork Blink's source, trigger, fuzzy-matching,
resolution, or insertion layers. Blink already combines asynchronous providers,
filters and ranks their results, resolves documentation, and applies accepted
items. Reimplementing those behaviors in Swift would make NvimMate a second
completion engine and create a permanent compatibility burden.

Instead, a narrow Neovim-side adapter should connect Blink's ranked completion
state to NvimMate at the render boundary. NvimMate should send selection,
cancellation, and acceptance intents back through that adapter so Blink remains
authoritative for completion state and buffer edits.

References:

- [Blink architecture](https://main.cmp.saghen.dev/development/architecture)
- [Blink completion rendering](https://cmp.saghen.dev/configuration/completion)
- [Blink sources](https://cmp.saghen.dev/configuration/sources)
- [Neovim external popup-menu UI](https://neovim.io/doc/user/ui.html#ui-popupmenu)

## Product Shape

The native surface should eventually feel unmistakably like NvimMate: animated,
spatial, and willing to use richer previews than a terminal grid can provide.
That visual direction must sit on top of predictable editing behavior.

The automatic experience remains inside NvimMate. Opening documentation in an
external application such as Dash is explicitly deferred.

## Experience Priorities

NvimMate's completion experience is ordered by these priorities:

1. Immediate, correct input and completion behavior.
2. A coherent native macOS experience.
3. Animation and visual personality.

Performance is a product feature, not a later optimization. Typing, list
updates, selection, acceptance, and cancellation must never wait for an
animation. State changes apply immediately; presentation may transition from
the previous state afterward.

Animations remain part of the design, but they must be:

- Short, interruptible, and safe to abandon at any frame.
- Coalesced or skipped while rapid input or completion updates are arriving.
- Removed or reduced when the system's Reduce Motion setting requests it.
- Kept off protocol, input, buffer-edit, and synchronous layout critical paths.
- Measured on representative hardware and simplified when they affect latency,
  scrolling, frame pacing, energy use, or memory pressure.

Native experience means native behavior as well as native appearance. The
surface must provide correct keyboard navigation, focus, accessibility,
typography, scrolling, window-edge placement, display scaling, and teardown.
Visual materials and effects are optional when they conflict with those
behaviors or with performance.

## Ownership Boundary

### Blink owns

- Trigger detection and completion context.
- Source configuration and asynchronous provider lifecycles.
- Filtering, ranking, frecency, and proximity scoring.
- The selected completion item and documentation resolution.
- Acceptance, text edits, snippets, commands, and cancellation semantics.

### The Neovim adapter owns

- Detecting whether a supported Blink version is available.
- Observing the ranked, visible completion state at the render boundary.
- Normalizing only the fields required by the native surface.
- Publishing bounded snapshots with a monotonically increasing generation.
- Translating native selection and acceptance intents into Blink operations.
- Disabling itself cleanly when Blink is absent or incompatible.

### NvimMate owns

- Defensive decoding and resource limits for all adapter messages.
- Positioning the completion surface relative to the editor grid.
- AppKit view lifecycle, layout, animation, scrolling, and accessibility.
- Native presentation of labels, kinds, sources, and documentation previews.
- Returning user intent through the window's existing ordered command stream.
- Falling back without disrupting ordinary Neovim editing.

## Current Checkout

Nvmm already models `ext_popupmenu` as an attach capability, but the window
currently requests only `ext_linegrid`, and `UIController` does not apply the
popup-menu redraw events. That standard protocol remains useful for built-in
Neovim completion and other compatible plugins.

Blink documents its own final windows/rendering stage, so `ext_popupmenu` alone
must not be assumed to expose Blink's ranked list. The discovery work below must
confirm the supported integration seam before production types or protocol
messages are added.

## First Vertical Slice

The first shippable slice is intentionally plain:

1. Detect a supported Blink installation without affecting startup when it is
   absent.
2. Receive one bounded, generation-stamped list of already-ranked items.
3. Show a native AppKit menu whose label column is anchored to the completion
   replacement start.
4. Update the selection as Blink's authoritative selection changes.
5. Send select, accept, cancel, and hide intents through the existing ordered
   command path.
6. Close the surface on completion end, mode change, disconnect, or window
   teardown.

This slice is complete only when ordinary typing, selection, acceptance, and
cancellation behave correctly. Rich documentation and animation come afterward.

## Confirmed Integration Target

Discovery on August 24, 2026 identified the development configuration as Blink
v1.10.2 at commit `78336bc89ee5365633bcf754d93df01678b5c08f`. The configuration pins
`1.*` and enables LSP, buffer, path, LazyDev, Copilot, and a custom Strudel
provider. NvimMate must preserve that complete provider pipeline.

Blink v1.10.2 provides the required state without a source-layer fork:

- Its public API exposes the active context, ranked items, selected item and
  index, selection commands, and forced acceptance.
- Its completion-list module emits show, select, hide, and accept events after
  fuzzy ranking and before or alongside window rendering.
- A small adapter can subscribe to those list events and publish normalized,
  bounded snapshots to NvimMate.

The list emitters are an internal Blink v1 API. The adapter therefore targets
the confirmed v1.10.2 shape, detects incompatibility, and fails closed without
affecting completion.

Suppressing Blink's own window was deliberately excluded from the first
transport slice. Several public keymap operations use Blink's window visibility
as a behavioral gate, so replacement also needs to preserve those semantics.

The next implementation steps are:

1. Install an idempotent Neovim-side adapter that attaches when Blink first
   becomes active.
2. Publish bounded show, select, and hide events with a monotonic generation.
3. Decode those events into a newest-only complete state stream in Swift.
4. Add parser, resource-limit, generation, and stale-event coverage.
5. Observe the stream from the window without changing Blink rendering.

## Transport Checkpoint

The transport checkpoint implements those five steps. A
self-contained `NvimMateCompletionAdapter` attaches to the confirmed Blink v1
list emitters, coalesces rapid updates onto Neovim's scheduled queue, bounds the
payload, and broadcasts show, selection, and hide events. Once attached, it
replaces Blink's menu-rendering boundary while retaining the original functions
for fail-closed restoration.

The compiled `BlinkCompletionExtension` installs the adapter, subscribes only
to its custom RPC methods, defensively decodes those events, and reduces them
into generation-checked completion and signature state. Nvmm's RPC actor and
window controller contain no Blink event names or models. The adapter publishes
a bounded display-cell offset from Blink's replacement start; the generic
extension geometry seam translates it relative to the authoritative grid
cursor. The menu captures that anchor once per list generation so Blink's
auto-insert selection previews cannot move it.

The mirror draws at most ten rows in one content view over a native visual-effect
backdrop. It uses the editor's active font and cell metrics, reserves a compact
kind-icon gutter, fits itself to the widest bounded item within 28- and 72-cell
caps, follows Blink's selection, avoids animation, and places itself above or
below the anchor according to available space.

Targeted parser, reducer, and placement tests pass through the real Xcode test
target. Live validation against the pinned Blink installation confirmed ranked
item transport, native rendering, active-font typography, replacement-start
alignment, selection mirroring, and a stable anchor while cycling items. Native
mouse selection and double-click acceptance now return generation-checked
intents through the window's ordered command stream. While the adapter is
attached, it suppresses Blink's completion-window renderer and reports the
native surface through Blink's public visibility checks. Blink continues to own
ranking, selection, acceptance, cancellation, and buffer edits. If the adapter
cannot attach, Blink's renderer remains unchanged. If its RPC channel
disappears from a borrowed Neovim, the next completion restores Blink's
renderer before it opens the fallback menu.

Disabling the extension in Settings fully tears down its per-window session and
restores both completion and signature wrappers in reverse installation order.
Blink then resumes its ordinary visual UI without changing the user's terminal
configuration. See [Native extensions](native-extensions.md) for the host
boundary and the abstractions deliberately deferred.

Overflowing native lists use a small overlay scroller and consume scroll-wheel
events only over the panel. Scrolling changes the visible viewport without
changing Blink's selected item; clicking a completion selects it through Blink,
and double-clicking accepts that exact generation and index.

If a Blink patch later proves unavoidable, it must remain confined to the
window/render boundary. Forking the source or fuzzy pipeline remains out of
scope.

## State and Ordering

Completion lists are replaceable snapshots: when the UI falls behind, only the
newest complete generation matters. Acceptance and cancellation are discrete
user actions and must not be dropped.

Every native action carries the generation it was made against. The adapter
must reject stale actions rather than accepting a different item after an
asynchronous list update. Actions must flow through `WindowController`'s single
ordered command stream so completion input cannot reorder around keys, mouse
events, focus changes, or resize commands.

## Safety and Failure Behavior

- Treat adapter payloads as untrusted MessagePack data.
- Bound item counts, nesting, and every displayed string before allocation.
- Never trust an item index without matching its generation and current bounds.
- Keep Neovim and Blink authoritative; native views do not edit buffers.
- Failure to load the adapter must leave normal Neovim operation available.
- Disconnect and handoff must invalidate the visible completion generation.
- Borrowed Neovim servers retain their existing detach-versus-quit behavior.

## Verification Plan

Static and unit-level coverage should include:

- Valid and malformed completion snapshot parsing.
- Resource-limit enforcement.
- Generation rollover and stale-action rejection.
- Selection bounds and empty-list behavior.
- Placement geometry near every window edge.
- Disconnect, mode-change, and teardown cleanup.

Runtime verification will still be required with the actual pinned Blink
version. It should exercise rapid typing while asynchronous sources update,
keyboard selection, acceptance of LSP edits and snippets, cancellation, window
resize, and a borrowed Neovim connection. Static inspection or parser tests do
not establish that integration.

## Deferred

- Psychotic visual treatments and animated documentation previews.
- Dash or other external documentation applications.
- A generic third-party completion-provider SDK.
- Replacing Blink's sources, fuzzy matcher, or insertion behavior.
- Picks integration and status-bar work.
