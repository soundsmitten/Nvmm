//
//  NvimMate
//  NvimMateSignature.swift
//
//  Bounded native signature-help state mirrored from Blink's resolved result.
//

import Foundation

nonisolated struct NvimMateSignatureLimits: Sendable {
    var maximumItems = 64
    var maximumTextBytes = 4_096
}

nonisolated struct NvimMateSignatureItem: Sendable, Equatable {
    var label: String
    var activeParameterRange: Range<Int>?
}

nonisolated struct NvimMateSignatureState: Sendable, Equatable {
    var generation: UInt64
    var items: [NvimMateSignatureItem]
    var activeIndex: Int?
    var anchorOffset: Int?
    var suppressesCompletion: Bool
    var isVisible: Bool

    static let hidden = NvimMateSignatureState(
        generation: 0, items: [], activeIndex: nil, anchorOffset: nil,
        suppressesCompletion: false, isVisible: false)
}

nonisolated enum NvimMateSignatureEvent: Sendable, Equatable {
    case show(generation: UInt64, items: [NvimMateSignatureItem],
              activeIndex: Int?, anchorOffset: Int?,
              suppressesCompletion: Bool)
    case hide(generation: UInt64)

    init?(arguments: [MPValue], limits: NvimMateSignatureLimits) {
        guard arguments.count == 1, case .map = arguments[0],
              let type = arguments[0].mapValue(for: "type")?.stringValue,
              let generation = Self.nonnegativeInteger(
                arguments[0].mapValue(for: "generation"))
        else { return nil }

        switch type {
        case "show":
            guard let values = arguments[0].mapValue(for: "items")?.arrayValue,
                  !values.isEmpty,
                  values.count <= limits.maximumItems
            else { return nil }

            var items: [NvimMateSignatureItem] = []
            items.reserveCapacity(values.count)
            for value in values {
                guard let item = Self.item(value, limits: limits) else {
                    return nil
                }
                items.append(item)
            }

            let active = Self.optionalIndex(
                arguments[0].mapValue(for: "active"))
            let anchor = Self.optionalIndex(
                arguments[0].mapValue(for: "anchor_offset"))
            let suppressesCompletion = arguments[0]
                .mapValue(for: "suppress_completion")?.boolValue ?? false
            guard active.isValid, anchor.isValid,
                  active.index.map(items.indices.contains) ?? true,
                  anchor.index.map({
                    $0 <= limits.maximumTextBytes
                  }) ?? true
            else { return nil }

            self = .show(generation: generation, items: items,
                         activeIndex: active.index,
                         anchorOffset: anchor.index,
                         suppressesCompletion: suppressesCompletion)
        case "hide":
            self = .hide(generation: generation)
        default:
            return nil
        }
    }

    private static func item(
        _ value: MPValue, limits: NvimMateSignatureLimits
    ) -> NvimMateSignatureItem? {
        guard case .map = value,
              let label = value.mapValue(for: "label")?.stringValue,
              !label.isEmpty,
              label.utf8.count <= limits.maximumTextBytes,
              let start = value.mapValue(for: "parameter_start")?
                .integer?.signed,
              let end = value.mapValue(for: "parameter_end")?
                .integer?.signed
        else { return nil }

        let range: Range<Int>?
        if start == -1, end == -1 {
            range = nil
        } else {
            guard start >= 0, end > start,
                  let lower = Int(exactly: start),
                  let upper = Int(exactly: end),
                  upper <= label.utf8.count,
                  String.Index(label.utf8.index(
                    label.utf8.startIndex, offsetBy: lower), within: label) != nil,
                  String.Index(label.utf8.index(
                    label.utf8.startIndex, offsetBy: upper), within: label) != nil
            else { return nil }
            range = lower..<upper
        }
        return NvimMateSignatureItem(
            label: label, activeParameterRange: range)
    }

    private static func nonnegativeInteger(_ value: MPValue?) -> UInt64? {
        guard let signed = value?.integer?.signed, signed >= 0 else { return nil }
        return UInt64(signed)
    }

    private static func optionalIndex(_ value: MPValue?) ->
        (isValid: Bool, index: Int?) {
        guard let signed = value?.integer?.signed else { return (false, nil) }
        if signed == -1 { return (true, nil) }
        guard signed >= 0, let index = Int(exactly: signed) else {
            return (false, nil)
        }
        return (true, index)
    }
}

nonisolated struct NvimMateSignatureModel: Sendable {
    private(set) var state = NvimMateSignatureState.hidden

    mutating func apply(_ event: NvimMateSignatureEvent) ->
        NvimMateSignatureState? {
        switch event {
        case .show(let generation, let items, let activeIndex,
                   let anchorOffset, let suppressesCompletion):
            guard generation > state.generation else { return nil }
            state = NvimMateSignatureState(
                generation: generation, items: items,
                activeIndex: activeIndex, anchorOffset: anchorOffset,
                suppressesCompletion: suppressesCompletion, isVisible: true)
        case .hide(let generation):
            guard generation > state.generation else { return nil }
            state = NvimMateSignatureState(
                generation: generation, items: [], activeIndex: nil,
                anchorOffset: nil, suppressesCompletion: false,
                isVisible: false)
        }
        return state
    }

    mutating func invalidate() -> NvimMateSignatureState? {
        guard state.isVisible else { return nil }
        state.items = []
        state.activeIndex = nil
        state.anchorOffset = nil
        state.suppressesCompletion = false
        state.isVisible = false
        return state
    }
}

nonisolated enum NvimMateSignatureAdapter {
    static let restoreLua = #"""
        local owner = ...
        local bridge = rawget(_G, 'nvimmate_signature_bridge')
        if type(bridge) == 'table' and bridge.owner == owner
          and type(bridge.restore) == 'function' then
          pcall(bridge.restore)
        end
        """#

    static let selectLua = #"""
        local owner, generation, index = ...
        local bridge = rawget(_G, 'nvimmate_signature_bridge')
        if type(bridge) == 'table' and bridge.owner == owner
          and type(bridge.select) == 'function' then
          bridge.select(generation, index)
        end
        """#

    static let setupLua = #"""
        local owner = ...
        local bridge = rawget(_G, 'nvimmate_signature_bridge')
        if type(bridge) == 'table' and bridge.version == 3
          and bridge.attached then
          bridge.owner = type(owner) == 'string' and owner or nil
          return
        end
        if type(bridge) == 'table' and type(bridge.restore) == 'function' then
          pcall(bridge.restore)
        end
        bridge = { version = 3, generation = 0, attached = false,
                   signature_labels = nil, suppress_completion = false }
        _G.nvimmate_signature_bridge = bridge
        bridge.owner = type(owner) == 'string' and owner or nil

        local ok, window = pcall(require, 'blink.cmp.signature.window')
        if not ok or type(window) ~= 'table'
          or type(window.open_with_signature_help) ~= 'function'
          or type(window.close) ~= 'function' then
          return
        end

        local max_items = 64
        local max_text_bytes = 4096

        local menu_ok, menu = pcall(
          require, 'blink.cmp.completion.windows.menu')
        local list_ok, list = pcall(require, 'blink.cmp.completion.list')

        local function compact(value)
          return type(value) == 'string' and value:gsub('%s+', '') or ''
        end

        local function call_tail(value)
          local normalized = compact(value)
          local start = normalized:find('(', 1, true)
          return start and normalized:sub(start) or normalized
        end

        local function item_matches_signature(item, labels)
          if type(item) ~= 'table' then return false end
          local details = type(item.labelDetails) == 'table'
            and item.labelDetails or {}
          local candidates = {
            item.label,
            (type(item.label) == 'string' and item.label or '')
              .. (type(details.detail) == 'string' and details.detail or ''),
            details.detail,
          }
          for _, candidate in ipairs(candidates) do
            local normalized = compact(candidate)
            local tail = call_tail(candidate)
            if normalized ~= '' then
              for _, label in ipairs(labels or {}) do
                local signature = compact(label)
                local signature_tail = call_tail(label)
                if normalized == signature or normalized == signature_tail
                  or tail == signature_tail then
                  return true
                end
              end
            end
          end
          return false
        end

        local function completion_is_redundant(items, labels)
          if type(items) ~= 'table' or #items == 0
            or type(labels) ~= 'table' or #labels == 0 then
            return false
          end
          for _, item in ipairs(items) do
            if not item_matches_signature(item, labels) then return false end
          end
          return true
        end

        local function publish_suppression(value)
          if bridge.suppress_completion == value then return end
          bridge.suppress_completion = value
          if type(bridge.last_show) ~= 'table' then return end
          bridge.generation = bridge.generation + 1
          bridge.last_show.generation = bridge.generation
          bridge.last_show.suppress_completion = value
          vim.rpcnotify(0, 'nvimmate_signature', bridge.last_show)
        end

        local original_menu_open
        if menu_ok and type(menu) == 'table'
          and type(menu.open_with_items) == 'function' then
          original_menu_open = menu.open_with_items
          bridge.menu_open_with_items = function(context, items)
            if completion_is_redundant(items, bridge.signature_labels) then
              publish_suppression(true)
              menu.close()
              return
            end
            publish_suppression(false)
            original_menu_open(context, items)
          end
          menu.open_with_items = bridge.menu_open_with_items
        end

        local function text(value)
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

        local function parameter_range(label, signature, help)
          local active = signature.activeParameter
          if type(active) ~= 'number' then active = help.activeParameter end
          if type(active) ~= 'number' or type(signature.parameters) ~= 'table'
            or active < 0 then
            return -1, -1
          end
          local parameter = signature.parameters[math.floor(active) + 1]
          if type(parameter) ~= 'table' then return -1, -1 end

          if type(parameter.label) == 'table'
            and type(parameter.label[1]) == 'number'
            and type(parameter.label[2]) == 'number' then
            local start_ok, start_byte = pcall(
              vim.str_byteindex, label, 'utf-16', parameter.label[1], false)
            local end_ok, end_byte = pcall(
              vim.str_byteindex, label, 'utf-16', parameter.label[2], false)
            if start_ok and end_ok and start_byte >= 0
              and end_byte > start_byte and end_byte <= #label then
              return start_byte, end_byte
            end
          elseif type(parameter.label) == 'string' then
            local start_byte, end_byte = label:find(parameter.label, 1, true)
            if start_byte then return start_byte - 1, end_byte end
          end
          return -1, -1
        end

        local function call_offset(context)
          if type(context) ~= 'table' or type(context.line) ~= 'string'
            or type(context.cursor) ~= 'table'
            or type(context.cursor[2]) ~= 'number' then
            return -1
          end
          local prefix = context.line:sub(1, context.cursor[2])
          local depth = 0
          for index = #prefix, 1, -1 do
            local byte = prefix:byte(index)
            if byte == 41 then
              depth = depth + 1
            elseif byte == 40 then
              if depth == 0 then
                return math.min(
                  vim.fn.strdisplaywidth(prefix:sub(index)), max_text_bytes)
              end
              depth = depth - 1
            end
          end
          return -1
        end

        local function publish(context, help)
          if type(help) ~= 'table' or type(help.signatures) ~= 'table'
            or #help.signatures == 0 then
            bridge.generation = bridge.generation + 1
            bridge.signature_labels = nil
            bridge.suppress_completion = false
            bridge.last_show = nil
            bridge.context = nil
            bridge.help = nil
            vim.rpcnotify(0, 'nvimmate_signature', {
              type = 'hide', generation = bridge.generation,
            })
            return
          end

          local active = type(help.activeSignature) == 'number'
            and math.floor(help.activeSignature) or 0
          local count = math.min(#help.signatures, max_items)
          if active < 0 or active >= count then active = 0 end
          local items = {}
          local labels = {}
          for index = 1, count do
            local signature = help.signatures[index]
            local label = type(signature) == 'table'
              and text(signature.label) or ''
            local parameter_start, parameter_end = -1, -1
            if index == active + 1 and type(signature) == 'table' then
              parameter_start, parameter_end = parameter_range(
                label, signature, help)
            end
            items[index] = {
              label = label,
              parameter_start = parameter_start,
              parameter_end = parameter_end,
            }
            labels[index] = label
          end

          local suppresses_completion = list_ok
            and completion_is_redundant(list.items, labels) or false
          local was_suppressed = bridge.suppress_completion
          bridge.signature_labels = labels
          bridge.suppress_completion = suppresses_completion
          bridge.context = context
          bridge.help = help
          if suppresses_completion and menu_ok then
            menu.close()
          elseif was_suppressed and original_menu_open and list_ok
            and list.context ~= nil and type(list.items) == 'table'
            and #list.items > 0 then
            original_menu_open(list.context, list.items)
          end

          bridge.generation = bridge.generation + 1
          bridge.last_show = {
            type = 'show', generation = bridge.generation, items = items,
            active = active, anchor_offset = call_offset(context),
            suppress_completion = suppresses_completion,
          }
          vim.rpcnotify(0, 'nvimmate_signature', bridge.last_show)
        end

        local original_open = window.open_with_signature_help
        local original_close = window.close
        bridge.window_open = function(context, help)
          publish(context, help)
        end
        bridge.window_close = function()
          original_close()
          bridge.signature_labels = nil
          bridge.suppress_completion = false
          bridge.last_show = nil
          bridge.context = nil
          bridge.help = nil
          bridge.generation = bridge.generation + 1
          vim.rpcnotify(0, 'nvimmate_signature', {
            type = 'hide', generation = bridge.generation,
          })
        end
        window.open_with_signature_help = bridge.window_open
        window.close = bridge.window_close
        bridge.restore = function()
          bridge.attached = false
          if window.open_with_signature_help == bridge.window_open then
            window.open_with_signature_help = original_open
          end
          if window.close == bridge.window_close then
            window.close = original_close
          end
          if menu_ok and menu.open_with_items == bridge.menu_open_with_items then
            menu.open_with_items = original_menu_open
          end
          local restore_context = bridge.context
          local restore_help = bridge.help
          local was_suppressed = bridge.suppress_completion
          bridge.signature_labels = nil
          bridge.suppress_completion = false
          bridge.last_show = nil
          bridge.context = nil
          bridge.help = nil
          if was_suppressed and original_menu_open and list_ok
            and list.context ~= nil and type(list.items) == 'table'
            and #list.items > 0 then
            original_menu_open(list.context, list.items)
          end
          if type(restore_context) == 'table'
            and type(restore_help) == 'table' then
            original_open(restore_context, restore_help)
          end
        end
        bridge.select = function(generation, index)
          local help = bridge.help
          if generation ~= bridge.generation or type(index) ~= 'number'
            or type(help) ~= 'table' or type(help.signatures) ~= 'table'
            or index < 0 or index >= #help.signatures
            or type(bridge.context) ~= 'table' then
            return false
          end
          help.activeSignature = math.floor(index)
          local trigger_ok, trigger = pcall(
            require, 'blink.cmp.signature.trigger')
          if trigger_ok and type(trigger.set_active_signature_help) == 'function' then
            trigger.set_active_signature_help(help)
          end
          window.open_with_signature_help(bridge.context, help)
          return true
        end
        bridge.attached = true
        """#
}
