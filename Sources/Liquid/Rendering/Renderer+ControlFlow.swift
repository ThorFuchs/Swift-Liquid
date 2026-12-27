// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: internal runtime, standard dialect, invocation-owned state.
//
//  Renderer+ControlFlow.swift
//  LiquidRenderer
//
//

import Foundation

extension Renderer {
    // MARK: - Control Flow Rendering

    internal func renderIf(condition: LiquidExpression, then thenNodes: [ASTNode], elsif elsifBranches: [(LiquidExpression, [ASTNode], SourceSpan)], else elseNodes: [ASTNode]?) async throws -> String {
        if elsifBranches.isEmpty {
            let conditionValue = try await evaluateExpression(condition)
            if isTruthy(conditionValue) {
                let result = try await renderNodeListFast(thenNodes)
                if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(thenNodes),
                   (elseNodes == nil || RenderingContext.isStaticallyBlankBlock(elseNodes!)) {
                    return ""
                }
                return result
            }

            if let elseNodes = elseNodes {
                let result = try await renderNodeListFast(elseNodes)
                if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(elseNodes),
                   RenderingContext.isStaticallyBlankBlock(thenNodes) {
                    return ""
                }
                return result
            }

            return ""
        }

        let conditionValue = try await evaluateExpression(condition)
        if isTruthy(conditionValue) {
            let result = try await renderNodeListFast(thenNodes)
            if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(thenNodes),
               (elseNodes == nil || RenderingContext.isStaticallyBlankBlock(elseNodes!)),
               elsifBranches.allSatisfy({ RenderingContext.isStaticallyBlankBlock($0.1) }) {
                return ""
            }
            return result
        }

        // Check elsif branches
        for (elsifCondition, elsifNodes, _) in elsifBranches {
            let elsifValue = try await evaluateExpression(elsifCondition)
            if isTruthy(elsifValue) {
                let result = try await renderNodeListFast(elsifNodes)
                if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(elsifNodes),
                   RenderingContext.isStaticallyBlankBlock(thenNodes),
                   (elseNodes == nil || RenderingContext.isStaticallyBlankBlock(elseNodes!)),
                   elsifBranches.allSatisfy({ RenderingContext.isStaticallyBlankBlock($0.1) }) {
                    return ""
                }
                return result
            }
        }

        // Render else branch if present
        if let elseNodes = elseNodes {
            let result = try await renderNodeListFast(elseNodes)
            if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(elseNodes),
               RenderingContext.isStaticallyBlankBlock(thenNodes),
               elsifBranches.allSatisfy({ RenderingContext.isStaticallyBlankBlock($0.1) }) {
                return ""
            }
            return result
        }

        return ""
    }

    internal func renderUnless(condition: LiquidExpression, then thenNodes: [ASTNode], else elseNodes: [ASTNode]?) async throws -> String {
        let conditionValue = try await evaluateExpression(condition)

        if !isTruthy(conditionValue) {
            let result = try await renderNodeListFast(thenNodes)
            if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(thenNodes),
               (elseNodes == nil || RenderingContext.isStaticallyBlankBlock(elseNodes!)) {
                return ""
            }
            return result
        }

        if let elseNodes = elseNodes {
            let result = try await renderNodeListFast(elseNodes)
            if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(elseNodes),
               RenderingContext.isStaticallyBlankBlock(thenNodes) {
                return ""
            }
            return result
        }

        return ""
    }

    // MARK: - Forloop Object Builder

    @inline(__always)
    internal func buildForloopObject(
        index: Int, lastIndex: Int, itemCount: Int,
        name: String, parentForloop: RuntimeValue?
    ) -> RuntimeRecord {
        // Loop positions are native counts; the record exposes them as Liquid integers.
        // updateForloopObject rewrites these fields by position: keep the order.
        var forloop: RuntimeRecord = [
            "index": .integer((index + 1).liquidInteger),
            "index0": .integer(index.liquidInteger),
            "first": .bool(index == 0),
            "last": .bool(index == lastIndex),
            "length": .integer(itemCount.liquidInteger),
            "rindex": .integer((itemCount - index).liquidInteger),
            "rindex0": .integer((lastIndex - index).liquidInteger),
            "name": .string(name),
        ]
        if let parentForloop {
            forloop["parentloop"] = parentForloop
        }
        return forloop
    }

    /// Publishes the `forloop` record for one iteration. The first iteration
    /// builds it; later ones take the scope's reference back first, so the
    /// record is uniquely owned and its positions are updated in place instead
    /// of allocating a new dictionary. A record the template kept (for example
    /// through `assign`) still shares the old storage and is copied on write.
    internal func updateForloopObject(
        _ record: inout RuntimeRecord, index: Int, lastIndex: Int, itemCount: Int,
        name: String, parentForloop: RuntimeValue?
    ) {
        if record.isEmpty {
            record = buildForloopObject(index: index, lastIndex: lastIndex, itemCount: itemCount,
                                        name: name, parentForloop: parentForloop)
        } else {
            context.setVariable("forloop", value: .null)
            // Fields sit where buildForloopObject stored them; no key lookups.
            record.setValue(.integer((index + 1).liquidInteger), at: 0)
            record.setValue(.integer(index.liquidInteger), at: 1)
            record.setValue(.bool(index == 0), at: 2)
            record.setValue(.bool(index == lastIndex), at: 3)
            record.setValue(.integer((itemCount - index).liquidInteger), at: 5)
            record.setValue(.integer((lastIndex - index).liquidInteger), at: 6)
        }
        context.setVariable("forloop", value: .record(record))
    }

    @inline(__always)
    internal func captureParentForloop(needsForloopObject: Bool) -> RuntimeValue? {
        guard needsForloopObject else { return nil }
        if context.getVariable("__render_forloop__") != nil { return nil }
        return context.getVariable("forloop")
    }

    @inline(__always)
    internal func buildTablerowloopObject(
        index: Int, lastIndex: Int, itemCount: Int,
        colIndex: Int, columnCount: Int, rowIndex: Int
    ) -> RuntimeRecord {
        [
            "col": .integer((colIndex + 1).liquidInteger),
            "col0": .integer(colIndex.liquidInteger),
            "col_first": .bool(colIndex == 0),
            "col_last": .bool(colIndex == columnCount - 1),
            "first": .bool(index == 0),
            "last": .bool(index == lastIndex),
            "index": .integer((index + 1).liquidInteger),
            "index0": .integer(index.liquidInteger),
            "length": .integer(itemCount.liquidInteger),
            "rindex": .integer((itemCount - index).liquidInteger),
            "rindex0": .integer((lastIndex - index).liquidInteger),
            "row": .integer((rowIndex + 1).liquidInteger),
        ]
    }

    // MARK: - For Loop Rendering

    internal func renderFor(variable: InlineString, collection: LiquidExpression, body: [ASTNode], empty: [ASTNode]?, params: ForParams) async throws -> String {
        let (rawCollection, collectionOrigin) = try await evaluateLoopCollection(collection) // sync: let rawCollection = try evaluateExpression(collection)
        let collectionValue = boxedStringContextEnabled && rawCollection.isHostString ? .null : systemPrimary(rawCollection)
        let forloopName = "\(variable.string)-\(expressionToPath(collection))"

        // Build collection key for offset:continue tracking
        // Include variable name so different loop vars have separate counters
        let collectionKey = "__for_continue_\(variable.string)_\(String(describing: collection))"

        // Convert collection to array (full, unsliced)
        var fullItems: [RuntimeValue] = []
        if hostSequenceContextEnabled, let sequence = collectionValue.hostSequenceValue {
            fullItems = sequence.values
        } else if let range = collectionValue.rangeValue {
            fullItems = range.values
        } else if let array = collectionValue.arrayValue {
            fullItems = array
        } else if let pairs = orderedDictPairs(collectionValue) {
            fullItems = pairs.map { .array([.string($0.key), $0.value]) }
        } else if let str = collectionValue.stringValue {
            // Shopify Liquid: non-empty strings iterate as a single item
            fullItems = str.isEmpty ? [] : [.string(str)]
        } else {
            // Not iterable - treat as empty collection
            fullItems = []
        }

        // Determine offset
        var offset = 0
        if params.offsetContinue {
            offset = context.getCounter(collectionKey)?.clampedCount ?? 0
        } else if let paramOffset = params.offset {
            offset = paramOffset
        } else if let offsetExpr = params.offsetExpression {
            // Runtime evaluation of offset expression (e.g., limit: my_var)
            let offsetValue = systemPrimary(try await evaluateExpression(offsetExpr))
            if let intVal = offsetValue.int64Value { offset = intVal.clampedCount }
            else if let dblVal = offsetValue.doubleValue { offset = try checkedInteger(dblVal).clampedCount }
            else if let strVal = offsetValue.stringValue, let intVal = Int64(strVal) { offset = intVal.clampedCount }
            else if !(offsetValue.isNull) {
                throw RenderError.custom("invalid integer")
            }
        }

        // Apply offset
        var items = offset > 0 ? Array(fullItems.dropFirst(offset)) : fullItems

        // Determine limit (static or from expression)
        var resolvedLimit = params.limit
        if resolvedLimit == nil, let limitExpr = params.limitExpression {
            let limitValue = systemPrimary(try await evaluateExpression(limitExpr))
            if let intVal = limitValue.int64Value { resolvedLimit = intVal.clampedCount }
            else if let dblVal = limitValue.doubleValue { resolvedLimit = try checkedInteger(dblVal).clampedCount }
            else if let strVal = limitValue.stringValue, let intVal = Int64(strVal) { resolvedLimit = intVal.clampedCount }
            else if !(limitValue.isNull) {
                throw RenderError.custom("invalid integer")
            }
        }

        // Apply limit
        if let limit = resolvedLimit {
            let count = limit <= 0 ? 0 : max(0, limit + min(offset, 0))
            items = Array(items.prefix(count))
        }

        // Store the continue offset for future loops (offset + items actually iterated)
        context.setCounter(collectionKey, value: (offset + items.count).liquidInteger)

        // Apply reversed
        if params.reversed {
            items = items.reversed()
        }
        origins?.beginLoop(collection, origin: collectionOrigin, value: collectionValue, offset: offset, count: items.count, reversed: params.reversed, in: self) // sync:
        defer { origins?.endLoop() } // sync:

        // Check if collection is empty and render empty clause if present
        if items.isEmpty {
            if let emptyNodes = empty {
                context.pushScope()
                let emptyOutput = try await renderNodeListFast(
                    emptyNodes,
                    staticCapacityHint: estimatedStaticCapacity(for: emptyNodes)
                )
                context.popScope()
                return emptyOutput
            } else {
                return ""
            }
        }

        try enterLiquidScope()
        defer { liquidLocalScopeDepth -= 1 }
        let itemCount = items.count
        let lastIndex = itemCount - 1
        let itemCountInt = itemCount

        if !observing, let staticBodySegment = params.staticBodySegment {
            let segment = staticBodySegment.string
            guard !segment.isEmpty else {
                return ""
            }

            var output = String()
            output.reserveCapacity(try budget.capacity(staticBodySegment.utf8Count, count: items.count))

            for _ in items {
                try budget.iterate()
                try budget.output(output)
                output.append(segment)
            }

            return output
        }

        if !recoveryEnabled, !observing, let renderPlan = params.renderPlan {
            var output = String()
            let staticPlanCapacity = renderPlan.staticUTF8Count
            if staticPlanCapacity > 0 {
                output.reserveCapacity(try budget.capacity(staticPlanCapacity, count: items.count))
            }

            let needsForloopObject = params.bodyUsesLoopObject ?? bodyNeedsImplicitLoopObject(named: "forloop", nodes: body)
            let variableName = variable.string
            let locations = locateFailures ? outputLocations(in: body) : nil

            // Capture parent forloop before pushing scope (for nested loop parentloop access)
            // Don't use render-for's forloop as parentloop (Shopify: render is isolated)
            let parentForloop = captureParentForloop(needsForloopObject: needsForloopObject)

            context.pushScope()
            context.enterLoop()
            defer {
                context.popScope()
                context.leaveLoop()
            }

            var forloopRecord: RuntimeRecord = [:]
            forLoop: for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
                try budget.checkpoint()
                context.setVariable(variableName, value: item)

                if needsForloopObject {
                    updateForloopObject(&forloopRecord, index: index, lastIndex: lastIndex, itemCount: itemCountInt,
                                        name: forloopName, parentForloop: parentForloop)
                }

                do {
                    try await appendLoopBodyRenderPlanFast(renderPlan, locations: locations, to: &output)
                } catch let signal as LoopControlSignal {
                    output += signal.partialOutput
                    switch signal {
                    case .continueLoop, .continueLoopWithOutput:
                        continue forLoop
                    case .breakLoop, .breakLoopWithOutput:
                        break forLoop
                    }
                }
            }

            return output
        }

        // Render loop
        var output = ""
        let bodyStaticCapacity = estimatedStaticCapacity(for: body)
        if bodyStaticCapacity > 0 {
            output.reserveCapacity(try budget.capacity(bodyStaticCapacity, count: itemCount))
        }
        let needsForloopObject = params.bodyUsesLoopObject ?? bodyNeedsImplicitLoopObject(named: "forloop", nodes: body)
        let variableName = variable.string

        // Capture parent forloop before pushing scope (for nested loop parentloop access)
        // Don't use render-for's forloop as parentloop (Shopify: render is isolated)
        let parentForloop = captureParentForloop(needsForloopObject: needsForloopObject)

        context.pushScope()
        context.enterLoop()
        defer {
            context.popScope()
            context.leaveLoop()
        }

        var forloopRecord: RuntimeRecord = [:]
        forLoop: for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
            try budget.checkpoint()
            origins?.stageLoopItem(index, in: context) // sync:
            context.setVariable(variableName, value: item)

            if needsForloopObject {
                updateForloopObject(&forloopRecord, index: index, lastIndex: lastIndex, itemCount: itemCountInt,
                                    name: forloopName, parentForloop: parentForloop)
            }

            // Render body
            do {
                try await appendRenderedSimpleNodeListFast(body, to: &output)
            } catch let signal as LoopControlSignal {
                output += signal.partialOutput
                switch signal {
                case .continueLoop, .continueLoopWithOutput:
                    continue forLoop
                case .breakLoop, .breakLoopWithOutput:
                    break forLoop
                }
            }
        }

        // Blank suppression for for loops
        if output.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(body) {
            return ""
        }

        return output
    }

    internal func renderTableRow(variable: InlineString, collection: LiquidExpression, body: [ASTNode], params: TableRowParams) async throws -> String {
        let (rawCollection, collectionOrigin) = try await evaluateLoopCollection(collection) // sync: let rawCollection = try evaluateExpression(collection)
        let collectionValue = boxedStringContextEnabled && rawCollection.isHostString ? .null : systemPrimary(rawCollection)
        if collectionValue.isNull || (collectionValue.boolValue) == false { return "" }

        func tableInteger(_ expression: LiquidExpression) async throws -> Int {
            let value = systemPrimary(try await evaluateExpression(expression))
            if value.isNull { return 0 }
            if value.isBool { throw RenderError.custom("invalid integer") }
            if let string = value.stringValue {
                // Ruby String#to_i consumes an optional sign and decimal prefix.
                let bytes = Array(string.utf8)
                var index = 0
                while index < bytes.count && (bytes[index] == 32 || (9...13).contains(bytes[index])) { index += 1 }
                let start = index
                if index < bytes.count && (bytes[index] == 43 || bytes[index] == 45) { index += 1 }
                let firstDigit = index
                while index < bytes.count && (48...57).contains(bytes[index]) {
                    if index & 1023 == 0 { try Task.checkCancellation() }
                    index += 1
                }
                guard index > firstDigit else { return 0 }
                guard let number = Int64(String(decoding: bytes[start..<index], as: UTF8.self)) else {
                    throw LiquidError.invalidValue("Table row integer is outside the supported range")
                }
                return number.clampedCount
            }
            if let number = integerValue(value) { return number.clampedCount }
            throw RenderError.custom("invalid integer")
        }
        let offset: Int? = if let expression = params.offset { try await tableInteger(expression) } else { nil }
        let limit: Int? = if let expression = params.limit { try await tableInteger(expression) } else { nil }

        // Convert collection to array
        var items: [RuntimeValue] = []
        if hostSequenceContextEnabled, let sequence = collectionValue.hostSequenceValue {
            items = sequence.values
        } else if let range = collectionValue.rangeValue {
            items = range.values
        } else if let array = collectionValue.arrayValue {
            items = array
        } else if let pairs = orderedDictPairs(collectionValue) {
            items = pairs.map { .array([.string($0.key), $0.value]) }
        } else if let str = collectionValue.stringValue {
            // Shopify Liquid: non-empty strings iterate as a single item
            items = str.isEmpty ? [] : [.string(str)]
        } else { items = [] }

        // Apply offset
        if !(collectionValue.isString), let offset, offset > 0 {
            items = Array(items.dropFirst(offset))
        }

        // Apply limit
        if !(collectionValue.isString), let limit {
            items = Array(items.prefix(max(0, limit)))
        }
        let declaredColumns: Int? = if let expression = params.cols { try await tableInteger(expression) } else { nil }
        guard !items.isEmpty else { return "<tr class=\"row1\">\n</tr>\n" }
        try enterLiquidScope()
        defer { liquidLocalScopeDepth -= 1 }

        // Get column count (default to items.count if not specified)
        let requestedColumns = declaredColumns ?? items.count
        let columnCount = requestedColumns > 0 ? requestedColumns : Int.max
        let itemCount = items.count
        let lastIndex = itemCount - 1

        if !observing, let staticBodySegment = params.staticBodySegment {
            let segment = staticBodySegment.string
            var output = String()
            output.reserveCapacity(try budget.capacity((staticBodySegment.utf8Count + 32), count: itemCount))

            for index in items.indices {
                let rowIndex = index / columnCount
                let colIndex = index % columnCount

                if colIndex == 0 {
                    output.append("<tr class=\"row\(rowIndex + 1)\">"  + (rowIndex == 0 ? "\n" : ""))
                }

                output.append("<td class=\"col\(colIndex + 1)\">")
                output.append(segment)
                output.append("</td>")

                if colIndex == columnCount - 1 || index == lastIndex {
                    output.append("</tr>\n")
                }
            }

            return output
        }

        if !recoveryEnabled, !observing, let renderPlan = params.renderPlan {
            var output = String()
            output.reserveCapacity(try budget.capacity((renderPlan.staticUTF8Count + 32), count: itemCount))

            let needsTableRowLoopObject = params.bodyUsesLoopObject ?? bodyNeedsImplicitLoopObject(named: "tablerowloop", nodes: body)
            let itemCountInt = itemCount
            let variableName = variable.string
            let locations = locateFailures ? outputLocations(in: body) : nil

            context.pushScope()
            context.enterLoop()
            defer {
                context.popScope()
                context.leaveLoop()
            }

            for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
                let rowIndex = index / columnCount
                let colIndex = index % columnCount

                if colIndex == 0 {
                    output.append("<tr class=\"row\(rowIndex + 1)\">"  + (rowIndex == 0 ? "\n" : ""))
                }

                context.setVariable(variableName, value: item)

                if needsTableRowLoopObject {
                    let tablerowloop = buildTablerowloopObject(
                        index: index, lastIndex: lastIndex, itemCount: itemCountInt,
                        colIndex: colIndex, columnCount: columnCount, rowIndex: rowIndex
                    )
                    context.setVariable("tablerowloop", value: .record(tablerowloop))
                }

                output.append("<td class=\"col\(colIndex + 1)\">")
                do {
                    try await appendLoopBodyRenderPlanFast(renderPlan, locations: locations, to: &output)
                } catch let signal as LoopControlSignal {
                    output += signal.partialOutput
                    output.append("</td>")

                    switch signal {
                    case .continueLoop, .continueLoopWithOutput:
                        if colIndex == columnCount - 1 || index == lastIndex {
                            output.append("</tr>\n")
                        }
                        continue
                    case .breakLoop, .breakLoopWithOutput:
                        output.append("</tr>\n")
                        return output
                    }
                }
                output.append("</td>")

                if colIndex == columnCount - 1 || index == lastIndex {
                    output.append("</tr>\n")
                }
            }

            return output
        }

        let itemCountInt = itemCount

        var output = ""
        let bodyStaticCapacity = estimatedStaticCapacity(for: body)
        if bodyStaticCapacity > 0 {
            output.reserveCapacity(try budget.capacity((bodyStaticCapacity + 32), count: itemCount))
        }
        let needsTableRowLoopObject = params.bodyUsesLoopObject ?? bodyNeedsImplicitLoopObject(named: "tablerowloop", nodes: body)
        let variableName = variable.string
        context.pushScope()
        context.enterLoop()
        defer {
            context.popScope()
            context.leaveLoop()
        }

        origins?.beginLoop(collection, origin: collectionOrigin, value: collectionValue, // sync:
                           offset: collectionValue.isString ? 0 : (offset ?? 0), count: items.count, reversed: false, in: self) // sync:
        defer { origins?.endLoop() } // sync:
        // Generate table rows
        for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
            let rowIndex = index / columnCount
            let colIndex = index % columnCount

            // Start new row
            if colIndex == 0 {
                let rowOpen = "<tr class=\"row\(rowIndex + 1)\">"  + (rowIndex == 0 ? "\n" : "")
                output.append(rowOpen)
                origins?.emitMarkup(rowOpen.utf8.count, span: params.span, in: self) // sync:
            }

            // Set loop variable
            origins?.stageLoopItem(index, in: context) // sync:
            context.setVariable(variableName, value: item)

            // Set tablerowloop object
            if needsTableRowLoopObject {
                let tablerowloop = buildTablerowloopObject(
                    index: index, lastIndex: lastIndex, itemCount: itemCountInt,
                    colIndex: colIndex, columnCount: columnCount, rowIndex: rowIndex
                )
                context.setVariable("tablerowloop", value: .record(tablerowloop))
            }

            // Render cell content
            let cellClass = "col\(colIndex + 1)"
            let cellOpen = "<td class=\"\(cellClass)\">"
            output.append(cellOpen)
            origins?.emitMarkup(cellOpen.utf8.count, span: params.span, in: self) // sync:
            do {
                try await appendRenderedSimpleNodeListFast(body, to: &output)
            } catch let signal as LoopControlSignal {
                output += signal.partialOutput
                output.append("</td>")
                origins?.emitMarkup(5, span: params.span, in: self) // sync:

                switch signal {
                case .continueLoop, .continueLoopWithOutput:
                    if colIndex == columnCount - 1 || index == lastIndex {
                        output.append("</tr>\n")
                        origins?.emitMarkup(6, span: params.span, in: self) // sync:
                    }
                    continue
                case .breakLoop, .breakLoopWithOutput:
                    output.append("</tr>\n")
                    origins?.emitMarkup(6, span: params.span, in: self) // sync:
                    return output
                }
            }
            output.append("</td>")
            origins?.emitMarkup(5, span: params.span, in: self) // sync:

            // End row
            if colIndex == columnCount - 1 || index == lastIndex {
                output.append("</tr>\n")
                origins?.emitMarkup(6, span: params.span, in: self) // sync:
            }
        }

        return output
    }

    internal func renderCapture(variable: InlineString, body: [ASTNode]) async throws -> String {
        let captureMark = origins?.mark // sync:
        partBarrier += 1
        defer { partBarrier -= 1 }
        let capturedOutput = try await renderNodeListFast(body)
        origins?.endCapture(from: captureMark, byteCount: capturedOutput.utf8.count, in: context) // sync:
        context.setRootVariable(variable.string, value: .string(capturedOutput))
        return "" // Capture produces no output
    }

    internal func renderIncrement(name: InlineString) async throws -> String {
        // Increment/decrement use a separate counter namespace (Shopify behavior)
        // They do NOT interfere with assigned variables
        let currentValue = context.getCounter(name.string) ?? 0
        context.setCounter(name.string, value: currentValue + 1)
        return String(currentValue) // Return current value before increment
    }

    internal func renderDecrement(name: InlineString) async throws -> String {
        // Increment/decrement use a separate counter namespace (Shopify behavior)
        let currentValue = context.getCounter(name.string) ?? 0
        let newValue = currentValue - 1
        context.setCounter(name.string, value: newValue)
        return String(newValue) // Return decremented value
    }



    internal func renderCycle(group: LiquidExpression?, items: [LiquidExpression], site: CycleSiteIdentity) async throws -> String {
        guard !items.isEmpty else { return "" }

        // Pinned Ruby duplicates top-level VariableLookup values before deriving
        // an unnamed key. Each parsed variable-cycle site therefore owns a counter.
        // Literal and named cycles keep their existing grouping semantics.
        let usesSiteCounter = group == nil && items.contains { item in
            switch item {
            case .variable, .access: return true
            default: return false
            }
        }
        let cycleKey: String
        if let group {
            let groupValue = try await evaluateExpression(group)
            cycleKey = stringify(groupValue)
        } else {
            // No group name: use items as the key (Shopify behavior: different items = different cycle)
            cycleKey = items.map { String(describing: $0) }.joined(separator: ",")
        }

        let counterKey = "__cycle_\(cycleKey)"
        let currentIndex = usesSiteCounter
            ? context.getCycleCounter(site) ?? 0
            : context.getCounter(counterKey)?.clampedCount ?? 0

        // Ruby Liquid behavior: use counter as direct index into CURRENT items array
        // If out of bounds → output nothing. Reset to 0 when counter >= items.count.
        let result: String
        if currentIndex < items.count {
            let value = try await evaluateExpression(items[currentIndex])
            result = stringify(value)
            origins?.emitValue(result.utf8.count, source: site.span, origin: pureOrigin(items[currentIndex]), in: self) // sync:
        } else {
            result = ""  // Out of bounds → no output
        }

        // Advance counter, reset to 0 when it reaches current items count
        var nextIndex = currentIndex + 1
        if nextIndex >= items.count {
            nextIndex = 0
        }
        if usesSiteCounter {
            context.setCycleCounter(site, value: nextIndex)
        } else {
            context.setCounter(counterKey, value: nextIndex.liquidInteger)
        }

        return result
    }

    internal func renderInclude(template: InlineString, with withVars: PartialBindings?, as asVar: InlineString?, isRender: Bool = false, allowContextFallback: Bool = true, presetBindings: RuntimeVariables? = nil) async throws -> String {
        guard let templateLoader else {
            throw RenderError.includeError(
                template.string,
                reason: "No TemplateLoader configured for include/render operations"
            )
        }

        let isExact: Bool
        if case .exact = templateLoader { isExact = true } else { isExact = false }
        let forExpression = withVars?.forExpression ?? (isExact ? withVars?["_for"] : nil)
        let hasForIteration = forExpression != nil
        let earlyBindings = isExact ? try await evaluateIncludeBindings(with: withVars, shopify: false, shareBindings: false, allowHostWithBinding: isRender) : nil

        var templateName = template.string

        var resolvedPath: String
        var ast: ASTNode

        switch templateLoader {
        case .exact(let prepared):
            // A nil selection is the only retry condition. Capacity, cancellation
            // and unexpected errors leave this branch without a fallback catch.
            let selected: PreparedExactTemplates.Selected
            if let literal = try prepared.select(templateName) {
                selected = literal
            } else if allowContextFallback, let variableName = context.getVariable(templateName).map({ systemPrimary($0) })?.stringValue {
                templateName = variableName
                guard let fallback = try prepared.select(templateName) else {
                    throw mapTemplateLoaderError(.templateNotFound(templateName), template: templateName)
                }
                selected = fallback
            } else {
                throw mapTemplateLoaderError(.templateNotFound(templateName), template: templateName)
            }
            resolvedPath = selected.storedName
            ast = selected.ast
        case .sources(let sources):
            do {
                resolvedPath = try sources.resolvedTemplatePath(for: templateName)
            } catch let error as TemplateLoaderError {
                throw mapTemplateLoaderError(error, template: templateName)
            }
            if let cached = parsedPartialSources[resolvedPath] {
                ast = cached
            } else {
                try Task.checkCancellation()
                guard let index = sources.sources.index(forKey: resolvedPath) else {
                    throw mapTemplateLoaderError(.templateNotFound(templateName), template: templateName)
                }
                // Swift Dictionary lookup can match canonically equivalent
                // spelling. Preserve the actual stored source key, not the
                // requested/resolved spelling, for compilation provenance.
                let selected = sources.sources[index]
                let parsed: LiquidTemplate
                do {
                    parsed = try LiquidTemplate(selected.value, syntaxMode: sources.syntaxMode,
                        extensionProfile: sources.extensionProfile, limits: sources.limits,
                        compilationSourceID: .partial(selected.key))
                } catch let error as LiquidError {
                    if reportMode, error.supportsCompilationSourceProjection {
                        throw ReportPartialSyntaxFailure(name: selected.key, error: error)
                    }
                    throw error
                }
                ast = parsed.ast
                parsedPartialSources[resolvedPath] = ast
            }
        case .legacy(let templateLoader):
            do {
                // Try literal template name first
                resolvedPath = try templateLoader.resolvedTemplatePath(
                    for: templateName,
                    relativeTo: currentTemplatePath
                )
                ast = try templateLoader.loadTemplateAST(
                    templateName,
                    relativeTo: currentTemplatePath
                )
            } catch {
                // If literal name fails, try resolving as a variable reference
                if allowContextFallback, let variableValue = context.getVariable(templateName).map({ systemPrimary($0) })?.stringValue {
                    templateName = variableValue
                    do {
                        resolvedPath = try templateLoader.resolvedTemplatePath(
                            for: templateName,
                            relativeTo: currentTemplatePath
                        )
                        ast = try templateLoader.loadTemplateAST(
                            templateName,
                            relativeTo: currentTemplatePath
                        )
                    } catch let innerError as TemplateLoaderError {
                        throw mapTemplateLoaderError(innerError, template: templateName)
                    } catch {
                        throw RenderError.includeError(templateName, reason: error.localizedDescription)
                    }
                } else if let loadError = error as? TemplateLoaderError {
                    throw mapTemplateLoaderError(loadError, template: templateName)
                } else {
                    throw RenderError.includeError(templateName, reason: error.localizedDescription)
                }
            }
        }

        let bindings: (variables: RuntimeVariables, withValue: RuntimeValue?, forValue: RuntimeValue?)
        if let presetBindings { bindings = (presetBindings, nil, nil) }
        else if let earlyBindings { bindings = earlyBindings }
        else { bindings = try await evaluateIncludeBindings(with: withVars, shopify: true, shareBindings: !isRender, allowHostWithBinding: isRender) }

        let diagnosticName: String
        switch templateLoader {
        case .exact: diagnosticName = resolvedPath
        case .legacy, .sources: diagnosticName = templateName
        }
        var evaluatedVariables = bindings.variables
        if let value = bindings.withValue {
            let alias = asVar?.string ?? defaultTemplateAlias(for: templateName)
            evaluatedVariables[alias] = value
            origins?.stageWithAlias(alias) // sync:
        }

        // Handle {% render "template" for collection %} — iterate and render for each item
        if isRender, hasForIteration, let forExpr = forExpression {
            let suppliedCollection: RuntimeValue
            if let value = bindings.forValue { suppliedCollection = value }
            else { suppliedCollection = try await evaluateExpression(forExpr) }
            let collection = systemPrimary(suppliedCollection)
            let alias = asVar?.string ?? defaultTemplateAlias(for: template.string)
            let items: [RuntimeValue]?
            if let array = collection.arrayValue { items = array }
            else if let range = collection.rangeValue { items = range.values }
            else if let pairs = orderedDictPairs(collection) { items = pairs.map { .array([.string($0.key), $0.value]) } }
            else { items = nil }
            guard let items else {
                // Ruby renders once for non-enumerable values. A nil value
                // does not overwrite an explicit argument with the same name.
                var itemVars = evaluatedVariables
                if !(collection.isNull) { itemVars[alias] = suppliedCollection }
                let savedLiquidScope = try enterLiquidIsolatedScope()
                isolatedRenderDepth += 1
                defer { isolatedRenderDepth -= 1; (liquidBaseScopeDepth, liquidLocalScopeDepth) = savedLiquidScope }
                let savedState = context.saveState()
                origins?.stagePartialItem(alias, expression: forExpr, collection: collection, index: nil, in: self) // sync:
                context.isolateScope(with: itemVars)
                templatePathStack.append(resolvedPath)
                diagnosticTemplateNameStack.append(diagnosticName)
                origins?.reads?.partial(diagnosticName) // sync:
                defer {
                    _ = diagnosticTemplateNameStack.popLast()
                    _ = templatePathStack.popLast()
                    context.restoreState(savedState)
                }
                let preparedAST = try await prepareASTForRendering(ast)
                do {
                    return try await withAuthoringScope(for: preparedAST, templatePath: resolvedPath) {
                        try await renderNode(preparedAST)
                    }
                } catch let signal as LoopControlSignal {
                    return signal.partialOutput
                }
            }
            let itemCount = items.count
            let lastIndex = itemCount - 1
            let forloopName = "\(alias)-\(template.string)"
            var output = ""
            output.reserveCapacity(items.count * 64)
            for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
                var itemVars = evaluatedVariables
                itemVars[alias] = item
                let forloop = buildForloopObject(
                    index: index, lastIndex: lastIndex, itemCount: itemCount,
                    name: forloopName, parentForloop: nil
                )
                // Use saveState/isolateScope/restoreState for render isolation
                // Set forloop in isolated scope. Mark it as render-forloop so nested loops
                // don't use it as parentloop.
                itemVars["forloop"] = .record(forloop)
                itemVars["__render_forloop__"] = true  // Flag for parentloop suppression
                let savedLiquidScope = try enterLiquidIsolatedScope()
                isolatedRenderDepth += 1
                defer { isolatedRenderDepth -= 1; (liquidBaseScopeDepth, liquidLocalScopeDepth) = savedLiquidScope }
                let savedState = context.saveState()
                origins?.stagePartialItem(alias, expression: forExpr, collection: collection, index: index, in: self) // sync:
                context.isolateScope(with: itemVars)
                templatePathStack.append(resolvedPath)
                diagnosticTemplateNameStack.append(diagnosticName)
                origins?.reads?.partial(diagnosticName) // sync:
                defer {
                    _ = diagnosticTemplateNameStack.popLast()
                    _ = templatePathStack.popLast()
                    context.restoreState(savedState)
                }
                let preparedAST = try await prepareASTForRendering(ast)
                do {
                    output += try await withAuthoringScope(for: preparedAST, templatePath: resolvedPath) {
                        try await renderNode(preparedAST)
                    }
                } catch let signal as LoopControlSignal {
                    output += signal.partialOutput
                }
            }
            return output
        }

        // Handle {% include "template" for collection %} (non-render mode)
        if !isRender, hasForIteration, let forExpr = forExpression {
            try enterLiquidScope()
            defer { liquidLocalScopeDepth -= 1 }
            let suppliedCollection: RuntimeValue
            if let value = bindings.forValue { suppliedCollection = value }
            else { suppliedCollection = try await evaluateExpression(forExpr) }
            let collection = systemPrimary(suppliedCollection)
            let array = collection.arrayValue
            let items = array ?? [suppliedCollection]
            origins?.stageBindingsScope(in: context) // sync:
            if !evaluatedVariables.isEmpty {
                context.pushScope(evaluatedVariables)
            }
            defer { if !evaluatedVariables.isEmpty { context.popScope() } }
            let alias = asVar?.string ?? defaultTemplateAlias(for: templateName)
            var output = ""
            output.reserveCapacity(items.count * 64)
            for item in items {
                if array != nil { try budget.iterate() }
                try budget.output(output)
                let snapshots = context.snapshotVariables(named: [alias])
                origins?.stageIncludeItem(expression: forExpr, collection: collection, isArray: array != nil, in: self) // sync:
                context.setVariable(alias, value: item)
                templatePathStack.append(resolvedPath)
                diagnosticTemplateNameStack.append(diagnosticName)
                origins?.reads?.partial(diagnosticName) // sync:
                defer {
                    _ = diagnosticTemplateNameStack.popLast()
                    _ = templatePathStack.popLast()
                    context.restoreVariables(snapshots)
                }
                let preparedAST = try await prepareASTForRendering(ast)
                do {
                    output += try await withAuthoringScope(for: preparedAST, templatePath: resolvedPath) {
                        try await renderNode(preparedAST)
                    }
                } catch let signal as LoopControlSignal {
                    throw signal.carrying(output + signal.partialOutput)
                }
            }
            return output
        }

        if isRender {
            let savedLiquidScope = try enterLiquidIsolatedScope()
            isolatedRenderDepth += 1
            defer { isolatedRenderDepth -= 1; (liquidBaseScopeDepth, liquidLocalScopeDepth) = savedLiquidScope }
            let savedState = context.saveState()
            origins?.stageBindingsScope(in: context) // sync:
            context.isolateScope(with: evaluatedVariables)
            templatePathStack.append(resolvedPath)
            diagnosticTemplateNameStack.append(diagnosticName)
            origins?.reads?.partial(diagnosticName) // sync:
            defer {
                _ = diagnosticTemplateNameStack.popLast()
                _ = templatePathStack.popLast()
                context.restoreState(savedState)
            }
            let preparedAST = try await prepareASTForRendering(ast)
            do {
                return try await withAuthoringScope(for: preparedAST, templatePath: resolvedPath) {
                    try await renderNode(preparedAST)
                }
            } catch let signal as LoopControlSignal {
                return signal.partialOutput
            }
        } else {
            try enterLiquidScope()
            defer { liquidLocalScopeDepth -= 1 }
            // Push keyword args in a scope so they're protected from assigns
            // (assigns use setRootVariable which writes to root, keyword args shadow them)
            origins?.stageBindingsScope(in: context) // sync:
            if !evaluatedVariables.isEmpty {
                context.pushScope(evaluatedVariables)
            }

            templatePathStack.append(resolvedPath)
            diagnosticTemplateNameStack.append(diagnosticName)
            origins?.reads?.partial(diagnosticName) // sync:
            defer {
                _ = diagnosticTemplateNameStack.popLast()
                _ = templatePathStack.popLast()
                if !evaluatedVariables.isEmpty {
                    context.popScope()
                }
            }

            let preparedAST = try await prepareASTForRendering(ast)
            // Set up authoring scope manually (instead of withAuthoringScope closure)

            // Render node-by-node so break inside include preserves partial output
            var includeOutput = ""
            do {
                switch preparedAST {
                case .template(let nodes):
                    try await appendRenderedSimpleNodeListFast(nodes, to: &includeOutput)
                default:
                    includeOutput = try await renderNode(preparedAST)
                }
            } catch let signal as LoopControlSignal {
                // Re-throw with COMBINED partial output (our output + nested include's output)
                throw signal.carrying(includeOutput + signal.partialOutput)
            }

            return includeOutput
        }
    }

    internal func evaluateIncludeBindings(
        with withVars: PartialBindings?, shopify: Bool, shareBindings: Bool, allowHostWithBinding: Bool
    ) async throws -> (variables: RuntimeVariables, withValue: RuntimeValue?, forValue: RuntimeValue?) {
        guard let withVars else {
            return ([:], nil, nil)
        }

        var evaluatedVariables: RuntimeVariables = [:]
        evaluatedVariables.reserveCapacity(withVars.count)

        if shopify {
            let withValue: RuntimeValue? = if let expression = withVars.withExpression { try await evaluatePartialWithBinding(expression, allowHost: allowHostWithBinding) } else { nil }
            let forValue: RuntimeValue? = if let expression = withVars.forExpression { try await evaluateExpression(expression) } else { nil }
            origins?.beginBindings(with: withVars.withExpression, for: withVars.forExpression, in: self) // sync:
            if shareBindings { context.pushScope() }
            defer { if shareBindings { context.popScope() } }
            for key in withVars.order {
                guard let expression = withVars[key] else { continue }
                let value = try await evaluateExpression(expression)
                evaluatedVariables[key] = value
                origins?.stageBinding(key, expression, share: shareBindings, in: self) // sync:
                if shareBindings { context.setVariable(key, value: value) }
            }
            return (evaluatedVariables, withValue, forValue)
        }

        // Exact registries bind arguments before loading; origins and read sets
        // follow the arguments as on the other routes.
        origins?.beginBindings(with: withVars.withExpression ?? withVars["_with"], for: nil, in: self) // sync:
        for (key, expression) in withVars.storage {
            if key != "_with" && key != "_for" {
                evaluatedVariables[key] = try await evaluateExpression(expression)
                origins?.stageBinding(key, expression, share: false, in: self) // sync:
            }
        }

        let withValue: RuntimeValue?
        if let withExpression = withVars.withExpression ?? withVars["_with"] { withValue = try await evaluatePartialWithBinding(withExpression, allowHost: allowHostWithBinding) }
        else { withValue = nil }
        return (evaluatedVariables, withValue, nil)
    }

    private func evaluatePartialWithBinding(_ expression: LiquidExpression, allowHost: Bool) async throws -> RuntimeValue {
        if allowHost, case .variable(let name) = expression,
           let host = context.getVariable(name.string)?.hostObjectValue, host.permitsPartialWithBinding {
            try budget.step()
            return .hostObject(host)
        }
        return try await evaluateExpression(expression)
    }

    internal func defaultTemplateAlias(for templatePath: String) -> String {
        let candidate = URL(fileURLWithPath: templatePath)
            .deletingPathExtension()
            .lastPathComponent
        return candidate.isEmpty ? "item" : candidate
    }















    internal func renderCase(value: LiquidExpression, branches: [CaseBranch]) async throws -> String {
        var output = ""
        var anyPrecedingWhenMatched = false

        // Ruby evaluates every when, including duplicate matches. An else tests
        // only preceding matches; it does not prevent a later when from rendering.
        for branch in branches {
            switch branch {
            case .otherwise(let nodes):
                if !anyPrecedingWhenMatched { output += try await renderNodeListFast(nodes) }
            case .when(let expression, let nodes, _):
                // Ruby Condition evaluates left then right for each comparison;
                // earlier branch bodies may have changed either expression.
                let caseValue = try await evaluateExpression(value)
                let whenValue = try await evaluateExpression(expression)
                if try isEqual(caseValue, whenValue) {
                    anyPrecedingWhenMatched = true
                    output += try await renderNodeListFast(nodes)
                }
            }
        }
        if output.allSatisfy(\.isWhitespace),
           branches.allSatisfy({ RenderingContext.isStaticallyBlankBlock($0.body) }) {
            return ""
        }
        return output
    }










}

// MARK: - Generated synchronous variants
// Generated by Scripts/generate_sync_renderer.py from the async functions
// above. Do not edit by hand: change the async original and rerun the script.

extension Renderer {
    internal func renderIf(condition: LiquidExpression, then thenNodes: [ASTNode], elsif elsifBranches: [(LiquidExpression, [ASTNode], SourceSpan)], else elseNodes: [ASTNode]?) throws -> String {
        if elsifBranches.isEmpty {
            let conditionValue = try evaluateExpression(condition)
            if isTruthy(conditionValue) {
                let result = try renderNodeListFast(thenNodes)
                if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(thenNodes),
                   (elseNodes == nil || RenderingContext.isStaticallyBlankBlock(elseNodes!)) {
                    return ""
                }
                return result
            }

            if let elseNodes = elseNodes {
                let result = try renderNodeListFast(elseNodes)
                if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(elseNodes),
                   RenderingContext.isStaticallyBlankBlock(thenNodes) {
                    return ""
                }
                return result
            }

            return ""
        }

        let conditionValue = try evaluateExpression(condition)
        if isTruthy(conditionValue) {
            let result = try renderNodeListFast(thenNodes)
            if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(thenNodes),
               (elseNodes == nil || RenderingContext.isStaticallyBlankBlock(elseNodes!)),
               elsifBranches.allSatisfy({ RenderingContext.isStaticallyBlankBlock($0.1) }) {
                return ""
            }
            return result
        }

        // Check elsif branches
        for (elsifCondition, elsifNodes, _) in elsifBranches {
            let elsifValue = try evaluateExpression(elsifCondition)
            if isTruthy(elsifValue) {
                let result = try renderNodeListFast(elsifNodes)
                if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(elsifNodes),
                   RenderingContext.isStaticallyBlankBlock(thenNodes),
                   (elseNodes == nil || RenderingContext.isStaticallyBlankBlock(elseNodes!)),
                   elsifBranches.allSatisfy({ RenderingContext.isStaticallyBlankBlock($0.1) }) {
                    return ""
                }
                return result
            }
        }

        // Render else branch if present
        if let elseNodes = elseNodes {
            let result = try renderNodeListFast(elseNodes)
            if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(elseNodes),
               RenderingContext.isStaticallyBlankBlock(thenNodes),
               elsifBranches.allSatisfy({ RenderingContext.isStaticallyBlankBlock($0.1) }) {
                return ""
            }
            return result
        }

        return ""
    }

    internal func renderUnless(condition: LiquidExpression, then thenNodes: [ASTNode], else elseNodes: [ASTNode]?) throws -> String {
        let conditionValue = try evaluateExpression(condition)

        if !isTruthy(conditionValue) {
            let result = try renderNodeListFast(thenNodes)
            if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(thenNodes),
               (elseNodes == nil || RenderingContext.isStaticallyBlankBlock(elseNodes!)) {
                return ""
            }
            return result
        }

        if let elseNodes = elseNodes {
            let result = try renderNodeListFast(elseNodes)
            if result.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(elseNodes),
               RenderingContext.isStaticallyBlankBlock(thenNodes) {
                return ""
            }
            return result
        }

        return ""
    }

    internal func renderFor(variable: InlineString, collection: LiquidExpression, body: [ASTNode], empty: [ASTNode]?, params: ForParams) throws -> String {
        let rawCollection = try evaluateExpression(collection)
        let collectionValue = boxedStringContextEnabled && rawCollection.isHostString ? .null : systemPrimary(rawCollection)
        let forloopName = "\(variable.string)-\(expressionToPath(collection))"

        // Build collection key for offset:continue tracking
        // Include variable name so different loop vars have separate counters
        let collectionKey = "__for_continue_\(variable.string)_\(String(describing: collection))"

        // Convert collection to array (full, unsliced)
        var fullItems: [RuntimeValue] = []
        if hostSequenceContextEnabled, let sequence = collectionValue.hostSequenceValue {
            fullItems = sequence.values
        } else if let range = collectionValue.rangeValue {
            fullItems = range.values
        } else if let array = collectionValue.arrayValue {
            fullItems = array
        } else if let pairs = orderedDictPairs(collectionValue) {
            fullItems = pairs.map { .array([.string($0.key), $0.value]) }
        } else if let str = collectionValue.stringValue {
            // Shopify Liquid: non-empty strings iterate as a single item
            fullItems = str.isEmpty ? [] : [.string(str)]
        } else {
            // Not iterable - treat as empty collection
            fullItems = []
        }

        // Determine offset
        var offset = 0
        if params.offsetContinue {
            offset = context.getCounter(collectionKey)?.clampedCount ?? 0
        } else if let paramOffset = params.offset {
            offset = paramOffset
        } else if let offsetExpr = params.offsetExpression {
            // Runtime evaluation of offset expression (e.g., limit: my_var)
            let offsetValue = systemPrimary(try evaluateExpression(offsetExpr))
            if let intVal = offsetValue.int64Value { offset = intVal.clampedCount }
            else if let dblVal = offsetValue.doubleValue { offset = try checkedInteger(dblVal).clampedCount }
            else if let strVal = offsetValue.stringValue, let intVal = Int64(strVal) { offset = intVal.clampedCount }
            else if !(offsetValue.isNull) {
                throw RenderError.custom("invalid integer")
            }
        }

        // Apply offset
        var items = offset > 0 ? Array(fullItems.dropFirst(offset)) : fullItems

        // Determine limit (static or from expression)
        var resolvedLimit = params.limit
        if resolvedLimit == nil, let limitExpr = params.limitExpression {
            let limitValue = systemPrimary(try evaluateExpression(limitExpr))
            if let intVal = limitValue.int64Value { resolvedLimit = intVal.clampedCount }
            else if let dblVal = limitValue.doubleValue { resolvedLimit = try checkedInteger(dblVal).clampedCount }
            else if let strVal = limitValue.stringValue, let intVal = Int64(strVal) { resolvedLimit = intVal.clampedCount }
            else if !(limitValue.isNull) {
                throw RenderError.custom("invalid integer")
            }
        }

        // Apply limit
        if let limit = resolvedLimit {
            let count = limit <= 0 ? 0 : max(0, limit + min(offset, 0))
            items = Array(items.prefix(count))
        }

        // Store the continue offset for future loops (offset + items actually iterated)
        context.setCounter(collectionKey, value: (offset + items.count).liquidInteger)

        // Apply reversed
        if params.reversed {
            items = items.reversed()
        }

        // Check if collection is empty and render empty clause if present
        if items.isEmpty {
            if let emptyNodes = empty {
                context.pushScope()
                let emptyOutput = try renderNodeListFast(
                    emptyNodes,
                    staticCapacityHint: estimatedStaticCapacity(for: emptyNodes)
                )
                context.popScope()
                return emptyOutput
            } else {
                return ""
            }
        }

        try enterLiquidScope()
        defer { liquidLocalScopeDepth -= 1 }
        let itemCount = items.count
        let lastIndex = itemCount - 1
        let itemCountInt = itemCount

        if !observing, let staticBodySegment = params.staticBodySegment {
            let segment = staticBodySegment.string
            guard !segment.isEmpty else {
                return ""
            }

            var output = String()
            output.reserveCapacity(try budget.capacity(staticBodySegment.utf8Count, count: items.count))

            for _ in items {
                try budget.iterate()
                try budget.output(output)
                output.append(segment)
            }

            return output
        }

        if !recoveryEnabled, !observing, let renderPlan = params.renderPlan {
            var output = String()
            let staticPlanCapacity = renderPlan.staticUTF8Count
            if staticPlanCapacity > 0 {
                output.reserveCapacity(try budget.capacity(staticPlanCapacity, count: items.count))
            }

            let needsForloopObject = params.bodyUsesLoopObject ?? bodyNeedsImplicitLoopObject(named: "forloop", nodes: body)
            let variableName = variable.string
            let locations = locateFailures ? outputLocations(in: body) : nil

            // Capture parent forloop before pushing scope (for nested loop parentloop access)
            // Don't use render-for's forloop as parentloop (Shopify: render is isolated)
            let parentForloop = captureParentForloop(needsForloopObject: needsForloopObject)

            context.pushScope()
            context.enterLoop()
            defer {
                context.popScope()
                context.leaveLoop()
            }

            var forloopRecord: RuntimeRecord = [:]
            forLoop: for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
                try budget.checkpoint()
                context.setVariable(variableName, value: item)

                if needsForloopObject {
                    updateForloopObject(&forloopRecord, index: index, lastIndex: lastIndex, itemCount: itemCountInt,
                                        name: forloopName, parentForloop: parentForloop)
                }

                do {
                    try appendLoopBodyRenderPlanFast(renderPlan, locations: locations, to: &output)
                } catch let signal as LoopControlSignal {
                    output += signal.partialOutput
                    switch signal {
                    case .continueLoop, .continueLoopWithOutput:
                        continue forLoop
                    case .breakLoop, .breakLoopWithOutput:
                        break forLoop
                    }
                }
            }

            return output
        }

        // Render loop
        var output = ""
        let bodyStaticCapacity = estimatedStaticCapacity(for: body)
        if bodyStaticCapacity > 0 {
            output.reserveCapacity(try budget.capacity(bodyStaticCapacity, count: itemCount))
        }
        let needsForloopObject = params.bodyUsesLoopObject ?? bodyNeedsImplicitLoopObject(named: "forloop", nodes: body)
        let variableName = variable.string

        // Capture parent forloop before pushing scope (for nested loop parentloop access)
        // Don't use render-for's forloop as parentloop (Shopify: render is isolated)
        let parentForloop = captureParentForloop(needsForloopObject: needsForloopObject)

        context.pushScope()
        context.enterLoop()
        defer {
            context.popScope()
            context.leaveLoop()
        }

        var forloopRecord: RuntimeRecord = [:]
        forLoop: for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
            try budget.checkpoint()
            context.setVariable(variableName, value: item)

            if needsForloopObject {
                updateForloopObject(&forloopRecord, index: index, lastIndex: lastIndex, itemCount: itemCountInt,
                                    name: forloopName, parentForloop: parentForloop)
            }

            // Render body
            do {
                try appendRenderedSimpleNodeListFast(body, to: &output)
            } catch let signal as LoopControlSignal {
                output += signal.partialOutput
                switch signal {
                case .continueLoop, .continueLoopWithOutput:
                    continue forLoop
                case .breakLoop, .breakLoopWithOutput:
                    break forLoop
                }
            }
        }

        // Blank suppression for for loops
        if output.allSatisfy(\.isWhitespace), RenderingContext.isStaticallyBlankBlock(body) {
            return ""
        }

        return output
    }

    internal func renderTableRow(variable: InlineString, collection: LiquidExpression, body: [ASTNode], params: TableRowParams) throws -> String {
        let rawCollection = try evaluateExpression(collection)
        let collectionValue = boxedStringContextEnabled && rawCollection.isHostString ? .null : systemPrimary(rawCollection)
        if collectionValue.isNull || (collectionValue.boolValue) == false { return "" }

        func tableInteger(_ expression: LiquidExpression) throws -> Int {
            let value = systemPrimary(try evaluateExpression(expression))
            if value.isNull { return 0 }
            if value.isBool { throw RenderError.custom("invalid integer") }
            if let string = value.stringValue {
                // Ruby String#to_i consumes an optional sign and decimal prefix.
                let bytes = Array(string.utf8)
                var index = 0
                while index < bytes.count && (bytes[index] == 32 || (9...13).contains(bytes[index])) { index += 1 }
                let start = index
                if index < bytes.count && (bytes[index] == 43 || bytes[index] == 45) { index += 1 }
                let firstDigit = index
                while index < bytes.count && (48...57).contains(bytes[index]) {
                    if index & 1023 == 0 { try Task.checkCancellation() }
                    index += 1
                }
                guard index > firstDigit else { return 0 }
                guard let number = Int64(String(decoding: bytes[start..<index], as: UTF8.self)) else {
                    throw LiquidError.invalidValue("Table row integer is outside the supported range")
                }
                return number.clampedCount
            }
            if let number = integerValue(value) { return number.clampedCount }
            throw RenderError.custom("invalid integer")
        }
        let offset: Int? = if let expression = params.offset { try tableInteger(expression) } else { nil }
        let limit: Int? = if let expression = params.limit { try tableInteger(expression) } else { nil }

        // Convert collection to array
        var items: [RuntimeValue] = []
        if hostSequenceContextEnabled, let sequence = collectionValue.hostSequenceValue {
            items = sequence.values
        } else if let range = collectionValue.rangeValue {
            items = range.values
        } else if let array = collectionValue.arrayValue {
            items = array
        } else if let pairs = orderedDictPairs(collectionValue) {
            items = pairs.map { .array([.string($0.key), $0.value]) }
        } else if let str = collectionValue.stringValue {
            // Shopify Liquid: non-empty strings iterate as a single item
            items = str.isEmpty ? [] : [.string(str)]
        } else { items = [] }

        // Apply offset
        if !(collectionValue.isString), let offset, offset > 0 {
            items = Array(items.dropFirst(offset))
        }

        // Apply limit
        if !(collectionValue.isString), let limit {
            items = Array(items.prefix(max(0, limit)))
        }
        let declaredColumns: Int? = if let expression = params.cols { try tableInteger(expression) } else { nil }
        guard !items.isEmpty else { return "<tr class=\"row1\">\n</tr>\n" }
        try enterLiquidScope()
        defer { liquidLocalScopeDepth -= 1 }

        // Get column count (default to items.count if not specified)
        let requestedColumns = declaredColumns ?? items.count
        let columnCount = requestedColumns > 0 ? requestedColumns : Int.max
        let itemCount = items.count
        let lastIndex = itemCount - 1

        if !observing, let staticBodySegment = params.staticBodySegment {
            let segment = staticBodySegment.string
            var output = String()
            output.reserveCapacity(try budget.capacity((staticBodySegment.utf8Count + 32), count: itemCount))

            for index in items.indices {
                let rowIndex = index / columnCount
                let colIndex = index % columnCount

                if colIndex == 0 {
                    output.append("<tr class=\"row\(rowIndex + 1)\">"  + (rowIndex == 0 ? "\n" : ""))
                }

                output.append("<td class=\"col\(colIndex + 1)\">")
                output.append(segment)
                output.append("</td>")

                if colIndex == columnCount - 1 || index == lastIndex {
                    output.append("</tr>\n")
                }
            }

            return output
        }

        if !recoveryEnabled, !observing, let renderPlan = params.renderPlan {
            var output = String()
            output.reserveCapacity(try budget.capacity((renderPlan.staticUTF8Count + 32), count: itemCount))

            let needsTableRowLoopObject = params.bodyUsesLoopObject ?? bodyNeedsImplicitLoopObject(named: "tablerowloop", nodes: body)
            let itemCountInt = itemCount
            let variableName = variable.string
            let locations = locateFailures ? outputLocations(in: body) : nil

            context.pushScope()
            context.enterLoop()
            defer {
                context.popScope()
                context.leaveLoop()
            }

            for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
                let rowIndex = index / columnCount
                let colIndex = index % columnCount

                if colIndex == 0 {
                    output.append("<tr class=\"row\(rowIndex + 1)\">"  + (rowIndex == 0 ? "\n" : ""))
                }

                context.setVariable(variableName, value: item)

                if needsTableRowLoopObject {
                    let tablerowloop = buildTablerowloopObject(
                        index: index, lastIndex: lastIndex, itemCount: itemCountInt,
                        colIndex: colIndex, columnCount: columnCount, rowIndex: rowIndex
                    )
                    context.setVariable("tablerowloop", value: .record(tablerowloop))
                }

                output.append("<td class=\"col\(colIndex + 1)\">")
                do {
                    try appendLoopBodyRenderPlanFast(renderPlan, locations: locations, to: &output)
                } catch let signal as LoopControlSignal {
                    output += signal.partialOutput
                    output.append("</td>")

                    switch signal {
                    case .continueLoop, .continueLoopWithOutput:
                        if colIndex == columnCount - 1 || index == lastIndex {
                            output.append("</tr>\n")
                        }
                        continue
                    case .breakLoop, .breakLoopWithOutput:
                        output.append("</tr>\n")
                        return output
                    }
                }
                output.append("</td>")

                if colIndex == columnCount - 1 || index == lastIndex {
                    output.append("</tr>\n")
                }
            }

            return output
        }

        let itemCountInt = itemCount

        var output = ""
        let bodyStaticCapacity = estimatedStaticCapacity(for: body)
        if bodyStaticCapacity > 0 {
            output.reserveCapacity(try budget.capacity((bodyStaticCapacity + 32), count: itemCount))
        }
        let needsTableRowLoopObject = params.bodyUsesLoopObject ?? bodyNeedsImplicitLoopObject(named: "tablerowloop", nodes: body)
        let variableName = variable.string
        context.pushScope()
        context.enterLoop()
        defer {
            context.popScope()
            context.leaveLoop()
        }

        // Generate table rows
        for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
            let rowIndex = index / columnCount
            let colIndex = index % columnCount

            // Start new row
            if colIndex == 0 {
                let rowOpen = "<tr class=\"row\(rowIndex + 1)\">"  + (rowIndex == 0 ? "\n" : "")
                output.append(rowOpen)
            }

            // Set loop variable
            context.setVariable(variableName, value: item)

            // Set tablerowloop object
            if needsTableRowLoopObject {
                let tablerowloop = buildTablerowloopObject(
                    index: index, lastIndex: lastIndex, itemCount: itemCountInt,
                    colIndex: colIndex, columnCount: columnCount, rowIndex: rowIndex
                )
                context.setVariable("tablerowloop", value: .record(tablerowloop))
            }

            // Render cell content
            let cellClass = "col\(colIndex + 1)"
            let cellOpen = "<td class=\"\(cellClass)\">"
            output.append(cellOpen)
            do {
                try appendRenderedSimpleNodeListFast(body, to: &output)
            } catch let signal as LoopControlSignal {
                output += signal.partialOutput
                output.append("</td>")

                switch signal {
                case .continueLoop, .continueLoopWithOutput:
                    if colIndex == columnCount - 1 || index == lastIndex {
                        output.append("</tr>\n")
                    }
                    continue
                case .breakLoop, .breakLoopWithOutput:
                    output.append("</tr>\n")
                    return output
                }
            }
            output.append("</td>")

            // End row
            if colIndex == columnCount - 1 || index == lastIndex {
                output.append("</tr>\n")
            }
        }

        return output
    }

    internal func renderCapture(variable: InlineString, body: [ASTNode]) throws -> String {
        partBarrier += 1
        defer { partBarrier -= 1 }
        let capturedOutput = try renderNodeListFast(body)
        context.setRootVariable(variable.string, value: .string(capturedOutput))
        return "" // Capture produces no output
    }

    internal func renderIncrement(name: InlineString) throws -> String {
        // Increment/decrement use a separate counter namespace (Shopify behavior)
        // They do NOT interfere with assigned variables
        let currentValue = context.getCounter(name.string) ?? 0
        context.setCounter(name.string, value: currentValue + 1)
        return String(currentValue) // Return current value before increment
    }

    internal func renderDecrement(name: InlineString) throws -> String {
        // Increment/decrement use a separate counter namespace (Shopify behavior)
        let currentValue = context.getCounter(name.string) ?? 0
        let newValue = currentValue - 1
        context.setCounter(name.string, value: newValue)
        return String(newValue) // Return decremented value
    }

    internal func renderCycle(group: LiquidExpression?, items: [LiquidExpression], site: CycleSiteIdentity) throws -> String {
        guard !items.isEmpty else { return "" }

        // Pinned Ruby duplicates top-level VariableLookup values before deriving
        // an unnamed key. Each parsed variable-cycle site therefore owns a counter.
        // Literal and named cycles keep their existing grouping semantics.
        let usesSiteCounter = group == nil && items.contains { item in
            switch item {
            case .variable, .access: return true
            default: return false
            }
        }
        let cycleKey: String
        if let group {
            let groupValue = try evaluateExpression(group)
            cycleKey = stringify(groupValue)
        } else {
            // No group name: use items as the key (Shopify behavior: different items = different cycle)
            cycleKey = items.map { String(describing: $0) }.joined(separator: ",")
        }

        let counterKey = "__cycle_\(cycleKey)"
        let currentIndex = usesSiteCounter
            ? context.getCycleCounter(site) ?? 0
            : context.getCounter(counterKey)?.clampedCount ?? 0

        // Ruby Liquid behavior: use counter as direct index into CURRENT items array
        // If out of bounds → output nothing. Reset to 0 when counter >= items.count.
        let result: String
        if currentIndex < items.count {
            let value = try evaluateExpression(items[currentIndex])
            result = stringify(value)
        } else {
            result = ""  // Out of bounds → no output
        }

        // Advance counter, reset to 0 when it reaches current items count
        var nextIndex = currentIndex + 1
        if nextIndex >= items.count {
            nextIndex = 0
        }
        if usesSiteCounter {
            context.setCycleCounter(site, value: nextIndex)
        } else {
            context.setCounter(counterKey, value: nextIndex.liquidInteger)
        }

        return result
    }

    internal func renderInclude(template: InlineString, with withVars: PartialBindings?, as asVar: InlineString?, isRender: Bool = false, allowContextFallback: Bool = true, presetBindings: RuntimeVariables? = nil) throws -> String {
        guard let templateLoader else {
            throw RenderError.includeError(
                template.string,
                reason: "No TemplateLoader configured for include/render operations"
            )
        }

        let isExact: Bool
        if case .exact = templateLoader { isExact = true } else { isExact = false }
        let forExpression = withVars?.forExpression ?? (isExact ? withVars?["_for"] : nil)
        let hasForIteration = forExpression != nil
        let earlyBindings = isExact ? try evaluateIncludeBindings(with: withVars, shopify: false, shareBindings: false, allowHostWithBinding: isRender) : nil

        var templateName = template.string

        var resolvedPath: String
        var ast: ASTNode

        switch templateLoader {
        case .exact(let prepared):
            // A nil selection is the only retry condition. Capacity, cancellation
            // and unexpected errors leave this branch without a fallback catch.
            let selected: PreparedExactTemplates.Selected
            if let literal = try prepared.select(templateName) {
                selected = literal
            } else if allowContextFallback, let variableName = context.getVariable(templateName).map({ systemPrimary($0) })?.stringValue {
                templateName = variableName
                guard let fallback = try prepared.select(templateName) else {
                    throw mapTemplateLoaderError(.templateNotFound(templateName), template: templateName)
                }
                selected = fallback
            } else {
                throw mapTemplateLoaderError(.templateNotFound(templateName), template: templateName)
            }
            resolvedPath = selected.storedName
            ast = selected.ast
        case .sources(let sources):
            do {
                resolvedPath = try sources.resolvedTemplatePath(for: templateName)
            } catch let error as TemplateLoaderError {
                throw mapTemplateLoaderError(error, template: templateName)
            }
            if let cached = parsedPartialSources[resolvedPath] {
                ast = cached
            } else {
                try Task.checkCancellation()
                guard let index = sources.sources.index(forKey: resolvedPath) else {
                    throw mapTemplateLoaderError(.templateNotFound(templateName), template: templateName)
                }
                // Swift Dictionary lookup can match canonically equivalent
                // spelling. Preserve the actual stored source key, not the
                // requested/resolved spelling, for compilation provenance.
                let selected = sources.sources[index]
                let parsed: LiquidTemplate
                do {
                    parsed = try LiquidTemplate(selected.value, syntaxMode: sources.syntaxMode,
                        extensionProfile: sources.extensionProfile, limits: sources.limits,
                        compilationSourceID: .partial(selected.key))
                } catch let error as LiquidError {
                    if reportMode, error.supportsCompilationSourceProjection {
                        throw ReportPartialSyntaxFailure(name: selected.key, error: error)
                    }
                    throw error
                }
                ast = parsed.ast
                parsedPartialSources[resolvedPath] = ast
            }
        case .legacy(let templateLoader):
            do {
                // Try literal template name first
                resolvedPath = try templateLoader.resolvedTemplatePath(
                    for: templateName,
                    relativeTo: currentTemplatePath
                )
                ast = try templateLoader.loadTemplateAST(
                    templateName,
                    relativeTo: currentTemplatePath
                )
            } catch {
                // If literal name fails, try resolving as a variable reference
                if allowContextFallback, let variableValue = context.getVariable(templateName).map({ systemPrimary($0) })?.stringValue {
                    templateName = variableValue
                    do {
                        resolvedPath = try templateLoader.resolvedTemplatePath(
                            for: templateName,
                            relativeTo: currentTemplatePath
                        )
                        ast = try templateLoader.loadTemplateAST(
                            templateName,
                            relativeTo: currentTemplatePath
                        )
                    } catch let innerError as TemplateLoaderError {
                        throw mapTemplateLoaderError(innerError, template: templateName)
                    } catch {
                        throw RenderError.includeError(templateName, reason: error.localizedDescription)
                    }
                } else if let loadError = error as? TemplateLoaderError {
                    throw mapTemplateLoaderError(loadError, template: templateName)
                } else {
                    throw RenderError.includeError(templateName, reason: error.localizedDescription)
                }
            }
        }

        let bindings: (variables: RuntimeVariables, withValue: RuntimeValue?, forValue: RuntimeValue?)
        if let presetBindings { bindings = (presetBindings, nil, nil) }
        else if let earlyBindings { bindings = earlyBindings }
        else { bindings = try evaluateIncludeBindings(with: withVars, shopify: true, shareBindings: !isRender, allowHostWithBinding: isRender) }

        let diagnosticName: String
        switch templateLoader {
        case .exact: diagnosticName = resolvedPath
        case .legacy, .sources: diagnosticName = templateName
        }
        var evaluatedVariables = bindings.variables
        if let value = bindings.withValue {
            let alias = asVar?.string ?? defaultTemplateAlias(for: templateName)
            evaluatedVariables[alias] = value
        }

        // Handle {% render "template" for collection %} — iterate and render for each item
        if isRender, hasForIteration, let forExpr = forExpression {
            let suppliedCollection: RuntimeValue
            if let value = bindings.forValue { suppliedCollection = value }
            else { suppliedCollection = try evaluateExpression(forExpr) }
            let collection = systemPrimary(suppliedCollection)
            let alias = asVar?.string ?? defaultTemplateAlias(for: template.string)
            let items: [RuntimeValue]?
            if let array = collection.arrayValue { items = array }
            else if let range = collection.rangeValue { items = range.values }
            else if let pairs = orderedDictPairs(collection) { items = pairs.map { .array([.string($0.key), $0.value]) } }
            else { items = nil }
            guard let items else {
                // Ruby renders once for non-enumerable values. A nil value
                // does not overwrite an explicit argument with the same name.
                var itemVars = evaluatedVariables
                if !(collection.isNull) { itemVars[alias] = suppliedCollection }
                let savedLiquidScope = try enterLiquidIsolatedScope()
                isolatedRenderDepth += 1
                defer { isolatedRenderDepth -= 1; (liquidBaseScopeDepth, liquidLocalScopeDepth) = savedLiquidScope }
                let savedState = context.saveState()
                context.isolateScope(with: itemVars)
                templatePathStack.append(resolvedPath)
                diagnosticTemplateNameStack.append(diagnosticName)
                defer {
                    _ = diagnosticTemplateNameStack.popLast()
                    _ = templatePathStack.popLast()
                    context.restoreState(savedState)
                }
                let preparedAST = try prepareASTForRendering(ast)
                do {
                    return try withAuthoringScope(for: preparedAST, templatePath: resolvedPath) {
                        try renderNode(preparedAST)
                    }
                } catch let signal as LoopControlSignal {
                    return signal.partialOutput
                }
            }
            let itemCount = items.count
            let lastIndex = itemCount - 1
            let forloopName = "\(alias)-\(template.string)"
            var output = ""
            output.reserveCapacity(items.count * 64)
            for (index, item) in items.enumerated() {
                try budget.iterate()
                try budget.output(output)
                var itemVars = evaluatedVariables
                itemVars[alias] = item
                let forloop = buildForloopObject(
                    index: index, lastIndex: lastIndex, itemCount: itemCount,
                    name: forloopName, parentForloop: nil
                )
                // Use saveState/isolateScope/restoreState for render isolation
                // Set forloop in isolated scope. Mark it as render-forloop so nested loops
                // don't use it as parentloop.
                itemVars["forloop"] = .record(forloop)
                itemVars["__render_forloop__"] = true  // Flag for parentloop suppression
                let savedLiquidScope = try enterLiquidIsolatedScope()
                isolatedRenderDepth += 1
                defer { isolatedRenderDepth -= 1; (liquidBaseScopeDepth, liquidLocalScopeDepth) = savedLiquidScope }
                let savedState = context.saveState()
                context.isolateScope(with: itemVars)
                templatePathStack.append(resolvedPath)
                diagnosticTemplateNameStack.append(diagnosticName)
                defer {
                    _ = diagnosticTemplateNameStack.popLast()
                    _ = templatePathStack.popLast()
                    context.restoreState(savedState)
                }
                let preparedAST = try prepareASTForRendering(ast)
                do {
                    output += try withAuthoringScope(for: preparedAST, templatePath: resolvedPath) {
                        try renderNode(preparedAST)
                    }
                } catch let signal as LoopControlSignal {
                    output += signal.partialOutput
                }
            }
            return output
        }

        // Handle {% include "template" for collection %} (non-render mode)
        if !isRender, hasForIteration, let forExpr = forExpression {
            try enterLiquidScope()
            defer { liquidLocalScopeDepth -= 1 }
            let suppliedCollection: RuntimeValue
            if let value = bindings.forValue { suppliedCollection = value }
            else { suppliedCollection = try evaluateExpression(forExpr) }
            let collection = systemPrimary(suppliedCollection)
            let array = collection.arrayValue
            let items = array ?? [suppliedCollection]
            if !evaluatedVariables.isEmpty {
                context.pushScope(evaluatedVariables)
            }
            defer { if !evaluatedVariables.isEmpty { context.popScope() } }
            let alias = asVar?.string ?? defaultTemplateAlias(for: templateName)
            var output = ""
            output.reserveCapacity(items.count * 64)
            for item in items {
                if array != nil { try budget.iterate() }
                try budget.output(output)
                let snapshots = context.snapshotVariables(named: [alias])
                context.setVariable(alias, value: item)
                templatePathStack.append(resolvedPath)
                diagnosticTemplateNameStack.append(diagnosticName)
                defer {
                    _ = diagnosticTemplateNameStack.popLast()
                    _ = templatePathStack.popLast()
                    context.restoreVariables(snapshots)
                }
                let preparedAST = try prepareASTForRendering(ast)
                do {
                    output += try withAuthoringScope(for: preparedAST, templatePath: resolvedPath) {
                        try renderNode(preparedAST)
                    }
                } catch let signal as LoopControlSignal {
                    throw signal.carrying(output + signal.partialOutput)
                }
            }
            return output
        }

        if isRender {
            let savedLiquidScope = try enterLiquidIsolatedScope()
            isolatedRenderDepth += 1
            defer { isolatedRenderDepth -= 1; (liquidBaseScopeDepth, liquidLocalScopeDepth) = savedLiquidScope }
            let savedState = context.saveState()
            context.isolateScope(with: evaluatedVariables)
            templatePathStack.append(resolvedPath)
            diagnosticTemplateNameStack.append(diagnosticName)
            defer {
                _ = diagnosticTemplateNameStack.popLast()
                _ = templatePathStack.popLast()
                context.restoreState(savedState)
            }
            let preparedAST = try prepareASTForRendering(ast)
            do {
                return try withAuthoringScope(for: preparedAST, templatePath: resolvedPath) {
                    try renderNode(preparedAST)
                }
            } catch let signal as LoopControlSignal {
                return signal.partialOutput
            }
        } else {
            try enterLiquidScope()
            defer { liquidLocalScopeDepth -= 1 }
            // Push keyword args in a scope so they're protected from assigns
            // (assigns use setRootVariable which writes to root, keyword args shadow them)
            if !evaluatedVariables.isEmpty {
                context.pushScope(evaluatedVariables)
            }

            templatePathStack.append(resolvedPath)
            diagnosticTemplateNameStack.append(diagnosticName)
            defer {
                _ = diagnosticTemplateNameStack.popLast()
                _ = templatePathStack.popLast()
                if !evaluatedVariables.isEmpty {
                    context.popScope()
                }
            }

            let preparedAST = try prepareASTForRendering(ast)
            // Set up authoring scope manually (instead of withAuthoringScope closure)

            // Render node-by-node so break inside include preserves partial output
            var includeOutput = ""
            do {
                switch preparedAST {
                case .template(let nodes):
                    try appendRenderedSimpleNodeListFast(nodes, to: &includeOutput)
                default:
                    includeOutput = try renderNode(preparedAST)
                }
            } catch let signal as LoopControlSignal {
                // Re-throw with COMBINED partial output (our output + nested include's output)
                throw signal.carrying(includeOutput + signal.partialOutput)
            }

            return includeOutput
        }
    }

    internal func evaluateIncludeBindings(
        with withVars: PartialBindings?, shopify: Bool, shareBindings: Bool, allowHostWithBinding: Bool
    ) throws -> (variables: RuntimeVariables, withValue: RuntimeValue?, forValue: RuntimeValue?) {
        guard let withVars else {
            return ([:], nil, nil)
        }

        var evaluatedVariables: RuntimeVariables = [:]
        evaluatedVariables.reserveCapacity(withVars.count)

        if shopify {
            let withValue: RuntimeValue? = if let expression = withVars.withExpression { try evaluatePartialWithBinding(expression, allowHost: allowHostWithBinding) } else { nil }
            let forValue: RuntimeValue? = if let expression = withVars.forExpression { try evaluateExpression(expression) } else { nil }
            if shareBindings { context.pushScope() }
            defer { if shareBindings { context.popScope() } }
            for key in withVars.order {
                guard let expression = withVars[key] else { continue }
                let value = try evaluateExpression(expression)
                evaluatedVariables[key] = value
                if shareBindings { context.setVariable(key, value: value) }
            }
            return (evaluatedVariables, withValue, forValue)
        }

        // Exact registries bind arguments before loading; origins and read sets
        // follow the arguments as on the other routes.
        for (key, expression) in withVars.storage {
            if key != "_with" && key != "_for" {
                evaluatedVariables[key] = try evaluateExpression(expression)
            }
        }

        let withValue: RuntimeValue?
        if let withExpression = withVars.withExpression ?? withVars["_with"] { withValue = try evaluatePartialWithBinding(withExpression, allowHost: allowHostWithBinding) }
        else { withValue = nil }
        return (evaluatedVariables, withValue, nil)
    }

    private func evaluatePartialWithBinding(_ expression: LiquidExpression, allowHost: Bool) throws -> RuntimeValue {
        if allowHost, case .variable(let name) = expression,
           let host = context.getVariable(name.string)?.hostObjectValue, host.permitsPartialWithBinding {
            try budget.step()
            return .hostObject(host)
        }
        return try evaluateExpression(expression)
    }

    internal func renderCase(value: LiquidExpression, branches: [CaseBranch]) throws -> String {
        var output = ""
        var anyPrecedingWhenMatched = false

        // Ruby evaluates every when, including duplicate matches. An else tests
        // only preceding matches; it does not prevent a later when from rendering.
        for branch in branches {
            switch branch {
            case .otherwise(let nodes):
                if !anyPrecedingWhenMatched { output += try renderNodeListFast(nodes) }
            case .when(let expression, let nodes, _):
                // Ruby Condition evaluates left then right for each comparison;
                // earlier branch bodies may have changed either expression.
                let caseValue = try evaluateExpression(value)
                let whenValue = try evaluateExpression(expression)
                if try isEqual(caseValue, whenValue) {
                    anyPrecedingWhenMatched = true
                    output += try renderNodeListFast(nodes)
                }
            }
        }
        if output.allSatisfy(\.isWhitespace),
           branches.allSatisfy({ RenderingContext.isStaticallyBlankBlock($0.body) }) {
            return ""
        }
        return output
    }
}
