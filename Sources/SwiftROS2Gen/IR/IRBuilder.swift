import Foundation

/// Transforms a parsed ``IDLFile`` into the distro-neutral ``MessageIR`` used by the emitter.
public enum IRBuilder {
    /// Builds the IR of one parsed IDL file: lifts the parser AST, parses every field default
    /// into a typed ``DefaultValue`` and validates every constant (integer ranges, bool
    /// literals and the like).
    ///
    /// - Throws: ``IRBuildError`` carrying the IDL line of the offending field or constant.
    public static func build(jazzy idl: IDLFile, kind: MessageKind = .msg) throws -> MessageIR {
        let fields = try idl.fields.map { f -> FieldIR in
            let irType = lift(f.type, currentPackage: idl.package)
            let dv = try f.defaultExpression.map { expr in
                try atLine(f.sourceLine) { try parseDefault(expr, for: irType, fieldName: f.name) }
            }
            return FieldIR(
                ros2Name: f.name,
                swiftName: snakeToCamel(f.name),
                type: irType,
                defaultValue: dv
            )
        }
        let constants = try idl.constants.map { c -> ConstantIR in
            let dv = try atLine(c.sourceLine) { try parseConstantValue(c.value, type: c.type, name: c.name) }
            return ConstantIR(ros2Name: c.name, swiftName: c.name, type: c.type, value: dv)
        }
        return MessageIR(
            package: idl.package,
            typeName: idl.typeName,
            kind: kind,
            fields: fields,
            constants: constants
        )
    }

    /// Runs `body`, giving an ``IRBuildError`` it throws the IDL `line` it is about.
    static func atLine<T>(_ line: Int, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as IRBuildError where error.line == nil {
            throw IRBuildError(error.message, line: line)
        }
    }

    // MARK: - Lifting

    static func lift(_ t: IDLFieldType, currentPackage: String) -> FieldType {
        switch t {
        case .primitive(let p):
            return .primitive(p)
        case .nested(let pkg, let name):
            return .nested(package: pkg ?? currentPackage, typeName: name)
        case .array(let e, let n):
            return .array(element: lift(e, currentPackage: currentPackage), length: n)
        case .sequence(let e, let upper):
            return .sequence(element: lift(e, currentPackage: currentPackage), upperBound: upper)
        case .boundedString(let wide, let n):
            return .boundedString(isWide: wide, upperBound: n)
        }
    }

    // MARK: - Defaults

    static func parseDefault(
        _ expr: String,
        for type: FieldType,
        fieldName: String
    ) throws -> DefaultValue {
        switch type {
        case .primitive(let p):
            return try parseConstantValue(expr, type: p, name: fieldName)
        case .array(let element, let length):
            let items = try listItems(expr, kind: "array", fieldName: fieldName)
            guard items.count == length else {
                throw IRBuildError(
                    "default for '\(fieldName)' has \(items.count) elements, expected \(length)"
                )
            }
            return .array(try items.map { try parseDefault($0, for: element, fieldName: fieldName) })
        case .sequence(let element, let upperBound):
            // rosidl keeps a sequence's default (`int32[] values [1, 2, 3]`); a bounded one
            // may hold at most its bound.
            let items = try listItems(expr, kind: "sequence", fieldName: fieldName)
            if let upperBound, items.count > upperBound {
                throw IRBuildError(
                    "default for '\(fieldName)' has \(items.count) elements, exceeds bound \(upperBound)"
                )
            }
            return .array(try items.map { try parseDefault($0, for: element, fieldName: fieldName) })
        case .boundedString(_, let upper):
            let stripped =
                expr.hasPrefix("\"") && expr.hasSuffix("\"") && expr.count >= 2
                ? String(expr.dropFirst().dropLast())
                : expr
            if stripped.count > upper {
                throw IRBuildError(
                    "default for bounded-string field '\(fieldName)' has \(stripped.count) chars, exceeds bound \(upper)"
                )
            }
            return .string(stripped)
        case .nested:
            throw IRBuildError("nested field '\(fieldName)' cannot have a default value")
        }
    }

    /// The items of an array or sequence default, `[a, b, c]`, trimmed; `[]` has none. A comma
    /// inside a quoted string (`["a, b", "c"]`) does not split it.
    static func listItems(_ expr: String, kind: String, fieldName: String) throws -> [String] {
        let trimmed = expr.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]") else {
            throw IRBuildError(
                "default for \(kind) field '\(fieldName)' must be '[...]', got '\(expr)'"
            )
        }
        let inside = trimmed.dropFirst().dropLast()
        if inside.allSatisfy(\.isWhitespace) { return [] }
        var items: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        for character in inside {
            if escaped {
                escaped = false
            } else if character == "\\" && quote != nil {
                escaped = true
            } else if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "," {
                items.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                continue
            }
            current.append(character)
        }
        items.append(current.trimmingCharacters(in: .whitespaces))
        return items
    }

    // MARK: - Constant values

    static func parseConstantValue(
        _ raw: String,
        type: PrimitiveType,
        name: String
    ) throws -> DefaultValue {
        switch type {
        case .bool:
            guard let b = parseBool(raw) else {
                throw IRBuildError("'\(name)' bool literal must be true/false/1/0, got '\(raw)'")
            }
            return .bool(b)
        case .int8, .int16, .int32, .int64, .char:
            guard let n = Int64(raw) else {
                throw IRBuildError(
                    "'\(name)' \(type.rawValue) literal '\(raw)' is not an integer"
                )
            }
            try validateIntRange(n, type: type, name: name)
            return .int(n)
        case .uint8, .uint16, .uint32, .uint64, .byte:
            guard let n = UInt64(raw) else {
                throw IRBuildError(
                    "'\(name)' \(type.rawValue) literal '\(raw)' is not a non-negative integer"
                )
            }
            try validateUIntRange(n, type: type, name: name)
            return .uint(n)
        case .float32, .float64:
            guard let d = Double(raw) else {
                throw IRBuildError(
                    "'\(name)' \(type.rawValue) literal '\(raw)' is not a number"
                )
            }
            return .float(d)
        case .string, .wstring:
            let stripped =
                raw.hasPrefix("\"") && raw.hasSuffix("\"") && raw.count >= 2
                ? String(raw.dropFirst().dropLast())
                : raw
            return .string(stripped)
        }
    }

    static func parseBool(_ s: String) -> Bool? {
        switch s.lowercased() {
        case "true", "1": return true
        case "false", "0": return false
        default: return nil
        }
    }

    static func validateIntRange(_ n: Int64, type: PrimitiveType, name: String) throws {
        let lo: Int64
        let hi: Int64
        switch type {
        case .char, .int8: (lo, hi) = (Int64(Int8.min), Int64(Int8.max))
        case .int16: (lo, hi) = (Int64(Int16.min), Int64(Int16.max))
        case .int32: (lo, hi) = (Int64(Int32.min), Int64(Int32.max))
        case .int64: (lo, hi) = (Int64.min, Int64.max)
        default: return
        }
        guard n >= lo, n <= hi else {
            throw IRBuildError(
                "constant '\(name)' value \(n) out of range for \(type.rawValue) (\(lo)...\(hi))"
            )
        }
    }

    static func validateUIntRange(_ n: UInt64, type: PrimitiveType, name: String) throws {
        let hi: UInt64
        switch type {
        case .byte, .uint8: hi = UInt64(UInt8.max)
        case .uint16: hi = UInt64(UInt16.max)
        case .uint32: hi = UInt64(UInt32.max)
        case .uint64: hi = UInt64.max
        default: return
        }
        guard n <= hi else {
            throw IRBuildError(
                "constant '\(name)' value \(n) out of range for \(type.rawValue) (0...\(hi))"
            )
        }
    }

    // MARK: - Naming

    static func snakeToCamel(_ snake: String) -> String {
        var leadingUnderscores = 0
        for ch in snake {
            if ch == "_" { leadingUnderscores += 1 } else { break }
        }
        let core = String(snake.dropFirst(leadingUnderscores))
        let parts = core.split(separator: "_", omittingEmptySubsequences: true)
        guard let first = parts.first else { return snake }
        var result = String(repeating: "_", count: leadingUnderscores)
        result += first.lowercased()
        for part in parts.dropFirst() {
            result += part.prefix(1).uppercased() + part.dropFirst().lowercased()
        }
        return result
    }
}

extension IRBuilder {
    /// Build an ``ActionIR`` from a parsed ``IDLAction``.
    ///
    /// Each of the three user-defined blocks becomes a ``MessageIR`` named
    /// `<typeName>_Goal` / `_Result` / `_Feedback` (matching what rosidl emits
    /// for the per-block type descriptions). Five wire-level wrapper IRs are
    /// then synthesized per the rcl action protocol, each containing nested
    /// references back to the user-defined IRs (matching the rosidl JSON):
    /// `<typeName>_SendGoal_Request` (UUID `goal_id` + nested `<typeName>_Goal`),
    /// `<typeName>_SendGoal_Response` (bool `accepted` + `builtin_interfaces/Time`),
    /// `<typeName>_GetResult_Request` (UUID `goal_id`), `<typeName>_GetResult_Response`
    /// (int8 `status` + nested `<typeName>_Result`), and
    /// `<typeName>_FeedbackMessage` (UUID `goal_id` + nested `<typeName>_Feedback`).
    /// All eight resulting IRs carry ``MessageKind/action`` so their canonical
    /// ROS type name renders with the `action/` segment.
    ///
    /// - Throws: ``IRBuildError`` when a block has an invalid default or constant.
    public static func build(jazzy idl: IDLAction) throws -> ActionIR {
        action(
            package: idl.package, typeName: idl.typeName,
            goal: try build(jazzy: idl.goal, kind: .action),
            result: try build(jazzy: idl.result, kind: .action),
            feedback: try build(jazzy: idl.feedback, kind: .action))
    }

    /// Build one ``ActionIR`` from the `.action` of each distribution that has it.
    ///
    /// The goal, the result and the feedback are each merged like a message
    /// (``build(perDistro:kind:)``): a field that only some distributions have is
    /// distro-conditional, and the constants are the union. The five wrappers reference the
    /// three parts by name only, so they are the same for every distribution; each
    /// distribution's wrapper, service and action hashes come from projecting the merged parts
    /// onto it (``populateActionHashes(_:distro:extraRegistry:)``), as for an action whose parts
    /// hold a merged message.
    ///
    /// - Throws: ``IRMergeError`` when a field of a part changes type between distributions,
    ///   and ``IRBuildError`` when a part has an invalid default or constant or when two
    ///   distributions have the shared fields of a part in a different order.
    public static func build(perDistro actions: [String: IDLAction]) throws -> ActionIR {
        precondition(!actions.isEmpty, "IRBuilder.build(perDistro:) needs at least one action")
        let identity = actions[oldestDistro(in: actions.keys)]!
        return action(
            package: identity.package, typeName: identity.typeName,
            goal: try build(perDistro: actions.mapValues(\.goal), kind: .action),
            result: try build(perDistro: actions.mapValues(\.result), kind: .action),
            feedback: try build(perDistro: actions.mapValues(\.feedback), kind: .action))
    }

    /// The action `<package>/action/<typeName>` with the given goal, result and feedback, and
    /// the five wrappers synthesized for them (``synthesizeActionWrappers(actionPackage:actionTypeName:)``).
    static func action(
        package: String, typeName: String, goal: MessageIR, result: MessageIR, feedback: MessageIR
    ) -> ActionIR {
        let wrappers = synthesizeActionWrappers(actionPackage: package, actionTypeName: typeName)
        return ActionIR(
            package: package,
            typeName: typeName,
            goal: goal,
            result: result,
            feedback: feedback,
            sendGoalRequest: wrappers.sendGoalRequest,
            sendGoalResponse: wrappers.sendGoalResponse,
            getResultRequest: wrappers.getResultRequest,
            getResultResponse: wrappers.getResultResponse,
            feedbackMessage: wrappers.feedbackMessage
        )
    }

    /// Synthesize the five wire-level wrapper ``MessageIR``s per the rcl action
    /// protocol, with the field shapes of the rosidl-generated wrappers. They reference the
    /// goal, the result and the feedback by name only.
    static func synthesizeActionWrappers(
        actionPackage: String,
        actionTypeName: String
    ) -> (
        sendGoalRequest: MessageIR,
        sendGoalResponse: MessageIR,
        getResultRequest: MessageIR,
        getResultResponse: MessageIR,
        feedbackMessage: MessageIR
    ) {
        let goalIdField = FieldIR(
            ros2Name: "goal_id",
            swiftName: "goalId",
            type: .nested(package: "unique_identifier_msgs", typeName: "UUID")
        )
        let acceptedField = FieldIR(
            ros2Name: "accepted",
            swiftName: "accepted",
            type: .primitive(.bool)
        )
        let stampField = FieldIR(
            ros2Name: "stamp",
            swiftName: "stamp",
            type: .nested(package: "builtin_interfaces", typeName: "Time")
        )
        let statusField = FieldIR(
            ros2Name: "status",
            swiftName: "status",
            type: .primitive(.int8)
        )
        let goalNestedField = FieldIR(
            ros2Name: "goal",
            swiftName: "goal",
            type: .nested(package: actionPackage, typeName: "\(actionTypeName)_Goal")
        )
        let resultNestedField = FieldIR(
            ros2Name: "result",
            swiftName: "result",
            type: .nested(package: actionPackage, typeName: "\(actionTypeName)_Result")
        )
        let feedbackNestedField = FieldIR(
            ros2Name: "feedback",
            swiftName: "feedback",
            type: .nested(package: actionPackage, typeName: "\(actionTypeName)_Feedback")
        )

        let sendGoalRequest = MessageIR(
            package: actionPackage,
            typeName: "\(actionTypeName)_SendGoal_Request",
            kind: .action,
            fields: [goalIdField, goalNestedField]
        )
        let sendGoalResponse = MessageIR(
            package: actionPackage,
            typeName: "\(actionTypeName)_SendGoal_Response",
            kind: .action,
            fields: [acceptedField, stampField]
        )
        let getResultRequest = MessageIR(
            package: actionPackage,
            typeName: "\(actionTypeName)_GetResult_Request",
            kind: .action,
            fields: [goalIdField]
        )
        let getResultResponse = MessageIR(
            package: actionPackage,
            typeName: "\(actionTypeName)_GetResult_Response",
            kind: .action,
            fields: [statusField, resultNestedField]
        )
        let feedbackMessage = MessageIR(
            package: actionPackage,
            typeName: "\(actionTypeName)_FeedbackMessage",
            kind: .action,
            fields: [goalIdField, feedbackNestedField]
        )

        return (sendGoalRequest, sendGoalResponse, getResultRequest, getResultResponse, feedbackMessage)
    }
}

extension IRBuilder {
    /// Compute RIHS01 hashes for every contained ``MessageIR`` (Goal / Result
    /// / Feedback + 5 wire wrappers) and the `<Type>_SendGoal` / `<Type>_GetResult`
    /// services, and write them into `ir.perDistroHashes[distro]`. The provided
    /// `extraRegistry` must contain at least `unique_identifier_msgs/msg/UUID`
    /// because the wrappers reference it; the per-action user IRs and the
    /// service-description types (``ServiceDescription``) are added automatically.
    ///
    /// Every hash is the one `distro` has: each type in the registry, the action's own parts
    /// and any merged type they reference, is projected onto `distro` (see
    /// ``RIHS01/hash(_:for:registry:)``), so a field that only some distributions have
    /// reaches the hashes of the distributions that have it.
    ///
    /// The action-level `<pkg>/action/<Type>` hash is not stored: no wire codec
    /// reads it. `swift-ros2-gen --verify-hashes` still checks it.
    public static func populateActionHashes(
        _ ir: inout ActionIR,
        distro: String,
        extraRegistry: [String: MessageIR] = [:]
    ) {
        // Build the registry: extras (UUID, Time, ...) plus the per-action
        // user IRs (Goal/Result/Feedback) so the wrappers can resolve their
        // nested references.
        var registry = extraRegistry
        registry[ir.goal.rosTypeName] = ir.goal
        registry[ir.result.rosTypeName] = ir.result
        registry[ir.feedback.rosTypeName] = ir.feedback
        registry[ir.sendGoalRequest.rosTypeName] = ir.sendGoalRequest
        registry[ir.sendGoalResponse.rosTypeName] = ir.sendGoalResponse
        registry[ir.getResultRequest.rosTypeName] = ir.getResultRequest
        registry[ir.getResultResponse.rosTypeName] = ir.getResultResponse
        registry[ir.feedbackMessage.rosTypeName] = ir.feedbackMessage
        ServiceDescription.register(action: ir, into: &registry)

        func hash(_ message: MessageIR) -> String {
            RIHS01.hash(message, for: distro, registry: registry)
        }
        let goalHash = hash(ir.goal)
        let resultHash = hash(ir.result)
        let feedbackHash = hash(ir.feedback)
        let sgReqHash = hash(ir.sendGoalRequest)
        let sgRespHash = hash(ir.sendGoalResponse)
        let grReqHash = hash(ir.getResultRequest)
        let grRespHash = hash(ir.getResultResponse)
        let fbMsgHash = hash(ir.feedbackMessage)
        let sgServiceHash = hash(
            ServiceDescription.serviceIR(package: ir.package, kind: .action, serviceName: "\(ir.typeName)_SendGoal"))
        let grServiceHash = hash(
            ServiceDescription.serviceIR(package: ir.package, kind: .action, serviceName: "\(ir.typeName)_GetResult"))

        // Store per-message hashes on the contained IRs so the emitter (which
        // reuses the message emitter for each wrapper) can read them out of
        // `perDistroHashes["jazzy"]` like any normal MessageIR.
        ir.goal.perDistroHashes[distro] = goalHash
        ir.result.perDistroHashes[distro] = resultHash
        ir.feedback.perDistroHashes[distro] = feedbackHash
        ir.sendGoalRequest.perDistroHashes[distro] = sgReqHash
        ir.sendGoalResponse.perDistroHashes[distro] = sgRespHash
        ir.getResultRequest.perDistroHashes[distro] = grReqHash
        ir.getResultResponse.perDistroHashes[distro] = grRespHash
        ir.feedbackMessage.perDistroHashes[distro] = fbMsgHash

        ir.perDistroHashes[distro] = ActionHashes(
            goalHash: goalHash,
            resultHash: resultHash,
            feedbackHash: feedbackHash,
            sendGoalRequestHash: sgReqHash,
            sendGoalResponseHash: sgRespHash,
            getResultRequestHash: grReqHash,
            getResultResponseHash: grRespHash,
            feedbackMessageHash: fbMsgHash,
            sendGoalServiceHash: sgServiceHash,
            getResultServiceHash: grServiceHash
        )
    }
}

/// An error produced by ``IRBuilder`` while validating defaults / constants.
public struct IRBuildError: Error, CustomStringConvertible, Equatable, Sendable {
    public let message: String
    /// The 1-based IDL line of the field or constant the error is about, when known.
    public let line: Int?

    public init(_ message: String, line: Int? = nil) {
        self.message = message
        self.line = line
    }

    public var description: String { message }
}

extension IRBuilder {
    /// Canonical ordering of distros for the multi-distro merge walk. Older
    /// distros come first so their field order takes precedence when a field
    /// is shared with a newer distro. Every other distro list in the generator
    /// derives from this one, so supporting a new ROS 2 release is a one-line
    /// change here (plus the `ROS2Distro` case in `SwiftROS2Messages`).
    public static let distroOrder: [String] = ["humble", "jazzy", "kilted", "lyrical", "rolling"]

    /// The distros that share the RIHS01 type-hash wire format: every distro
    /// after Humble, in `distroOrder` order. Jazzy comes first, so it stays the
    /// precedence source for the emitted modern `typeInfo` hash.
    public static let modernDistros: [String] = distroOrder.filter { $0 != "humble" }

    /// The oldest of `distros` in ``distroOrder``; when none of them is in it, the first in
    /// alphabetical order. `distros` must not be empty.
    static func oldestDistro(in distros: some Collection<String>) -> String {
        distroOrder.first(where: distros.contains) ?? distros.sorted()[0]
    }

    /// The distro whose IDL gives a type read for the distros `read` its shape and hash on
    /// `distro`: `distro` itself when it was read, else the newest read distro older than
    /// `distro`, else (every read distro is newer) the oldest read one. Rolling without Rolling
    /// IDL takes the newest named distro read; an unread Kilted between read Jazzy and Lyrical
    /// takes Jazzy. A name outside ``distroOrder``, or an empty `read`, returns `distro`.
    ///
    /// Generated field guards (`schemaDistro >= .lyrical`), the per-distro hashes, the hash
    /// verify plan and the oracle samples all follow this rule.
    public static func schemaDistro(for distro: String, read: Set<String>) -> String {
        guard !read.contains(distro), let index = distroOrder.firstIndex(of: distro) else { return distro }
        let ordered = distroOrder.filter(read.contains)
        guard let oldest = ordered.first else { return distro }
        return ordered.last { distroOrder.firstIndex(of: $0)! < index } ?? oldest
    }

    /// Build a unified IR from one parsed IDL per distro.
    ///
    /// Walks `idls` in `distroOrder`. The merged field order keeps every distro's own
    /// order: a field a later distro adds sits where that distro has it, after the field
    /// that precedes it there, so projecting the merged fields onto any distro gives that
    /// distro's IDL order. Where the distros leave the order open (a field one distro
    /// dropped and another added at the same place), the older distro's field comes first.
    /// Each resulting `FieldIR.availability` reflects the set of distros that
    /// declared the field, simplified to `.all` when every input distro had it.
    ///
    /// Constants and defaults are taken from the latest (highest-precedence)
    /// distro that declares each name — newer distros own the canonical
    /// representation when a constant value or default expression diverges.
    /// Constants are not part of the wire schema, so they do not participate
    /// in conflict detection.
    ///
    /// Throws `IRMergeError.conflictingFieldType` when the same `ros2Name`
    /// resolves to incompatible `FieldType`s across distros,
    /// `IRMergeError.identityMismatch` when distros disagree on the package
    /// or type name, and ``IRBuildError`` when two distros have shared fields in a
    /// different order (no single field order matches every distro's wire layout).
    public static func build(
        perDistro idls: [String: IDLFile],
        kind: MessageKind = .msg
    ) throws -> MessageIR {
        do {
            return try merge(perDistro: idls, kind: kind)
        } catch let error as FieldOrderError {
            throw IRBuildError(error.description)
        }
    }

    /// ``build(perDistro:kind:)``, throwing a ``FieldOrderError`` (which names the distribution
    /// and the field) where it throws an ``IRBuildError`` for fields in a different order.
    static func merge(perDistro idls: [String: IDLFile], kind: MessageKind) throws -> MessageIR {
        precondition(!idls.isEmpty, "IRBuilder.build(perDistro:) needs at least one IDL")

        // Validate identity (package/typeName) agreement across all input distros.
        var identityPerDistro: [String: String] = [:]
        for (distro, idl) in idls {
            identityPerDistro[distro] = "\(idl.package)/\(idl.typeName)"
        }
        if Set(identityPerDistro.values).count > 1 {
            let any = idls.first!.value
            throw IRMergeError(
                kind: .identityMismatch(perDistroIdentity: identityPerDistro),
                typeName: "\(any.package)/\(any.typeName)"
            )
        }
        let firstKey = idls.keys.sorted().first!
        let canonicalPackage = idls[firstKey]!.package
        let canonicalType = idls[firstKey]!.typeName

        // Walk the distros in canonical order; only consider distros actually present.
        let orderedDistros = distroOrder.filter { idls[$0] != nil }

        // Track field types and the distros each field appears in. `fieldOrder` is the
        // first-seen order, which breaks ties in the merged order below.
        var fieldOrder: [String] = []
        var fieldListPerDistro: [(distro: String, fields: [String])] = []
        var fieldTypeByName: [String: FieldType] = [:]
        // Each distro's type of each field, to report a type change.
        var fieldTypesPerDistro: [String: [String: FieldType]] = [:]
        // Carry through the field-level metadata (default, swiftName) of the
        // latest distro that declared the field; newer distros win.
        var latestFieldByName: [String: (default: DefaultValue?, swiftName: String)] = [:]
        var presenceByName: [String: Set<String>] = [:]
        var presencePerDistro: [String: Set<String>] = [:]

        for distro in orderedDistros {
            let idl = idls[distro]!
            var thisDistroPresence: Set<String> = []
            var thisDistroFields: [String] = []
            for f in idl.fields {
                let irType = lift(f.type, currentPackage: idl.package)
                if thisDistroPresence.insert(f.name).inserted { thisDistroFields.append(f.name) }
                fieldTypesPerDistro[f.name, default: [:]][distro] = irType
                if fieldTypeByName[f.name] == nil {
                    fieldTypeByName[f.name] = irType
                    fieldOrder.append(f.name)
                }
                let dv = try f.defaultExpression.map { expr in
                    try atLine(f.sourceLine) { try parseDefault(expr, for: irType, fieldName: f.name) }
                }
                latestFieldByName[f.name] = (dv, snakeToCamel(f.name))
                presenceByName[f.name, default: []].insert(distro)
            }
            presencePerDistro[distro] = thisDistroPresence
            fieldListPerDistro.append((distro, thisDistroFields))
        }

        // The first field whose type changes, with the type of every distro that has it.
        if let name = fieldOrder.first(where: { name in
            fieldTypesPerDistro[name]!.values.contains { $0 != fieldTypeByName[name]! }
        }) {
            throw IRMergeError(
                kind: .conflictingFieldType(name: name, perDistroTypes: fieldTypesPerDistro[name]!),
                typeName: "\(canonicalPackage)/\(canonicalType)"
            )
        }

        let mergedOrder = try mergeFieldOrder(
            fieldListPerDistro, firstSeen: fieldOrder,
            typeName: "\(canonicalPackage)/\(kind.rawValue)/\(canonicalType)")

        let allDistros = Set(orderedDistros)
        let fields: [FieldIR] = mergedOrder.map { name in
            let type = fieldTypeByName[name]!
            let presence = presenceByName[name]!
            let availability: FieldAvailability =
                presence == allDistros ? .all : .onlyIn(presence)
            let meta = latestFieldByName[name]!
            return FieldIR(
                ros2Name: name,
                swiftName: meta.swiftName,
                type: type,
                defaultValue: meta.default,
                availability: availability
            )
        }

        // Constants: take the union; later distros win on conflicting values.
        // Constants do not participate in the RIHS01 hash so a value mismatch
        // is not treated as an error here.
        var constantsByName: [String: ConstantIR] = [:]
        var constantOrder: [String] = []
        for distro in orderedDistros {
            let idl = idls[distro]!
            for c in idl.constants {
                let dv = try atLine(c.sourceLine) { try parseConstantValue(c.value, type: c.type, name: c.name) }
                let cir = ConstantIR(
                    ros2Name: c.name, swiftName: c.name, type: c.type, value: dv)
                if constantsByName[c.name] == nil {
                    constantOrder.append(c.name)
                }
                constantsByName[c.name] = cir
            }
        }
        let constants = constantOrder.compactMap { constantsByName[$0] }

        return MessageIR(
            package: canonicalPackage,
            typeName: canonicalType,
            kind: kind,
            fields: fields,
            constants: constants,
            perDistroHashes: [:],  // populated by the pipeline
            perDistroFieldPresence: presencePerDistro
        )
    }

    /// One field order that every distro's own order is a subsequence of: a topological sort
    /// of "precedes" in each distro, taking among the fields that are free to go next the one
    /// seen first in `firstSeen` (the older distro's order). For distros that agree on the
    /// order of their shared fields this is `firstSeen` with each added field moved to where
    /// its distro has it.
    ///
    /// - Throws: ``FieldOrderError`` when shared fields are in a different order in two distros.
    static func mergeFieldOrder(
        _ lists: [(distro: String, fields: [String])],
        firstSeen: [String],
        typeName: String
    ) throws -> [String] {
        let merged = topologicalOrder(lists, firstSeen: firstSeen)
        guard merged.count == firstSeen.count else {
            throw reorderError(lists, firstSeen: firstSeen, typeName: typeName)
        }
        // Every distro reads the merged fields it has in its own order.
        for list in lists {
            let present = Set(list.fields)
            let projected = merged.filter(present.contains)
            guard projected == list.fields else {
                throw FieldOrderError(
                    typeName: typeName, distro: list.distro,
                    field: zip(list.fields, projected).first { $0 != $1 }?.0 ?? list.fields[0],
                    detail: "the merged field order does not match \(list.distro)")
            }
        }
        return merged
    }

    /// The fields of `firstSeen` in the order ``mergeFieldOrder(_:firstSeen:typeName:)`` merges
    /// them into, without the fields that no order fits (and the ones after them).
    private static func topologicalOrder(
        _ lists: some Collection<(distro: String, fields: [String])>, firstSeen: [String]
    ) -> [String] {
        let rank = Dictionary(uniqueKeysWithValues: firstSeen.enumerated().map { ($1, $0) })
        var successors: [String: Set<String>] = [:]
        var predecessorCount: [String: Int] = Dictionary(uniqueKeysWithValues: firstSeen.map { ($0, 0) })
        for list in lists {
            for (a, b) in zip(list.fields, list.fields.dropFirst())
            where successors[a, default: []].insert(b).inserted {
                predecessorCount[b, default: 0] += 1
            }
        }
        var merged: [String] = []
        var ready = Set(firstSeen.filter { predecessorCount[$0] == 0 })
        while let next = ready.min(by: { rank[$0]! < rank[$1]! }) {
            ready.remove(next)
            merged.append(next)
            for successor in successors[next] ?? [] {
                predecessorCount[successor]! -= 1
                if predecessorCount[successor] == 0 { ready.insert(successor) }
            }
        }
        return merged
    }

    /// The error for distros whose shared fields cannot be put in one order: the first pair
    /// of fields two distros order differently, at the first of them in the later distro, or,
    /// when no two distros disagree directly, the fields left unordered, at the first of them
    /// in the oldest distro whose order cannot be merged with the older ones.
    private static func reorderError(
        _ lists: [(distro: String, fields: [String])], firstSeen: [String], typeName: String
    ) -> FieldOrderError {
        for (i, earlier) in lists.enumerated() {
            let position = Dictionary(uniqueKeysWithValues: earlier.fields.enumerated().map { ($1, $0) })
            for later in lists[(i + 1)...] {
                let shared = later.fields.filter { position[$0] != nil }
                for (a, b) in zip(shared, shared.dropFirst()) where position[a]! > position[b]! {
                    return FieldOrderError(
                        typeName: typeName, distro: later.distro, field: a,
                        detail:
                            "fields '\(b)', '\(a)' are in a different order in \(later.distro) than in \(earlier.distro)"
                    )
                }
            }
        }
        let merged = topologicalOrder(lists, firstSeen: firstSeen)
        let names = firstSeen.filter { !merged.contains($0) }.map { "'\($0)'" }.joined(separator: ", ")
        // The first distro, in release order, whose order no longer fits with the older ones.
        for end in lists.indices {
            let fields = Set(lists[...end].flatMap(\.fields))
            let fitting = Set(topologicalOrder(lists[...end], firstSeen: firstSeen.filter(fields.contains)))
            if let field = lists[end].fields.first(where: { !fitting.contains($0) }) {
                return FieldOrderError(
                    typeName: typeName, distro: lists[end].distro, field: field,
                    detail: "fields \(names) cannot be put in one order that matches every distribution")
            }
        }
        preconditionFailure("IRBuilder.reorderError: every distro's field order fits")
    }
}

/// Fields of one type that no single order fits in every distribution: shared fields in a
/// different order in two distributions. ``IRBuilder/build(perDistro:kind:)`` throws it as an
/// ``IRBuildError`` with this description; the pipeline reports it at `field` in the IDL file
/// of `distro`.
struct FieldOrderError: Error, CustomStringConvertible {
    /// The type, `<package>/<kind>/<Type>`.
    let typeName: String
    /// The distribution whose field order cannot be merged with an older one's.
    let distro: String
    /// The field of `distro` where its order departs.
    let field: String
    /// What is wrong, without the type name.
    let detail: String

    var description: String { "\(typeName): \(detail)" }
}
