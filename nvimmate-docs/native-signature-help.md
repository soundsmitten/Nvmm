# Native Signature Help

## Decision

NvimMate will mirror Blink's signature-help result into a native AppKit
surface. Blink remains responsible for triggers, LSP requests, retriggers,
active-signature selection, and active-parameter selection. NvimMate owns only
bounded transport, grid-relative positioning, and presentation.

This is separate from completion. Completion presents ranked insertable items;
signature help presents callable overloads and highlights the parameter that
the cursor is currently editing.

## Confirmed Blink Seam

The pinned Blink v1 implementation emits `signature.trigger.show_emitter`
before its asynchronous source request resolves. That event does not contain
the new `SignatureHelp` result and is therefore insufficient for a native
mirror.

The resolved result crosses Blink's render boundary at
`signature.window.open_with_signature_help(context, signatureHelp)`. NvimMate's
adapter may wrap that function idempotently, call the original implementation,
and publish a bounded normalized snapshot. It may similarly wrap `close` to
publish hide state. It must not replace Blink's trigger or source modules.

The adapter suppresses Blink's signature-window renderer while retaining
Blink's resolved signature state and selection semantics. Disabling the
extension restores Blink's renderer and reopens any still-active signature.
Redundant completion presentation is also suppressed: when
every current completion item repeats an active signature label, the adapter
closes Blink's completion window while leaving its ranked list intact. A
distinct value completion remains visible alongside signature help.

## First Slice

The first native mirror will:

1. Publish a monotonic generation, bounded overload labels, active-signature
   index, active-parameter byte range, and call-site display-cell offset.
2. Defensively decode the payload into a newest-only Swift state stream.
3. Draw overloads in one AppKit content view using the active editor font and
   cell metrics.
4. Emphasize the active parameter without changing Neovim or LSP state.
5. Anchor to the opening delimiter for the active call, lock that anchor for
   the visible generation, and clamp above or below the grid edges.
6. Hide on Blink close, disconnect, handoff, or loss of the key window.

Both native surfaces fit their width to the widest bounded item and clamp the
result to available editor space. Signature help prefers the space above the
call site, falling below or opposite completion when necessary. Documentation
rendering, animation, and external documentation
applications are deferred.

Overflowing overload lists have a native overlay scroller and consume the
scroll wheel only inside the panel. A row click sends a generation-checked
selection intent to the adapter. The pinned Blink version has no public
overload-selection command, so the adapter updates Blink's existing
`active_signature_help`, invokes its normal signature render path, and mirrors
the resulting state back. This prototypes the API Blink should eventually own;
NvimMate never keeps a private active-overload selection.

## Positioning

The current grid cursor is authoritative. The adapter sends only a bounded
display-cell offset from that cursor to the active call's opening delimiter.
This remains correct under grid scrolling and avoids confusing buffer byte
columns with rendered screen columns.

The adapter finds the nearest unmatched opening parenthesis before the cursor,
accounting for nested parenthesized calls. If it cannot find one safely, the
surface falls back to the current insertion point.

## Safety

- Treat every adapter payload as untrusted MessagePack data.
- Bound overload count and every label before allocation.
- Validate active indices and UTF-8 byte ranges before constructing Swift
  string indices.
- Never issue buffer edits or LSP requests from the native surface.
- Adapter incompatibility must leave Blink's ordinary signature window intact.

## Verification

Focused coverage should include malformed payloads, oversized labels and
lists, active-index bounds, parameter-range bounds, nested-call offsets, edge
placement, and hide/generation ordering. Live validation must cover retriggers,
cycling completion previews near an active call, nested calls, window edges,
and the pinned Swift LSP scenario that exposed this surface.

The focused completion and signature suites passed 19 tests in the macOS test
target on August 24, 2026. Live validation with Swift constructor calls
confirmed active-parameter emphasis, call-site anchoring, opposite-side
placement when useful completion is present, content-fitted widths, and
suppression of completion lists that only repeat the active signature.
