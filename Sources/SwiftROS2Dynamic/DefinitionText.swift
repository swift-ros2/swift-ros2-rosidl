// DefinitionText.swift
// Types from the text of .msg and .srv files, read with the generator's parser.

import Foundation
import SwiftROS2Gen
import SwiftROS2Messages

extension DynamicMessageType {
    /// Makes the type `name` from the text of message definitions.
    ///
    /// `definitions` holds the contents of the `.msg` or `.srv` file of each type by its ROS
    /// name (`geometry_msgs/msg/Pose`, `std_srvs/srv/SetBool`), with every type that `name`
    /// refers to. A request, a response or an event is named as rosidl names it,
    /// `std_srvs/srv/SetBool_Request`, and is read from its service's text. An event needs no
    /// definition of `service_msgs/msg/ServiceEventInfo`.
    public init(named name: String, definitions: [String: String]) throws {
        if DefinitionText.split(name)?.kind == "srv", name.hasSuffix(DynamicServiceType.eventSuffix) {
            let service = String(name.dropLast(DynamicServiceType.eventSuffix.count))
            self = try DynamicServiceType(named: service, definitions: definitions).event
            return
        }
        var table = DynamicTypeTable()
        try table.add(definitionsFor: [name], in: definitions)
        self = try table.type(named: name)
    }
}

extension DynamicServiceType {
    /// Makes the service type `name` (`std_srvs/srv/SetBool`) from the text of definitions, as
    /// ``DynamicMessageType/init(named:definitions:)`` does a message type.
    public init(named name: String, definitions: [String: String]) throws {
        guard DefinitionText.split(name)?.kind == "srv" else { throw DynamicTypeError.notAService(name) }
        var table = DynamicTypeTable()
        let parts = (request: name + "_Request", response: name + "_Response")
        try table.add(definitionsFor: [parts.request, parts.response], in: definitions)
        self.init(
            name: name, request: try table.type(named: parts.request, referrer: name),
            response: try table.type(named: parts.response, referrer: name))
    }
}

extension DynamicTypeTable {
    /// Adds the entries of `names` and of every type they refer to. A type without a definition
    /// is left out: ``type(named:referrer:)`` says who misses it.
    mutating func add(definitionsFor names: [String], in definitions: [String: String]) throws {
        var pending = names
        while let name = pending.popLast() {
            guard entries[name] == nil else { continue }
            let file = DefinitionText.fileType(of: name)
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

/// The text of a `.msg` or `.srv` file.
enum DefinitionText {
    /// `std_srvs/srv/SetBool` in its three parts, or nil for another form.
    static func split(_ name: String) -> (package: String, kind: String, type: String)? {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, !parts.contains("") else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    /// The type whose file defines `name`: the service of a request or a response, else `name`.
    static func fileType(of name: String) -> String {
        guard split(name)?.kind == "srv" else { return name }
        for suffix in ["_Request", "_Response"] where name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    /// The types that `text`, the file of `name`, defines: the message, or a service's request
    /// and response.
    static func parts(of name: String, text: String) throws -> [(String, DynamicTypeTable.Entry)] {
        guard let (package, kind, type) = split(name) else {
            throw DynamicTypeError.invalidDefinition(type: name, reason: "not a name of the form package/msg/Type")
        }
        // The parser counts lines after the same replacement.
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        do {
            switch kind {
            case "msg":
                let file = try Parser.parseMessage(source: text, file: name, package: package, typeName: type)
                return [(name, entry(file, lines: lines))]
            case "srv":
                let file = try Parser.parseService(source: text, file: name, package: package, typeName: type)
                return [
                    (name + "_Request", entry(file.request, lines: lines)),
                    (name + "_Response", entry(file.response, lines: lines)),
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
        case .nested(let other, let name): return .message("\(other ?? package)/msg/\(name)")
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
