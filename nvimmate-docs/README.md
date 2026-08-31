# NvimMate Documents

This directory contains product decisions and implementation plans specific to
NvimMate. It is deliberately separate from Nvmm's upstream-facing documentation.

## Active Work

- [Native extension architecture](native-extensions.md) — keep compiled
  NvimMate experiments outside Nvmm's editor and RPC implementation.
- [Native completion](native-completion.md) — use Blink's completion engine
  with a NvimMate-owned AppKit presentation.
- [Native signature help](native-signature-help.md) — project Blink's resolved
  signature state into a native overload surface.
- [Native hover](native-hover.md) — render resolved Neovim LSP hover Markdown
  in a native AppKit documentation surface.
- [Native status bar](native-status-bar.md) — project structured Neovim state
  into reserved bottom-window chrome.
- [Native which-key](native-whichkey.md) — present which-key.nvim's resolved
  mapping tree in a native AppKit popup.

The root Nvmm README remains unchanged unless a future change genuinely belongs
to the upstream project.
