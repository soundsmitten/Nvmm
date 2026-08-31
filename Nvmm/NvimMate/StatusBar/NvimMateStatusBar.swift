//
//  NvimMate
//  NvimMateStatusBar.swift
//
//  Bounded native status state mirrored from Neovim.
//

import CoreGraphics
import Foundation

nonisolated struct NvimMateStatusBarLimits: Sendable {
    var maximumTextBytes = 1_024
    var maximumLSPClients = 16
    var maximumWindows = 128
    var maximumOcclusions = 128
}

nonisolated enum NvimMateStatusBarScope: String, CaseIterable, Sendable {
    case eachSplit = "each_split"
    case activeWindow = "active_window"

    var title: String {
        switch self {
        case .eachSplit: String(localized: "Each Split")
        case .activeWindow: String(localized: "Active Window")
        }
    }
}

nonisolated enum NvimMateStatusBarPreferences {
    static let scopeDefaultsKey = "NvimMateStatusBarScope"

    static var scope: NvimMateStatusBarScope {
        guard let raw = UserDefaults.standard.string(forKey: scopeDefaultsKey),
              let scope = NvimMateStatusBarScope(rawValue: raw)
        else { return .eachSplit }
        return scope
    }

    static func setScope(_ scope: NvimMateStatusBarScope) {
        UserDefaults.standard.set(scope.rawValue, forKey: scopeDefaultsKey)
    }
}

nonisolated enum NvimMateEditorMode: Sendable, Equatable {
    case normal
    case insert
    case visual
    case select
    case command
    case replace
    case terminal
    case other(String)

    init(rawValue: String) {
        if rawValue.hasPrefix("no") || rawValue.hasPrefix("n") {
            self = .normal
        } else if rawValue.hasPrefix("i") {
            self = .insert
        } else if rawValue.hasPrefix("v")
                    || rawValue == "V" || rawValue.hasPrefix("\u{16}") {
            self = .visual
        } else if rawValue.hasPrefix("s")
                    || rawValue == "S" || rawValue.hasPrefix("\u{13}") {
            self = .select
        } else if rawValue.hasPrefix("c") {
            self = .command
        } else if rawValue.hasPrefix("R") || rawValue.hasPrefix("r") {
            self = .replace
        } else if rawValue.hasPrefix("t") {
            self = .terminal
        } else {
            self = .other(rawValue)
        }
    }

    var label: String {
        switch self {
        case .normal: "NORMAL"
        case .insert: "INSERT"
        case .visual: "VISUAL"
        case .select: "SELECT"
        case .command: "COMMAND"
        case .replace: "REPLACE"
        case .terminal: "TERMINAL"
        case .other(let raw): raw.uppercased()
        }
    }
}

nonisolated struct NvimMateDiagnosticCounts: Sendable, Equatable {
    var errors: Int
    var warnings: Int
    var information: Int
    var hints: Int

    var isEmpty: Bool {
        errors == 0 && warnings == 0 && information == 0 && hints == 0
    }
}

nonisolated struct NvimMateStatusBarState: Sendable, Equatable {
    var generation: UInt64
    var mode: NvimMateEditorMode
    var fileName: String
    var isModified: Bool
    var isReadOnly: Bool
    var branch: String
    var diagnostics: NvimMateDiagnosticCounts
    var lspClients: [String]
    var line: Int
    var column: Int
    var lineCount: Int
    var isVisible: Bool

    static let hidden = NvimMateStatusBarState(
        generation: 0, mode: .normal, fileName: "", isModified: false,
        isReadOnly: false, branch: "", diagnostics: .init(
            errors: 0, warnings: 0, information: 0, hints: 0),
        lspClients: [], line: 1, column: 1, lineCount: 1,
        isVisible: false)
}

nonisolated struct NvimMateStatusBarPaneState: Sendable, Equatable {
    var windowID: UInt64
    var row: Int
    var column: Int
    var width: Int
    var isCurrent: Bool
    var status: NvimMateStatusBarState
}

nonisolated struct NvimMateStatusBarOcclusion: Sendable, Equatable {
    var row: Int
    var column: Int
    var width: Int
    var height: Int

    func intersects(_ pane: NvimMateStatusBarPaneState) -> Bool {
        row <= pane.row && pane.row < row + height
            && column < pane.column + pane.width
            && pane.column < column + width
    }
}

nonisolated struct NvimMateStatusBarSnapshot: Sendable, Equatable {
    var generation: UInt64
    var panes: [NvimMateStatusBarPaneState]
    var occlusions: [NvimMateStatusBarOcclusion]
    var isVisible: Bool

    static let hidden = NvimMateStatusBarSnapshot(
        generation: 0, panes: [], occlusions: [], isVisible: false)

    var currentPane: NvimMateStatusBarPaneState? {
        panes.first(where: \.isCurrent) ?? panes.first
    }
}

nonisolated enum NvimMateStatusBarGeometry {
    static func frame(
        for pane: NvimMateStatusBarPaneState,
        editorBounds: CGRect, cellSize: CGSize
    ) -> CGRect? {
        guard cellSize.width > 0, cellSize.height > 0,
              pane.row >= 0, pane.column >= 0, pane.width > 0 else { return nil }
        let raw = CGRect(
            x: editorBounds.minX + CGFloat(pane.column) * cellSize.width,
            y: editorBounds.maxY - CGFloat(pane.row + 1) * cellSize.height,
            width: CGFloat(pane.width) * cellSize.width,
            height: cellSize.height)
        let clipped = raw.intersection(editorBounds)
        return clipped.isNull || clipped.isEmpty ? nil : clipped
    }
}

nonisolated enum NvimMateStatusBarEvent: Sendable, Equatable {
    case update(NvimMateStatusBarSnapshot)
    case hide(generation: UInt64)

    init?(arguments: [MPValue], limits: NvimMateStatusBarLimits) {
        guard arguments.count == 1, case .map = arguments[0],
              let type = arguments[0].mapValue(for: "type")?.stringValue,
              let generation = Self.nonnegativeInteger(
                arguments[0], key: "generation")
        else { return nil }
        if type == "hide" {
            self = .hide(generation: UInt64(generation))
            return
        }
        guard type == "update",
              let rawPanes = arguments[0].mapValue(for: "windows")?.arrayValue,
              rawPanes.count <= limits.maximumWindows,
              let rawOcclusions = arguments[0].mapValue(
                for: "occlusions")?.arrayValue,
              rawOcclusions.count <= limits.maximumOcclusions
        else { return nil }
        var panes: [NvimMateStatusBarPaneState] = []
        var windowIDs = Set<UInt64>()
        for pane in rawPanes {
            guard let parsed = Self.parsePane(
                pane, generation: UInt64(generation), limits: limits),
                  windowIDs.insert(parsed.windowID).inserted
            else { return nil }
            panes.append(parsed)
        }
        var occlusions: [NvimMateStatusBarOcclusion] = []
        for occlusion in rawOcclusions {
            guard case .map = occlusion,
                  let row = Self.nonnegativeInteger(occlusion, key: "row"),
                  let column = Self.nonnegativeInteger(
                    occlusion, key: "screen_column"),
                  let width = Self.positiveInteger(occlusion, key: "width"),
                  let height = Self.positiveInteger(occlusion, key: "height")
            else { return nil }
            occlusions.append(NvimMateStatusBarOcclusion(
                row: row, column: column, width: width, height: height))
        }
        self = .update(NvimMateStatusBarSnapshot(
            generation: UInt64(generation), panes: panes,
            occlusions: occlusions, isVisible: true))
    }

    private static func parsePane(
        _ map: MPValue, generation: UInt64,
        limits: NvimMateStatusBarLimits
    ) -> NvimMateStatusBarPaneState? {
        guard case .map = map,
              let windowID = positiveInteger(map, key: "winid"),
              let row = nonnegativeInteger(map, key: "row"),
              let paneColumn = nonnegativeInteger(map, key: "screen_column"),
              let width = positiveInteger(map, key: "width"),
              let isCurrent = map.mapValue(for: "current")?.boolValue,
              let rawMode = boundedString(map, key: "mode", limits: limits),
              let fileName = boundedString(
                map, key: "file_name", limits: limits),
              let modified = map.mapValue(for: "modified")?.boolValue,
              let readOnly = map.mapValue(for: "readonly")?.boolValue,
              let branch = boundedString(map, key: "branch", limits: limits),
              let errors = nonnegativeInteger(map, key: "errors"),
              let warnings = nonnegativeInteger(map, key: "warnings"),
              let information = nonnegativeInteger(map, key: "information"),
              let hints = nonnegativeInteger(map, key: "hints"),
              let line = positiveInteger(map, key: "line"),
              let column = positiveInteger(map, key: "column"),
              let lineCount = positiveInteger(map, key: "line_count"),
              let rawClients = map.mapValue(for: "lsp_clients")?.arrayValue,
              rawClients.count <= limits.maximumLSPClients
        else { return nil }
        var clients: [String] = []
        for value in rawClients {
            guard let client = value.stringValue, !client.isEmpty,
                  client.utf8.count <= limits.maximumTextBytes
            else { return nil }
            clients.append(client)
        }
        return NvimMateStatusBarPaneState(
            windowID: UInt64(windowID), row: row, column: paneColumn,
            width: width, isCurrent: isCurrent,
            status: NvimMateStatusBarState(
                generation: generation,
                mode: NvimMateEditorMode(rawValue: rawMode),
                fileName: fileName, isModified: modified,
                isReadOnly: readOnly, branch: branch,
                diagnostics: NvimMateDiagnosticCounts(
                    errors: errors, warnings: warnings,
                    information: information, hints: hints),
                lspClients: clients, line: line, column: column,
                lineCount: lineCount, isVisible: true))
    }

    private static func boundedString(
        _ map: MPValue, key: String, limits: NvimMateStatusBarLimits
    ) -> String? {
        guard let value = map.mapValue(for: .string(key))?.stringValue,
              value.utf8.count <= limits.maximumTextBytes else { return nil }
        return value
    }

    private static func nonnegativeInteger(
        _ map: MPValue, key: String
    ) -> Int? {
        guard let signed = map.mapValue(for: .string(key))?.integer?.signed,
              signed >= 0, signed <= Int64(Int.max) else { return nil }
        return Int(signed)
    }

    private static func positiveInteger(_ map: MPValue, key: String) -> Int? {
        guard let value = nonnegativeInteger(map, key: key), value > 0 else {
            return nil
        }
        return value
    }
}

nonisolated struct NvimMateStatusBarModel: Sendable {
    private(set) var state = NvimMateStatusBarSnapshot.hidden

    mutating func apply(_ event: NvimMateStatusBarEvent)
        -> NvimMateStatusBarSnapshot? {
        switch event {
        case .update(let next):
            guard next.generation > state.generation else { return nil }
            state = next
        case .hide(let generation):
            guard generation > state.generation else { return nil }
            state = NvimMateStatusBarSnapshot.hidden
            state.generation = generation
        }
        return state
    }
}

nonisolated enum NvimMateStatusBarAdapter {
    static let restoreLua = #"""
        local owner = ...
        local bridge = rawget(_G, 'nvimmate_statusbar_bridge')
        if type(bridge) == 'table' and bridge.owner == owner
          and type(bridge.restore) == 'function' then
          pcall(bridge.restore)
        end
        """#

    static let setScopeLua = #"""
        local owner, scope = ...
        local bridge = rawget(_G, 'nvimmate_statusbar_bridge')
        if type(bridge) == 'table' and bridge.owner == owner
          and type(bridge.set_scope) == 'function' then
          bridge.set_scope(scope)
          bridge.publish()
        end
        """#

    static let setupLua = #"""
        local owner, initial_scope = ...
        local bridge = rawget(_G, 'nvimmate_statusbar_bridge')
        if type(bridge) == 'table' and bridge.version == 2
          and bridge.attached then
          bridge.owner = type(owner) == 'string' and owner or nil
          bridge.set_scope(initial_scope)
          bridge.publish()
          return
        end
        if type(bridge) == 'table' and type(bridge.restore) == 'function' then
          pcall(bridge.restore)
        end

        bridge = {
          version = 2, generation = 0, attached = true, pending = false,
          owner = type(owner) == 'string' and owner or nil,
          scope = 'active_window', statuslines = {},
        }
        _G.nvimmate_statusbar_bridge = bridge
        local group = vim.api.nvim_create_augroup(
          'NvimMateNativeStatusBar', { clear = true })

        local function count(diagnostics, severity)
          return tonumber(diagnostics[severity]) or 0
        end

        local function restore_split_options()
          for win, value in pairs(bridge.statuslines) do
            if vim.api.nvim_win_is_valid(win) then
              pcall(vim.api.nvim_set_option_value, 'statusline', value,
                { win = win, scope = 'local' })
            end
          end
          bridge.statuslines = {}
          if bridge.saved_laststatus ~= nil then
            vim.o.laststatus = bridge.saved_laststatus
            bridge.saved_laststatus = nil
          end
          pcall(vim.cmd.redrawstatus)
        end

        local function suppress_statusline(win)
          if bridge.statuslines[win] ~= nil then return end
          local ok, value = pcall(vim.api.nvim_get_option_value,
            'statusline', { win = win, scope = 'local' })
          if not ok then return end
          bridge.statuslines[win] = value
          pcall(vim.api.nvim_set_option_value, 'statusline', ' ',
            { win = win, scope = 'local' })
        end

        bridge.set_scope = function(scope)
          scope = scope == 'each_split' and scope or 'active_window'
          if scope == bridge.scope then return end
          restore_split_options()
          bridge.scope = scope
          bridge.signature = nil
          if scope == 'each_split' then
            bridge.saved_laststatus = vim.o.laststatus
            vim.o.laststatus = 2
          end
        end

        bridge.publish = function()
          if not bridge.attached then return end
          local current = vim.api.nvim_get_current_win()
          local current_mode = vim.api.nvim_get_mode().mode
          local windows, occlusions, signature = {}, {}, { bridge.scope }
          for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            local config = vim.api.nvim_win_get_config(win)
            if config.relative == '' and not config.external then
              if bridge.scope == 'each_split' then suppress_statusline(win) end
              local buffer = vim.api.nvim_win_get_buf(win)
              local cursor = vim.api.nvim_win_get_cursor(win)
              local position = vim.api.nvim_win_get_position(win)
              local name = vim.api.nvim_buf_get_name(buffer)
              local file_name = name == '' and '[No Name]'
                or vim.fn.fnamemodify(name, ':t')
              local diagnostics = vim.diagnostic.count(buffer)
              local clients = {}
              for _, client in ipairs(vim.lsp.get_clients({ bufnr = buffer })) do
                if type(client.name) == 'string' and client.name ~= '' then
                  clients[#clients + 1] = client.name
                end
              end
              table.sort(clients)
              local branch = vim.b[buffer].gitsigns_head
              if type(branch) ~= 'string' then branch = '' end
              local window = {
                winid = win,
                row = position[1] + vim.api.nvim_win_get_height(win),
                screen_column = position[2],
                width = vim.api.nvim_win_get_width(win),
                current = win == current,
                mode = win == current and current_mode or 'n',
                file_name = file_name,
                modified = vim.bo[buffer].modified,
                readonly = vim.bo[buffer].readonly,
                branch = branch,
                errors = count(diagnostics, vim.diagnostic.severity.ERROR),
                warnings = count(diagnostics, vim.diagnostic.severity.WARN),
                information = count(diagnostics, vim.diagnostic.severity.INFO),
                hints = count(diagnostics, vim.diagnostic.severity.HINT),
                lsp_clients = clients, line = cursor[1], column = cursor[2] + 1,
                line_count = vim.api.nvim_buf_line_count(buffer),
              }
              windows[#windows + 1] = window
              signature[#signature + 1] = table.concat({
                tostring(window.winid), tostring(window.row),
                tostring(window.screen_column), tostring(window.width),
                tostring(window.current), window.mode, window.file_name,
                tostring(window.modified), tostring(window.readonly),
                window.branch, tostring(window.errors),
                tostring(window.warnings), tostring(window.information),
                tostring(window.hints), table.concat(window.lsp_clients, ','),
                tostring(window.line), tostring(window.column),
                tostring(window.line_count),
              }, '\30')
            elseif not config.external and not config.hide then
              local position = vim.api.nvim_win_get_position(win)
              local border = config.border
              local has_border = type(border) == 'table' and #border > 0
                or type(border) == 'string'
                  and border ~= '' and border ~= 'none'
              local border_size = has_border and 2 or 0
              local occlusion = {
                row = position[1], screen_column = position[2],
                width = vim.api.nvim_win_get_width(win) + border_size,
                height = vim.api.nvim_win_get_height(win) + border_size,
              }
              occlusions[#occlusions + 1] = occlusion
              signature[#signature + 1] = table.concat({
                'float', tostring(win), tostring(occlusion.row),
                tostring(occlusion.screen_column), tostring(occlusion.width),
                tostring(occlusion.height),
              }, '\30')
            end
          end
          local payload = {
            type = 'update', generation = bridge.generation + 1,
            scope = bridge.scope, windows = windows,
            occlusions = occlusions,
          }
          signature = table.concat(signature, '\31')
          if signature == bridge.signature then return end
          bridge.signature = signature
          bridge.generation = payload.generation
          bridge.last = payload
          vim.rpcnotify(0, 'nvimmate_statusbar', payload)
        end

        local function schedule_publish()
          if bridge.pending then return end
          bridge.pending = true
          vim.schedule(function()
            bridge.pending = false
            bridge.publish()
          end)
        end

        vim.api.nvim_create_autocmd({
          'ModeChanged', 'BufEnter', 'BufWinEnter', 'BufFilePost',
          'BufModifiedSet', 'CursorMoved', 'CursorMovedI',
          'DiagnosticChanged', 'LspAttach', 'LspDetach', 'WinEnter', 'WinNew',
          'WinClosed', 'WinScrolled', 'TabEnter', 'WinResized', 'VimResized',
        }, { group = group, callback = schedule_publish })
        vim.api.nvim_create_autocmd('User', {
          group = group, pattern = 'GitSignsUpdate',
          callback = schedule_publish,
        })

        bridge.restore = function()
          if not bridge.attached then return end
          bridge.attached = false
          pcall(vim.api.nvim_del_augroup_by_id, group)
          restore_split_options()
          bridge.generation = bridge.generation + 1
          vim.rpcnotify(0, 'nvimmate_statusbar', {
            type = 'hide', generation = bridge.generation,
          })
        end
        bridge.set_scope(initial_scope)
        bridge.publish()
        """#
}
