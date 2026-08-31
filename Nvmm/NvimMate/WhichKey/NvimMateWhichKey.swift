//
//  NvimMate
//  NvimMateWhichKey.swift
//
//  Bounded native which-key state mirrored from which-key.nvim's already
//  resolved and sorted mapping tree. This never reimplements which-key's
//  trigger detection, tree resolution, delay timing, or sort order.
//

import Foundation

nonisolated struct NvimMateWhichKeyLimits: Sendable {
    var maximumItems = 64
    var maximumPrefixKeys = 16
    var maximumTextBytes = 256
}

nonisolated struct NvimMateWhichKeyItem: Sendable, Equatable {
    var key: String
    var rawKey: String
    var desc: String
    var isGroup: Bool
}

nonisolated struct NvimMateWhichKeyState: Sendable, Equatable {
    var generation: UInt64
    var items: [NvimMateWhichKeyItem]
    var prefix: [String]
    var isVisible: Bool

    static let hidden = NvimMateWhichKeyState(
        generation: 0, items: [], prefix: [], isVisible: false)
}

nonisolated enum NvimMateWhichKeyEvent: Sendable, Equatable {
    case show(
        generation: UInt64, items: [NvimMateWhichKeyItem], prefix: [String])
    case hide(generation: UInt64)

    init?(arguments: [MPValue], limits: NvimMateWhichKeyLimits) {
        guard arguments.count == 1, case .map = arguments[0],
              let type = arguments[0].mapValue(for: "type")?.stringValue,
              let signed = arguments[0].mapValue(for: "generation")?
                .integer?.signed,
              signed >= 0
        else { return nil }
        let generation = UInt64(signed)

        switch type {
        case "show":
            guard let rawItems = arguments[0].mapValue(for: "items")?
                .arrayValue,
                  rawItems.count <= limits.maximumItems,
                  let rawPrefix = arguments[0].mapValue(for: "prefix")?
                    .arrayValue,
                  rawPrefix.count <= limits.maximumPrefixKeys
            else { return nil }

            var items: [NvimMateWhichKeyItem] = []
            for rawItem in rawItems {
                guard let item = Self.parseItem(rawItem, limits: limits)
                else { return nil }
                items.append(item)
            }

            var prefix: [String] = []
            for rawKey in rawPrefix {
                guard let value = rawKey.stringValue,
                      value.utf8.count <= limits.maximumTextBytes
                else { return nil }
                prefix.append(value)
            }

            self = .show(generation: generation, items: items, prefix: prefix)
        case "hide":
            self = .hide(generation: generation)
        default:
            return nil
        }
    }

    private static func parseItem(
        _ value: MPValue, limits: NvimMateWhichKeyLimits
    ) -> NvimMateWhichKeyItem? {
        guard case .map = value,
              let key = value.mapValue(for: "key")?.stringValue,
              key.utf8.count <= limits.maximumTextBytes,
              let rawKey = value.mapValue(for: "raw_key")?.stringValue,
              rawKey.utf8.count <= limits.maximumTextBytes,
              let desc = value.mapValue(for: "desc")?.stringValue,
              desc.utf8.count <= limits.maximumTextBytes,
              let isGroup = value.mapValue(for: "group")?.boolValue
        else { return nil }
        return NvimMateWhichKeyItem(
            key: key, rawKey: rawKey, desc: desc, isGroup: isGroup)
    }
}

nonisolated struct NvimMateWhichKeyModel: Sendable {
    private(set) var state = NvimMateWhichKeyState.hidden

    mutating func apply(
        _ event: NvimMateWhichKeyEvent
    ) -> NvimMateWhichKeyState? {
        switch event {
        case .show(let generation, let items, let prefix):
            guard generation > state.generation else { return nil }
            state = NvimMateWhichKeyState(
                generation: generation, items: items, prefix: prefix,
                isVisible: true)
        case .hide(let generation):
            guard generation > state.generation else { return nil }
            state = NvimMateWhichKeyState(
                generation: generation, items: [], prefix: [],
                isVisible: false)
        }
        return state
    }

    mutating func invalidate() -> NvimMateWhichKeyState? {
        guard state.isVisible else { return nil }
        state.items = []
        state.isVisible = false
        return state
    }
}

/// Installs three narrow monkey-patches on which-key.nvim's internal
/// modules, none of which touch trigger detection, tree resolution, delay
/// timing, or sort order:
///
/// - `which-key.win`'s `show` gains an injected `opts.hide = true`, so the
///   floating window which-key already creates is fully valid (buffer,
///   window, geometry) but never drawn on screen.
/// - `which-key.view`'s `sort` calls through to the original sort first,
///   then reads the now-sorted item list's already-formatted `key`,
///   `raw_key`, `desc`, and `group` fields to publish a bounded snapshot.
/// - `which-key.view`'s `hide` calls through, then publishes a hide
///   snapshot, covering every one of which-key's own hide triggers
///   (Escape, executing a leaf mapping, mode changes) with no new logic.
nonisolated enum NvimMateWhichKeyAdapter {
    static let restoreLua = #"""
        local owner = ...
        local bridge = rawget(_G, 'nvimmate_whichkey_bridge')
        if type(bridge) == 'table' and bridge.owner == owner
          and type(bridge.restore) == 'function' then
          pcall(bridge.restore)
        end
        """#

    static let setupLua = #"""
        local owner = ...
        local bridge = rawget(_G, 'nvimmate_whichkey_bridge')
        if type(bridge) == 'table' and bridge.version == 1
          and bridge.attached then
          bridge.owner = type(owner) == 'string' and owner or nil
          return
        end
        if type(bridge) == 'table' and type(bridge.restore) == 'function' then
          pcall(bridge.restore)
        end

        local ok_win, win = pcall(require, 'which-key.win')
        local ok_view, view = pcall(require, 'which-key.view')
        local ok_state, state_mod = pcall(require, 'which-key.state')
        if not ok_win or not ok_view or not ok_state
          or type(win.show) ~= 'function'
          or type(view.sort) ~= 'function'
          or type(view.hide) ~= 'function' then
          return
        end

        bridge = {
          version = 1, generation = 0, visible = false, attached = false,
          owner = type(owner) == 'string' and owner or nil,
        }
        _G.nvimmate_whichkey_bridge = bridge

        local max_items = 64
        local max_prefix_keys = 16
        local max_text_bytes = 256

        local function bounded_text(value)
          if type(value) ~= 'string' then return '' end
          if #value <= max_text_bytes then return value end
          local finish = max_text_bytes
          while finish > 0 do
            local byte = value:byte(finish + 1)
            if not byte or byte < 0x80 or byte > 0xBF then break end
            finish = finish - 1
          end
          return value:sub(1, finish)
        end

        local original_win_show = win.show
        bridge.patched_win_show = function(self, opts)
          opts = opts or {}
          opts.hide = true
          return original_win_show(self, opts)
        end
        win.show = bridge.patched_win_show

        local original_sort = view.sort
        bridge.patched_sort = function(nodes, fields)
          original_sort(nodes, fields)
          if not bridge.attached then return end

          local items = {}
          for _, item in ipairs(nodes) do
            if #items >= max_items then break end
            items[#items + 1] = {
              key = bounded_text(item.key),
              raw_key = bounded_text(item.raw_key),
              desc = bounded_text(item.desc),
              group = item.group and true or false,
            }
          end

          local prefix = {}
          local current = state_mod.state
          if type(current) == 'table' and type(current.node) == 'table'
            and type(current.node.path) == 'table' then
            for _, key in ipairs(current.node.path) do
              if #prefix >= max_prefix_keys then break end
              prefix[#prefix + 1] = bounded_text(key)
            end
          end

          bridge.generation = bridge.generation + 1
          bridge.visible = true
          vim.rpcnotify(0, 'nvimmate_whichkey', {
            type = 'show', generation = bridge.generation,
            items = items, prefix = prefix,
          })
        end
        view.sort = bridge.patched_sort

        local original_hide = view.hide
        bridge.patched_hide = function(...)
          local was_visible = bridge.visible
          original_hide(...)
          if not bridge.attached or not was_visible then return end
          bridge.visible = false
          bridge.generation = bridge.generation + 1
          vim.rpcnotify(0, 'nvimmate_whichkey', {
            type = 'hide', generation = bridge.generation,
          })
        end
        view.hide = bridge.patched_hide

        bridge.restore = function()
          bridge.attached = false
          if win.show == bridge.patched_win_show then
            win.show = original_win_show
          end
          if view.sort == bridge.patched_sort then
            view.sort = original_sort
          end
          if view.hide == bridge.patched_hide then
            view.hide = original_hide
          end
          bridge.visible = false
        end
        bridge.attached = true
        """#
}
