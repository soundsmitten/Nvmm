# Native Hover

## Decision

NvimMate will present Neovim's resolved LSP hover content in a native AppKit
surface. This is a separate compiled extension from Blink completion: Neovim
owns hover requests, client aggregation, validity checks, and Markdown
normalization; NvimMate owns bounded transport, cursor-relative placement, and
presentation.

## Neovim Seam

Neovim 0.12's `vim.lsp.buf.hover` requests all matching clients, rejects stale
or empty responses, combines their content, and calls
`vim.lsp.util.open_floating_preview(contents, format, config)` with
`config.focus_id = "textDocument/hover"`.

The adapter wraps only that final presentation function and only for the exact
hover focus identifier. It publishes the already-combined Markdown or plain
text, invokes Neovim's original preview path to preserve its buffer, range
highlight, and cleanup semantics, then closes the grid float on the next event
loop turn. Other floating previews are untouched. Disabling the extension
restores the original function and reopens any still-current hover content.

## First Slice

- Bound hover content to 64 KiB and reject malformed snapshots.
- Keep Neovim's generation authoritative and discard stale native events.
- Anchor the panel to the cursor and clamp it within the editor surface.
- Parse Markdown with Foundation and style headings, emphasis, inline code,
  fenced code, links, and block quotes using AppKit text.
- Allow native selection, links, and pointer-local scrolling without taking
  over editor keyboard input.
- Hide on cursor movement, text insertion, buffer changes, window inactivity,
  extension disable, or process detach.

The first slice deliberately does not add hover history, pinning, external
documentation lookup, custom Markdown extensions, or a provider-specific LSP
adapter.
