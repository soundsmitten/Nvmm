//
//  NvimMate
//  NvimMateHover.swift
//
//  Bounded native hover state mirrored from Neovim's resolved presentation.
//

import Foundation

nonisolated struct NvimMateHoverLimits: Sendable {
    var maximumTextBytes = 65_536
}

nonisolated enum NvimMateHoverFormat: String, Sendable {
    case markdown
    case plaintext
}

nonisolated struct NvimMateHoverState: Sendable, Equatable {
    var generation: UInt64
    var content: String
    var format: NvimMateHoverFormat
    var isVisible: Bool

    static let hidden = NvimMateHoverState(
        generation: 0, content: "", format: .markdown, isVisible: false)
}

nonisolated enum NvimMateHoverEvent: Sendable, Equatable {
    case show(generation: UInt64, content: String, format: NvimMateHoverFormat)
    case hide(generation: UInt64)

    init?(arguments: [MPValue], limits: NvimMateHoverLimits) {
        guard arguments.count == 1, case .map = arguments[0],
              let type = arguments[0].mapValue(for: "type")?.stringValue,
              let signed = arguments[0].mapValue(for: "generation")?
                .integer?.signed,
              signed >= 0
        else { return nil }
        let generation = UInt64(signed)

        switch type {
        case "show":
            guard let content = arguments[0].mapValue(for: "content")?
                .stringValue,
                  !content.isEmpty,
                  content.utf8.count <= limits.maximumTextBytes,
                  let rawFormat = arguments[0].mapValue(for: "format")?
                    .stringValue,
                  let format = NvimMateHoverFormat(rawValue: rawFormat)
            else { return nil }
            self = .show(
                generation: generation, content: content, format: format)
        case "hide":
            self = .hide(generation: generation)
        default:
            return nil
        }
    }
}

nonisolated struct NvimMateHoverModel: Sendable {
    private(set) var state = NvimMateHoverState.hidden

    mutating func apply(_ event: NvimMateHoverEvent) -> NvimMateHoverState? {
        switch event {
        case .show(let generation, let content, let format):
            guard generation > state.generation else { return nil }
            state = NvimMateHoverState(
                generation: generation, content: content,
                format: format, isVisible: true)
        case .hide(let generation):
            guard generation > state.generation else { return nil }
            state = NvimMateHoverState(
                generation: generation, content: "",
                format: .markdown, isVisible: false)
        }
        return state
    }

    mutating func invalidate() -> NvimMateHoverState? {
        guard state.isVisible else { return nil }
        state.content = ""
        state.isVisible = false
        return state
    }
}

nonisolated enum NvimMateHoverAdapter {
    static let restoreLua = #"""
        local owner = ...
        local bridge = rawget(_G, 'nvimmate_hover_bridge')
        if type(bridge) == 'table' and bridge.owner == owner
          and type(bridge.restore) == 'function' then
          pcall(bridge.restore)
        end
        """#

    static let setupLua = #"""
        local owner = ...
        local bridge = rawget(_G, 'nvimmate_hover_bridge')
        if type(bridge) == 'table' and bridge.version == 1
          and bridge.attached then
          bridge.owner = type(owner) == 'string' and owner or nil
          return
        end
        if type(bridge) == 'table' and type(bridge.restore) == 'function' then
          pcall(bridge.restore)
        end

        local util = vim.lsp and vim.lsp.util
        if type(util) ~= 'table'
          or type(util.open_floating_preview) ~= 'function' then
          return
        end

        bridge = {
          version = 1, generation = 0, attached = false, visible = false,
          owner = type(owner) == 'string' and owner or nil,
        }
        _G.nvimmate_hover_bridge = bridge
        local original_open = util.open_floating_preview
        local max_text_bytes = 65536
        local group = vim.api.nvim_create_augroup(
          'NvimMateNativeHover', { clear = true })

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

        local function hide()
          if not bridge.visible then return end
          bridge.visible = false
          bridge.last = nil
          bridge.generation = bridge.generation + 1
          vim.rpcnotify(0, 'nvimmate_hover', {
            type = 'hide', generation = bridge.generation,
          })
        end

        bridge.open = function(contents, syntax, opts)
          if type(opts) ~= 'table'
            or opts.focus_id ~= 'textDocument/hover'
            or type(contents) ~= 'table' then
            return original_open(contents, syntax, opts)
          end

          local content = bounded_text(table.concat(contents, '\n'))
          if content == '' then
            return original_open(contents, syntax, opts)
          end
          local format = syntax == 'markdown' and 'markdown' or 'plaintext'
          bridge.generation = bridge.generation + 1
          bridge.visible = true
          bridge.last = { contents = contents, syntax = syntax, opts = opts }
          vim.rpcnotify(0, 'nvimmate_hover', {
            type = 'show', generation = bridge.generation,
            content = content, format = format,
          })

          local buffer, window = original_open(contents, syntax, opts)
          vim.schedule(function()
            if type(window) == 'number'
              and vim.api.nvim_win_is_valid(window) then
              pcall(vim.api.nvim_win_close, window, true)
            end
          end)
          return buffer, window
        end
        util.open_floating_preview = bridge.open

        vim.api.nvim_create_autocmd({
          'CursorMoved', 'CursorMovedI', 'InsertCharPre', 'BufLeave',
        }, { group = group, callback = hide })

        bridge.restore = function()
          bridge.attached = false
          pcall(vim.api.nvim_del_augroup_by_id, group)
          if util.open_floating_preview == bridge.open then
            util.open_floating_preview = original_open
          end
          local last = bridge.last
          bridge.visible = false
          bridge.last = nil
          if type(last) == 'table' then
            pcall(original_open, last.contents, last.syntax, last.opts)
          end
        end
        bridge.attached = true
        """#
}
