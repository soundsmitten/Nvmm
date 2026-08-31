# Native Which-Key

## Decision

NvimMate will explore a native macOS presentation for
[folke/which-key.nvim](https://github.com/folke/which-key.nvim). Which-key
remains responsible for trigger detection, the mapping tree, delay timing, and
executing whichever key the user presses next. NvimMate owns only the popup's
presentation, the same boundary already drawn for Blink completion.

The first implementation must not fork which-key's trigger installation, mode
resolution, mapping tree, sorter, icon resolution, or its built-in plugins
(marks, registers, spelling, presets). Reimplementing that logic in Swift would
make NvimMate a second which-key engine and create a permanent compatibility
burden, exactly the risk already rejected for completion.

References:

- [which-key.nvim](https://github.com/folke/which-key.nvim)
- [which-key.nvim documentation](https://github.com/folke/which-key.nvim/blob/main/doc/which-key.nvim.txt)

## Confirmed Integration Target

Discovery on August 31, 2026 inspected the which-key.nvim checkout actually
pinned by the development Neovim configuration
(`~/.config/nvim/lazy-lock.json`): commit
`3aab2147e74890957785941f0c1ad87d0a44c15a` on `main`, which `git describe`
reports as `stable-8-g3aab214` — eight commits past the tagged `v3.17.0`
release (2025-02-14). This is the post-v3 rewrite; the v2 spec format and the
old `register()` API are deprecated shims and out of scope.

The relevant internal modules are `lua/which-key/{init,state,view,node,tree,
triggers,win,layout,text,buf,config,plugins}.lua`. None of them are public
API, the same caveat already accepted for Blink's internal v1 list emitters.
The adapter must detect version/commit compatibility and fail closed.

### Which-key's architecture is not a redraw-event stream

Blink publishes a ranked, replaceable list that native code observes
reactively. Which-key v3 does not work that way, and the difference reshapes
this project:

- `require("which-key.state").start(opts)` runs a **synchronous loop**
  (`M.step` calls `vim.fn.getcharstr()` directly) that blocks until the
  sequence resolves, times out, or the user presses `<Esc>`. There is no
  discrete "selection changed" event to mirror; the user's next raw keystroke
  either narrows the tree or executes a mapping.
- The already-computed, already-sorted item list that the terminal popup
  renders lives in `which-key.view`'s `M.show()`: it calls `View.expand()` and
  `View.sort()` against `State.state.node:children()` to build `wk.Item`
  entries (`key`, `raw_key`, `desc`, `icon`, `icon_hl`, `group`), then lays
  that out into a scratch buffer and opens it with
  `vim.api.nvim_open_win(...)` (`which-key/win.lua`). That is the render
  boundary to hook — not the trigger, tree, or execution layers.
- Because the loop reads real keystrokes from Neovim's normal input queue,
  forwarding user intent back does **not** need a new accept/select RPC
  surface the way completion did. Ordinary key delivery through the window's
  existing ordered `nvim_input` command stream already satisfies
  `getcharstr()`. The native surface adds no new key-handling path; it only
  renders and then gets out of the way.
- This also means there is no "selected item" to mirror. The native popup
  shows available next keys and groups; it does not track a highlighted row
  the way the completion mirror does.

### Confirmed: RPC and hooks stay live during the blocking loop

Blink's discovery phase carried no blocking-related risk because its list is
event-driven. Which-key's `getcharstr()` loop needed live verification before
committing to a hook-based design, since a stalled RPC channel would have
ruled it out entirely.

Verified on August 31, 2026 against a headless instance of the pinned commit,
loaded with the same `which-key.setup()`/`add{}` configuration this
development machine actually uses:

- With `<leader>` pressed and `which-key.state`'s `State.state` confirmed
  non-nil (i.e. genuinely inside the blocking loop), an `nvim_exec_lua` probe
  reading that state and computing an unrelated value returned in
  single-digit milliseconds, and left `State.state` untouched.
- Monkey-patching `require("which-key.view").show` before triggering the
  popup, the patched function was invoked exactly once per show/update: once
  when the leader trigger opened the root menu, and again when a narrowing
  key descended into a group. Both calls happened while the loop was active.
- `<Esc>` delivered through ordinary `nvim_input`-equivalent key delivery
  cleanly cleared `State.state` back to nil after multiple narrowing steps,
  confirming teardown works the same way whether or not a hook is installed.

This confirms the render-boundary hook in this document is viable exactly as
designed: `nvim_exec_lua` can install and later restore the `View.show`
override, the override fires on every show/update including narrowing, RPC
traffic is serviced normally throughout, and ordinary key delivery still
drives the loop to completion and exit.

## Ownership Boundary

### which-key.nvim owns

- Installing and detecting trigger keymaps (`opts.triggers`, `<auto>`
  detection, `Triggers.suspend`).
- Resolving the current mode/buffer mapping tree (`Buf.get`, `node.lua`,
  `tree.lua`).
- Delay and timeout timing (`Config.delay`, `State.delay`, `vim.o.timeoutlen`).
- Sorting (`Config.sort`) and icon resolution (`Icons.get`).
- Built-in plugins: marks, registers, spelling suggestions, operator/motion
  presets, hydra mode.
- Consuming the next keystroke and executing it (`nvim_feedkeys`,
  `node.action()`).

### The Neovim adapter owns

- Detecting a supported which-key.nvim version/commit and failing closed when
  incompatible or absent.
- Hooking the state lifecycle (start, step, hide) to capture the same bounded
  item projection `View.show()` already computes, without re-deriving keymap,
  group, sort, or icon logic itself.
- Suppressing `Win.new` / `nvim_open_win` so the terminal popup never draws
  while the native adapter is attached.
- Publishing bounded, generation-stamped snapshots over NvimMate's existing
  notification channel.
- Restoring which-key's original `View`/`Win` functions on teardown, in
  reverse installation order, so it resumes ordinary behavior unchanged.

### NvimMate owns

- Defensive decoding and resource limits for all adapter messages.
- Native AppKit presentation of the bounded item list: key label, separator,
  optional icon, description, group indicator — loosely evoking which-key's
  classic layout, not a pixel-perfect port of `classic`/`modern`/`helix`.
- Positioning the popup relative to the editor grid and active cursor.
- Typography via the active font and cell metrics, accessibility, and
  teardown.
- Doing nothing with keystrokes beyond letting them flow through the window's
  existing ordered `nvim_input` command stream; no new intent RPC.
- Falling back without disrupting ordinary Neovim editing if the adapter is
  unavailable or incompatible.

## First Vertical Slice

1. Detect a supported which-key.nvim installation without affecting startup
   when it is absent.
2. Hook (not fork) `state.lua`/`view.lua` to capture one bounded,
   generation-stamped list of already-resolved items whenever the popup would
   show or update, and suppress its window.
3. Render a native panel anchored near the cursor, mounted through
   `context.overlays.mount(view)` at the default `.panel` level, so it can
   never be covered by status-bar `chrome` — see
   [Native extensions](native-extensions.md).
4. Change nothing about key delivery: ordinary keys keep flowing through the
   window's existing ordered `nvim_input` stream, and which-key's own
   `getcharstr()` loop keeps consuming them.
5. Hide the native surface exactly when which-key's own state clears (`Esc`,
   timeout, executed mapping, mode change), driven by the hook rather than a
   guessed timer.
6. Restore which-key's original renderer immediately if the adapter's RPC
   channel disappears, cannot attach, or the extension is disabled in
   Settings — which-key's own popup must keep working unmodified in that case.

This slice is complete only when ordinary key sequences, timeouts,
cancellation, and mapping execution behave exactly as they do without NvimMate
attached. Icons, grouped-column layout, and animation come afterward.

## Safety and Failure Behavior

- Treat adapter payloads as untrusted MessagePack data.
- Bound item counts, description lengths, and nesting before allocation,
  matching the limits pattern already used for hover and the status bar.
- Never edit buffers or feed keys from native code directly; only ordinary
  `nvim_input` delivery through the window's existing command stream.
- Failure to load the adapter must leave which-key's ordinary terminal popup
  available and unmodified.
- Disabling the extension must fully restore `View`/`Win` in reverse
  installation order.
- Borrowed Neovim servers retain their existing detach-versus-quit behavior.

## Verification Plan

- RPC delivery and hook invocation while `State.start`'s blocking loop is
  active are confirmed viable; see above. Remaining verification:
- Valid and malformed item-snapshot parsing, with resource-limit enforcement.
- Generation rollover and stale-snapshot rejection.
- Placement geometry near every window edge.
- Hide-on-Esc, hide-on-timeout, hide-on-execute, and mode-change teardown.
- Disable/re-enable round-trip restores the original `View`/`Win` functions
  and leaves ordinary which-key behavior intact.

Runtime verification against the actual pinned which-key.nvim installation is
required; static parser tests alone do not establish that the hook attaches,
suppresses the window, or restores cleanly.

## Deferred

- Hydra mode.
- The built-in marks, registers, spelling, and preset plugins.
- Pixel-accurate `classic`/`modern`/`helix` layout parity.
- A generic third-party which-key-alternative SDK.
- Any reimplementation of trigger detection, delay timing, or the mapping
  tree.
