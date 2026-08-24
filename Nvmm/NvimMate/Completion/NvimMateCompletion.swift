//
//  NvimMate
//  NvimMateCompletion.swift
//
//  Bounded native completion state mirrored from Blink's ranked list.
//

import Foundation

nonisolated struct NvimMateCompletionItem: Sendable, Equatable {
    var label: String
    var labelDetail: String
    var labelDescription: String
    var kind: String
    var sourceID: String
    var sourceName: String
    var isDeprecated: Bool
}

nonisolated struct NvimMateCompletionState: Sendable, Equatable {
    var generation: UInt64
    var items: [NvimMateCompletionItem]
    var selectedIndex: Int?
    var anchorOffset: Int?
    var isVisible: Bool

    static let hidden = NvimMateCompletionState(
        generation: 0, items: [], selectedIndex: nil, anchorOffset: nil,
        isVisible: false)
}

nonisolated enum NvimMateCompletionEvent: Sendable, Equatable {
    case show(generation: UInt64, items: [NvimMateCompletionItem],
              selectedIndex: Int?, anchorOffset: Int?)
    case select(generation: UInt64, selectedIndex: Int?)
    case hide(generation: UInt64)

    init?(arguments: [MPValue], limits: RPCResourceLimits) {
        guard arguments.count == 1, case .map = arguments[0],
              let type = arguments[0].mapValue(for: "type")?.stringValue,
              let generation = Self.generation(
                arguments[0].mapValue(for: "generation"))
        else { return nil }

        switch type {
        case "show":
            guard let values = arguments[0].mapValue(for: "items")?.arrayValue,
                  values.count <= limits.maximumCompletionItems
            else { return nil }

            var items: [NvimMateCompletionItem] = []
            items.reserveCapacity(values.count)
            for value in values {
                guard let item = Self.item(value, limits: limits) else {
                    return nil
                }
                items.append(item)
            }

            let selection = Self.selection(
                arguments[0].mapValue(for: "selected"))
            let anchorValue = arguments[0].mapValue(for: "anchor_offset")
            let anchor: (isValid: Bool, index: Int?) =
                anchorValue.map(Self.selection) ?? (true, nil)
            guard selection.isValid, anchor.isValid,
                  anchor.index.map({
                    $0 <= limits.maximumCompletionTextBytes
                  }) ?? true else { return nil }
            self = .show(generation: generation, items: items,
                         selectedIndex: selection.index,
                         anchorOffset: anchor.index)
        case "select":
            let selection = Self.selection(
                arguments[0].mapValue(for: "selected"))
            guard selection.isValid else { return nil }
            self = .select(generation: generation,
                           selectedIndex: selection.index)
        case "hide":
            self = .hide(generation: generation)
        default:
            return nil
        }
    }

    private static func generation(_ value: MPValue?) -> UInt64? {
        guard let signed = value?.integer?.signed, signed >= 0 else { return nil }
        return UInt64(signed)
    }

    private static func selection(_ value: MPValue?) ->
        (isValid: Bool, index: Int?) {
        guard let signed = value?.integer?.signed else { return (false, nil) }
        if signed == -1 { return (true, nil) }
        guard signed >= 0, let index = Int(exactly: signed) else {
            return (false, nil)
        }
        return (true, index)
    }

    private static func item(_ value: MPValue,
                             limits: RPCResourceLimits) -> NvimMateCompletionItem? {
        guard case .map = value,
              let label = boundedString(value, key: "label", limits: limits),
              let labelDetail = boundedString(
                value, key: "label_detail", limits: limits),
              let labelDescription = boundedString(
                value, key: "label_description", limits: limits),
              let kind = boundedString(value, key: "kind", limits: limits),
              let sourceID = boundedString(
                value, key: "source_id", limits: limits),
              let sourceName = boundedString(
                value, key: "source_name", limits: limits),
              let isDeprecated = value.mapValue(for: "deprecated")?.boolValue
        else { return nil }

        return NvimMateCompletionItem(
            label: label,
            labelDetail: labelDetail,
            labelDescription: labelDescription,
            kind: kind,
            sourceID: sourceID,
            sourceName: sourceName,
            isDeprecated: isDeprecated)
    }

    private static func boundedString(
        _ value: MPValue, key: MPValue, limits: RPCResourceLimits
    ) -> String? {
        guard let string = value.mapValue(for: key)?.stringValue,
              string.utf8.count <= limits.maximumCompletionTextBytes
        else { return nil }
        return string
    }
}

nonisolated struct NvimMateCompletionModel: Sendable {
    private(set) var state = NvimMateCompletionState.hidden

    mutating func apply(_ event: NvimMateCompletionEvent) ->
        NvimMateCompletionState? {
        switch event {
        case .show(let generation, let items, let selectedIndex,
                   let anchorOffset):
            guard generation > state.generation else { return nil }
            let selection = selectedIndex.flatMap { items.indices.contains($0) ? $0 : nil }
            state = NvimMateCompletionState(
                generation: generation,
                items: items,
                selectedIndex: selection,
                anchorOffset: anchorOffset,
                isVisible: !items.isEmpty)
        case .select(let generation, let selectedIndex):
            guard generation == state.generation, state.isVisible else { return nil }
            if let selectedIndex, !state.items.indices.contains(selectedIndex) {
                return nil
            }
            guard selectedIndex != state.selectedIndex else { return nil }
            state.selectedIndex = selectedIndex
        case .hide(let generation):
            guard generation > state.generation else { return nil }
            state = NvimMateCompletionState(
                generation: generation,
                items: [], selectedIndex: nil, anchorOffset: nil,
                isVisible: false)
        }
        return state
    }

    mutating func invalidate() -> NvimMateCompletionState? {
        guard state.isVisible else { return nil }
        state.items = []
        state.selectedIndex = nil
        state.anchorOffset = nil
        state.isVisible = false
        return state
    }
}

nonisolated enum NvimMateCompletionAdapter {
    static let setupLua = #"""
        local bridge = rawget(_G, 'nvimmate_completion_bridge')
        if type(bridge) ~= 'table' or bridge.version ~= 1 then
          bridge = { version = 1, generation = 0, attached = false, pending = nil,
                     scheduled = false }
          _G.nvimmate_completion_bridge = bridge
        end

        local max_items = 200
        local max_text_bytes = 4096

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

        local function deprecated(item)
          if item.deprecated == true then return true end
          if type(item.tags) ~= 'table' then return false end
          for _, tag in ipairs(item.tags) do
            if tag == 1 then return true end
          end
          return false
        end

        local kinds = {}
        local function normalize(items, selected)
          local result = {}
          local count = math.min(#items, max_items)
          for index = 1, count do
            local item = items[index]
            local details = type(item.labelDetails) == 'table'
              and item.labelDetails or {}
            result[index] = {
              label = text(item.label),
              label_detail = text(details.detail),
              label_description = text(details.description),
              kind = text(item.kind_name or kinds[item.kind] or 'Unknown'),
              source_id = text(item.source_id),
              source_name = text(item.source_name),
              deprecated = deprecated(item),
            }
          end
          if type(selected) ~= 'number' or selected < 1 or selected > count then
            selected = -1
          else
            selected = selected - 1
          end
          return result, selected
        end

        local function flush()
          bridge.scheduled = false
          local event = bridge.pending
          bridge.pending = nil
          if not event then return end
          if event.type == 'show' then
            event.items, event.selected = normalize(event.items, event.selected)
          end
          vim.rpcnotify(0, 'nvimmate_completion', event)
        end

        local function queue(event)
          bridge.pending = event
          if bridge.scheduled then return end
          bridge.scheduled = true
          vim.schedule(flush)
        end

        local function anchor_offset(context)
          if type(context) ~= 'table' or type(context.bounds) ~= 'table'
            or type(context.line) ~= 'string'
            or type(context.cursor) ~= 'table'
            or type(context.cursor[2]) ~= 'number'
            or type(context.bounds.start_col) ~= 'number'
            or context.bounds.start_col < 1 then
            return -1
          end
          local prefix = context.line:sub(
            context.bounds.start_col, context.cursor[2])
          return math.min(vim.fn.strdisplaywidth(prefix), max_text_bytes)
        end

        local function show(items, selected, context)
          bridge.generation = bridge.generation + 1
          queue({ type = 'show', generation = bridge.generation,
                  items = items, selected = selected,
                  anchor_offset = anchor_offset(context) })
        end

        local function attach()
          if bridge.attached then return true end
          local ok, list = pcall(require, 'blink.cmp.completion.list')
          if not ok or type(list) ~= 'table'
            or type(list.show_emitter) ~= 'table'
            or type(list.select_emitter) ~= 'table'
            or type(list.hide_emitter) ~= 'table'
            or type(list.show_emitter.on) ~= 'function'
            or type(list.select_emitter.on) ~= 'function'
            or type(list.hide_emitter.on) ~= 'function' then
            return false
          end
          local types_ok, types = pcall(require, 'blink.cmp.types')
          if types_ok and type(types) == 'table'
            and type(types.CompletionItemKind) == 'table' then
            kinds = types.CompletionItemKind
          end

          bridge.attached = true
          bridge.list = list
          list.show_emitter:on(function(event)
            show(event.items, list.selected_item_idx, event.context)
          end)
          list.select_emitter:on(function(event)
            local selected = type(event.idx) == 'number' and event.idx - 1 or -1
            local pending = bridge.pending
            if pending and pending.type == 'show'
              and pending.generation == bridge.generation then
              pending.selected = event.idx
            elseif pending and pending.type == 'hide' then
              return
            else
              queue({ type = 'select', generation = bridge.generation,
                      selected = selected })
            end
          end)
          list.hide_emitter:on(function()
            bridge.generation = bridge.generation + 1
            queue({ type = 'hide', generation = bridge.generation })
          end)
          if type(list.items) == 'table' and #list.items > 0
            and list.context ~= nil then
            show(list.items, list.selected_item_idx, list.context)
          end
          return true
        end

        local was_attached = bridge.attached
        if not attach() then
          local group = vim.api.nvim_create_augroup(
            'NvimMateCompletion', { clear = true })
          vim.api.nvim_create_autocmd('User', {
            group = group,
            pattern = 'BlinkCmpShow',
            once = true,
            callback = function() attach() end,
          })
        elseif was_attached and bridge.list
          and type(bridge.list.items) == 'table'
          and #bridge.list.items > 0 and bridge.list.context ~= nil then
          show(bridge.list.items, bridge.list.selected_item_idx,
               bridge.list.context)
        end
        """#
}
