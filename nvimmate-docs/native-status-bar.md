# Native Status Bar

## Decision

NvimMate will experiment with a native status bar as an optional compiled
extension with two scopes:

- **Each Split** is the default. One mouse-transparent AppKit view overlays each
  ordinary Neovim statusline row and follows its `winid` and grid geometry. A
  split's bar hides whenever the adapter reports a floating or external window
  occluding its row, so it never draws over float content.
- **Active Window** preserves the original bottom-window chrome experiment. The
  editor grid ends above one global bar, so it never covers Neovim cells.

Each Split temporarily uses `laststatus=2` and blank window-local statuslines so
Neovim reserves the correct rows without drawing duplicate text. The adapter
restores the original global value and every surviving window-local statusline
when the scope changes, the extension is disabled, or the session stops.

Typography, spacing, and the fixed-width cursor readout respond live to the
shared Interface Size preference. Active Window can change bar height; Each
Split stays within the exact height of its reserved grid row.

## Host Seam

Nvmm's generic extension context exposes one exclusive bottom accessory slot.
Mounting a view reserves its height from the editor grid; unmounting releases
the space. Window sizing preserves the current Neovim grid where possible and
resizes the grid to fit while full screen. Active Window uses this slot; Each
Split's per-window bars instead mount through the overlay host's `chrome`
stacking level, one of two generic levels alongside `panel`. Panel surfaces —
hover, completion, and signature help — always render above chrome, so newly
created split bars can never cover them, with no status-bar-specific code in
those extensions.

The host knows nothing about status bars or their content. This seam can later
support another optional bottom-window surface without moving NvimMate policy
into Nvmm core.

## Neovim State

A small Lua adapter publishes bounded, generation-ordered snapshots for every
ordinary window in the active tab page containing:

- window ID, statusline row, column, width, and active state;
- mode and current file name;
- modified and read-only state;
- cursor line, column, and buffer line count;
- diagnostic counts;
- attached LSP client names; and
- the current Gitsigns branch when available.

Updates are coalesced and duplicate snapshots are discarded before RPC. The
adapter observes ordinary Neovim lifecycle events; it does not poll, run Git,
or parse statusline text. Neovim remains authoritative for every semantic
value.

## Deliberate Limits

Floating and external windows never get their own status entry; the adapter
only reports their geometry as occlusion rectangles so Each Split can hide
bars beneath them. The first slice does not evaluate or clone a user's
`statusline`, execute arbitrary provider callbacks, add animations, or
introduce a public segment API. Changes made directly to `laststatus` or a
local `statusline` while Each Split owns them are not merged; the values
captured on entry are restored. Those decisions should follow actual use.
