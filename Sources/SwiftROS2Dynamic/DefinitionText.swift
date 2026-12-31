// DefinitionText.swift
// Types from the text of .msg, .srv and .action files, read with the generator's parser.

import Foundation
import SwiftROS2Gen
import SwiftROS2Messages

extension DynamicMessageType {
    /// Makes the type `name` from the text of message definitions.
    ///
    /// `definitions` holds the contents of the `.msg`, `.srv` or `.action` file of each type by
    /// its ROS name (`geometry_msgs/msg/Pose`, `std_srvs/srv/SetBool`), with every type that
    /// `name` refers to. A part of a service or an action is named as rosidl names it,
    /// `std_srvs/srv/SetBool_Request` or `nav2_msgs/action/Wait_FeedbackMessage`, and is read from
    /// the text of the whole. What rosidl adds to it, such as
    /// `service_msgs/msg/ServiceEventInfo` in an event, needs no definition.
    public init(named name: String, definitions: [String: String]) throws {
        if let derived = try Self.derived(name, from: definitions) {
            self = derived
            return
        }
        var table = DynamicTypeTable()
        try table.add(definitionsFor: [name], in: definitions)
        self = try table.type(named: name)
    }

    /// Makes the type `name` from the text that a recording has for it: the schema of an MCAP
    /// channel with the encoding `ros2msg`, as rosbag2 and ``messageDefinition`` write it.
    ///
    /// The text is the definition of `name` and then of every type it refers to, each after a line
    /// of `=` and a line like `MSG: geometry_msgs/Pose`. For the events of a service and the
    /// topics of an action rosbag2 writes the text of the `.srv` or `.action` file instead, under
    /// `SRV: ` or `ACTION: `; `name` is the channel's type all the same,
    /// `std_srvs/srv/SetBool_Event`. `builtin_interfaces/msg/Time` and `Duration` may be missing,
    /// as in other readers of such text.
    ///
    /// An empty text is a message without fields. A recording that has no definition says so with
    /// another encoding. IDL (`ros2idl`) is not read.
    public init(named name: String, messageDefinition text: String) throws {
        try self.init(named: name, definitions: DefinitionText.sections(of: text, for: name))
    }

    /// The type `name` where rosidl derives it from the types that a file defines, or nil where a
    /// file or a definition of its own does.
    private static func derived(_ name: String, from definitions: [String: String]) throws -> DynamicMessageType? {
        if definitions[DefinitionText.fileType(of: name)] == nil, definitions[name] != nil { return nil }
        func service(_ suffix: String) throws -> DynamicServiceType? {
            try name.without(suffix: suffix).map { try DynamicServiceType(named: $0, definitions: definitions) }
        }
        switch DefinitionText.split(name)?.kind {
        case "srv":
            return try service(DynamicServiceType.eventSuffix)?.event
        case "action":
            if let action = name.without(suffix: DynamicActionType.feedbackMessageSuffix) {
                return try DynamicActionType(named: action, definitions: definitions).feedbackMessage
            }
            return try service(DynamicServiceType.eventSuffix)?.event ?? service("_Request")?.request
                ?? service("_Response")?.response
        default:
            return nil
        }
    }
}

extension DynamicServiceType {
    /// Makes the service type `name` (`std_srvs/srv/SetBool`) from the text of definitions, as
    /// ``DynamicMessageType/init(named:definitions:)`` does a message type. The two services of an
    /// action (`nav2_msgs/action/Wait_SendGoal`) are read from the action's text.
    public init(named name: String, definitions: [String: String]) throws {
        let kind = DefinitionText.split(name)?.kind
        if kind == "action", let action = name.without(suffix: DynamicActionType.sendGoalSuffix) {
            self = try DynamicActionType(named: action, definitions: definitions).sendGoal
            return
        }
        if kind == "action", let action = name.without(suffix: DynamicActionType.getResultSuffix) {
            self = try DynamicActionType(named: action, definitions: definitions).getResult
            return
        }
        guard kind == "srv" else { throw DynamicTypeError.notAService(name) }
        var table = DynamicTypeTable()
        let parts = (request: name + "_Request", response: name + "_Response")
        try table.add(definitionsFor: [parts.request, parts.response], in: definitions)
        self.init(
            name: name, request: try table.type(named: parts.request, referrer: name),
            response: try table.type(named: parts.response, referrer: name))
    }
}

extension DynamicActionType {
    /// Makes the action type `name` (`nav2_msgs/action/Wait`) from the text of definitions, as
    /// ``DynamicMessageType/init(named:definitions:)`` does a message type.
    public init(named name: String, definitions: [String: String]) throws {
        guard DefinitionText.split(name)?.kind == "action" else { throw DynamicTypeError.notAnAction(name) }
        var table = DynamicTypeTable()
        let parts = (goal: name + "_Goal", result: name + "_Result", feedback: name + "_Feedback")
        try table.add(definitionsFor: [parts.goal, parts.result, parts.feedback], in: definitions)
        self.init(
            name: name, goal: try table.type(named: parts.goal, referrer: name),
            result: try table.type(named: parts.result, referrer: name),
            feedback: try table.type(named: parts.feedback, referrer: name))
    }
}

extension String {
    /// The string before `suffix`, or nil where it does not end in it.
    fileprivate func without(suffix: String) -> String? {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : nil
    }
}

extension DynamicTypeTable {
    /// Adds the entries of `names` and of every type they refer to. A type without a definition
    /// is left out: ``type(named:referrer:)`` says who misses it.
    mutating func add(definitionsFor names: [String], in definitions: [String: String]) throws {
        var pending = names
        while let name = pending.popLast() {
            guard entries[name] == nil else { continue }
            // The file comes first: a node lists its parts too, without a text.
            let whole = DefinitionText.fileType(of: name)
            let file = definitions[whole] == nil ? name : whole
            guard let text = definitions[file] else { continue }
            for (part, entry) in try DefinitionText.parts(of: file, text: text) where entries[part] == nil {
                entries[part] = entry
                for field in entry.fields {
                    if let nested = field.type.messageName { pending.append(nested) }
                }
            }
        }
    }
}

extension DynamicTypeTable.FieldType {
    /// The name of the message a value is or holds, or nil.
    var messageName: String? {
        switch self {
        case .plain: return nil
        case .message(let name): return name
        case .array(let element, _), .sequence(let element, _): return element.messageName
        }
    }
}

/// The text of a `.msg`, `.srv` or `.action` file.
enum DefinitionText {
    /// `std_srvs/srv/SetBool` in its three parts, or nil for another form.
    static func split(_ name: String) -> (package: String, kind: String, type: String)? {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, !parts.contains("") else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    /// What rosidl appends to the name of a service for the messages it makes of it.
    private static let serviceParts = ["_Request", "_Response", DynamicServiceType.eventSuffix]

    /// What rosidl appends to the name of an action for the messages it makes of it.
    private static let actionParts =
        ["_Goal", "_Result", "_Feedback", DynamicActionType.feedbackMessageSuffix]
        + serviceParts.flatMap { [DynamicActionType.sendGoalSuffix + $0, DynamicActionType.getResultSuffix + $0] }

    /// The type whose file `name` comes from: the service or the action that it is a part of, else
    /// `name`.
    static func fileType(of name: String) -> String {
        let kind = split(name)?.kind
        let suffixes = kind == "srv" ? serviceParts : kind == "action" ? actionParts : []
        return suffixes.lazy.compactMap { name.without(suffix: $0) }.first ?? name
    }

    /// The ROS name of the message that a definition calls `package/type`: of the kind `msg`, but
    /// for a part of a service or an action, which only ``DynamicMessageType/messageDefinition``
    /// refers to. No other type has an underscore in its name.
    private static func messageName(_ package: String, _ type: String) -> String {
        func isPart(_ suffixes: [String]) -> Bool { suffixes.contains { type.hasSuffix($0) } }
        return "\(package)/\(isPart(actionParts) ? "action" : isPart(serviceParts) ? "srv" : "msg")/\(type)"
    }

    /// The definitions in `text`, a recorded definition of `name`, by the ROS name of their type.
    static func sections(of text: String, for name: String) -> [String: String] {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
        var sections: [(name: String?, lines: [Substring])] = [(name, [])]
        var isHeader = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // No line of a definition starts with "=".
            if line.hasPrefix("==") {
                isHeader = true
            } else if isHeader {
                sections.append((typeName(inHeader: line), []))
                isHeader = false
            } else {
                sections[sections.count - 1].lines.append(line)
            }
        }
        // rosbag2 starts with the header of a .srv or .action file: `name` has no text of its own.
        if sections.count > 1, sections[0].lines.joined().allSatisfy(\.isWhitespace) { sections.removeFirst() }
        let time = "int32 sec\nuint32 nanosec\n"
        var definitions = ["builtin_interfaces/msg/Time": time, "builtin_interfaces/msg/Duration": time]
        for case (let name?, let lines) in sections.reversed() {
            definitions[name] = lines.joined(separator: "\n")
        }
        return definitions
    }

    /// `geometry_msgs/msg/Pose` for `MSG: geometry_msgs/Pose` and `std_srvs/srv/SetBool` for
    /// `SRV: std_srvs/srv/SetBool`, or nil for a definition that is not read (`IDL: `).
    private static func typeName(inHeader line: Substring) -> String? {
        let words = line.split(whereSeparator: \.isWhitespace)
        guard words.count == 2, ["MSG:", "SRV:", "ACTION:"].contains(words[0]) else { return nil }
        let parts = words[1].split(separator: "/").map(String.init)
        return parts.count == 2 ? messageName(parts[0], parts[1]) : String(words[1])
    }

    /// The types that `text`, the file of `name`, defines: the message, a service's request and
    /// response, or an action's goal, result and feedback.
    static func parts(of name: String, text: String) throws -> [(String, DynamicTypeTable.Entry)] {
        guard let (package, kind, type) = split(name) else {
            throw DynamicTypeError.invalidDefinition(type: name, reason: "not a name of the form package/msg/Type")
        }
        // The parser counts lines after the same replacement.
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        do {
            switch kind {
            case _ where kind == "msg" || messageName(package, type) == name:
                let file = try Parser.parseMessage(source: text, file: name, package: package, typeName: type)
                return [(name, entry(file, lines: lines))]
            case "srv":
                let file = try Parser.parseService(source: text, file: name, package: package, typeName: type)
                return [
                    (name + "_Request", entry(file.request, lines: lines)),
                    (name + "_Response", entry(file.response, lines: lines)),
                ]
            case "action":
                let file = try Parser.parseAction(source: text, file: name, package: package, typeName: type)
                return [
                    (name + "_Goal", entry(file.goal, lines: lines)),
                    (name + "_Result", entry(file.result, lines: lines)),
                    (name + "_Feedback", entry(file.feedback, lines: lines)),
                ]
            default:
                throw DynamicTypeError.invalidDefinition(type: name, reason: "'\(kind)' files are not read")
            }
        } catch let error as ParseError {
            throw DynamicTypeError.invalidDefinition(type: name, reason: "line \(error.line): \(error.message)")
        }
    }

    private static func entry(_ file: IDLFile, lines: [Substring]) -> DynamicTypeTable.Entry {
        DynamicTypeTable.Entry(
            fields: file.fields.map { field in
                DynamicTypeTable.Field(
                    name: field.name, type: fieldType(field.type, package: file.package),
                    defaultValue: field.defaultExpression.map { unquoted($0, isString: field.type.isString) })
            },
            constants: file.constants.map {
                DynamicConstant(name: $0.name, type: plain($0.type), value: $0.value)
            },
            constantGroups: groups(file.constants, lines: lines))
    }

    private static func fieldType(_ type: IDLFieldType, package: String) -> DynamicTypeTable.FieldType {
        switch type {
        case .primitive(let primitive): return .plain(plain(primitive))
        case .boundedString(_, let upperBound): return .plain(.string(maxLength: upperBound))
        case .nested(let other, let name): return .message(messageName(other ?? package, name))
        case .array(let element, let length):
            return .array(fieldType(element, package: package), length: length)
        case .sequence(let element, let upperBound):
            return .sequence(fieldType(element, package: package), maxLength: upperBound)
        }
    }

    private static func plain(_ type: PrimitiveType) -> DynamicFieldType {
        switch type {
        case .bool: return .bool
        case .byte: return .byte
        case .int8: return .int8
        case .uint8, .char: return .uint8
        case .int16: return .int16
        case .uint16: return .uint16
        case .int32: return .int32
        case .uint32: return .uint32
        case .int64: return .int64
        case .uint64: return .uint64
        case .float32: return .float32
        case .float64: return .float64
        // The parser refuses a wstring, whose bytes differ among the middlewares.
        case .string, .wstring: return .string(maxLength: nil)
        }
    }

    /// The runs of `constants` on consecutive lines, each with the comment lines right above it.
    private static func groups(_ constants: [IDLConstant], lines: [Substring]) -> [DynamicConstantGroup] {
        var groups: [DynamicConstantGroup] = []
        var start = 0
        for index in constants.indices {
            let next = index + 1
            if next < constants.count, constants[next].sourceLine == constants[index].sourceLine + 1 { continue }
            var comment: [String] = []
            // `sourceLine` counts from 1: the line above the first constant is two back.
            var above = constants[start].sourceLine - 2
            while lines.indices.contains(above) {
                let line = lines[above].trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix("#") else { break }
                comment.insert(
                    line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces), at: 0)
                above -= 1
            }
            groups.append(
                DynamicConstantGroup(
                    comment: comment.filter { !$0.isEmpty }.joined(separator: " "), constants: start..<next))
            start = next
        }
        return groups
    }

    /// A default value without the quotes a `.msg` file puts around a string, as a node's
    /// description has it.
    static func unquoted(_ text: String, type: ROS2FieldType) -> String {
        if case .string = type { return unquoted(text, isString: true) }
        return text
    }

    private static func unquoted(_ text: String, isString: Bool) -> String {
        guard isString else { return text }
        return DefaultText.unquoted(text) ?? text
    }
}

extension IDLFieldType {
    fileprivate var isString: Bool {
        switch self {
        case .primitive(.string), .boundedString: return true
        default: return false
        }
    }
}
