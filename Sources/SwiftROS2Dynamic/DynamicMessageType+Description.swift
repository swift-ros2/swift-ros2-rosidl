// DynamicMessageType+Description.swift
// Types from a node's own description (type_description_interfaces) and from generated types.

import SwiftROS2Messages
import TypeDescriptionInterfaces

extension DynamicMessageType {
    /// Makes the type that a node described in answer to
    /// `type_description_interfaces/srv/GetTypeDescription`.
    ///
    /// `sources` are the answer's `type_sources`. A description has no constants, so they are
    /// read from the source text; a source that cannot be read leaves its type without them.
    public init(_ description: TypeDescription, sources: [TypeSource] = []) throws {
        var table = try DynamicTypeTable(description, sources: sources)
        self = try table.type(named: description.typeDescription.typeName)
    }

    /// Makes the type that describes a generated message, as `distro` has it.
    public init(describing type: any ROS2DescribedMessage.Type, distro: ROS2Distro = .jazzy) throws {
        var table = DynamicTypeTable()
        try table.add(type, distro: distro)
        self = try table.type(named: type.rosTypeName)
    }
}

extension DynamicServiceType {
    /// Makes the service type that a node described in answer to
    /// `type_description_interfaces/srv/GetTypeDescription`. `sources` are the answer's
    /// `type_sources`, as for ``DynamicMessageType/init(_:sources:)``.
    public init(_ description: TypeDescription, sources: [TypeSource] = []) throws {
        var table = try DynamicTypeTable(description, sources: sources)
        let name = description.typeDescription.typeName
        // rosidl describes a service as a type of three messages. The third, the event, is not
        // read: ``event`` makes it from the other two.
        guard let request = try table.type(ofField: "request_message", in: name),
            let response = try table.type(ofField: "response_message", in: name)
        else { throw DynamicTypeError.notAService(name) }
        self.init(name: name, request: request, response: response)
    }
}

extension DynamicActionType {
    /// Makes the action type that a node described in answer to
    /// `type_description_interfaces/srv/GetTypeDescription`. `sources` are the answer's
    /// `type_sources`, as for ``DynamicMessageType/init(_:sources:)``.
    public init(_ description: TypeDescription, sources: [TypeSource] = []) throws {
        var table = try DynamicTypeTable(description, sources: sources)
        let name = description.typeDescription.typeName
        // rosidl describes an action as a type of these three, its two services and its feedback
        // message, which are made from the three.
        guard let goal = try table.type(ofField: "goal", in: name),
            let result = try table.type(ofField: "result", in: name),
            let feedback = try table.type(ofField: "feedback", in: name)
        else { throw DynamicTypeError.notAnAction(name) }
        self.init(name: name, goal: goal, result: result, feedback: feedback)
    }
}

extension DynamicTypeTable {
    /// The message type of `field` in the type `name`, or nil where it has no such field.
    fileprivate mutating func type(ofField field: String, in name: String) throws -> DynamicMessageType? {
        guard let field = entries[name]?.fields.first(where: { $0.name == field }), case .message(let type) = field.type
        else { return nil }
        return try self.type(named: type, referrer: name)
    }

    init(_ description: TypeDescription, sources: [TypeSource]) throws {
        self.init()
        for type in [description.typeDescription] + description.referencedTypeDescriptions
        where entries[type.typeName] == nil {
            entries[type.typeName] = Entry(
                fields: try type.fields.map { field in
                    Field(
                        name: field.name, type: try Self.fieldType(field, in: type.typeName),
                        defaultValue: field.defaultValue.isEmpty ? nil : field.defaultValue)
                })
        }
        // A part of a service or an action has a source without text: it is in the text of the whole.
        for source in sources where !source.rawFileContents.isEmpty {
            // rosidl compiles the text into a node without its last newline, but counts it:
            // rmw_cyclonedds_cpp sends as many bytes as were counted, so a NUL ends the text.
            let text = String(source.rawFileContents.prefix { $0 != "\0" })
            guard let parts = try? DefinitionText.parts(of: source.typeName, text: text) else {
                continue
            }
            for (name, part) in parts where entries[name] != nil {
                entries[name]?.constants = part.constants
                entries[name]?.constantGroups = part.constantGroups
            }
        }
    }

    /// The type that a description's numbers stand for. `FieldType.msg` lays them out in blocks
    /// of 48: a single value, a fixed-size array, a bounded sequence, an unbounded one.
    private static func fieldType(_ field: Field_, in type: String) throws -> FieldType {
        let id = Int(field.type.typeId)
        let unsupported = DynamicTypeError.unsupportedField(type: type, field: field.name)
        guard id >= 1, id <= 192 else { throw unsupported }
        let element: FieldType
        switch (id - 1) % 48 + 1 {
        case 1: element = .message(field.type.nestedTypeName)
        case 2: element = .plain(.int8)
        case 3, 13: element = .plain(.uint8)
        case 4: element = .plain(.int16)
        case 5: element = .plain(.uint16)
        case 6: element = .plain(.int32)
        case 7: element = .plain(.uint32)
        case 8: element = .plain(.int64)
        case 9: element = .plain(.uint64)
        case 10: element = .plain(.float32)
        case 11: element = .plain(.float64)
        case 15: element = .plain(.bool)
        case 16: element = .plain(.byte)
        case 17: element = .plain(.string(maxLength: nil))
        case 21: element = .plain(.string(maxLength: Int(clamping: field.type.stringCapacity)))
        default: throw unsupported
        }
        let capacity = Int(clamping: field.type.capacity)
        switch (id - 1) / 48 {
        case 0: return element
        case 1:
            guard capacity > 0 else { throw unsupported }
            return .array(element, length: capacity)
        case 2: return .sequence(element, maxLength: capacity)
        default: return .sequence(element, maxLength: nil)
        }
    }

    /// The generated message `Field`, whose name this type's own ``Field`` hides.
    typealias Field_ = TypeDescriptionInterfaces.Field

    mutating func add(_ type: any ROS2DescribedMessage.Type, distro: ROS2Distro) throws {
        guard entries[type.rosTypeName] == nil else { return }
        var nested: [any ROS2DescribedMessage.Type] = []
        func convert(_ fieldType: ROS2FieldType, field: String) throws -> FieldType {
            switch fieldType {
            case .bool: return .plain(.bool)
            case .byte: return .plain(.byte)
            case .int8: return .plain(.int8)
            case .uint8, .char: return .plain(.uint8)
            case .int16: return .plain(.int16)
            case .uint16: return .plain(.uint16)
            case .int32: return .plain(.int32)
            case .uint32: return .plain(.uint32)
            case .int64: return .plain(.int64)
            case .uint64: return .plain(.uint64)
            case .float32: return .plain(.float32)
            case .float64: return .plain(.float64)
            case .string(let maxLength): return .plain(.string(maxLength: maxLength))
            case .wstring: throw DynamicTypeError.unsupportedField(type: type.rosTypeName, field: field)
            case .message(let message):
                nested.append(message)
                return .message(message.rosTypeName)
            case .array(let element, let length):
                return .array(try convert(element, field: field), length: length)
            case .sequence(let element, let maxLength):
                return .sequence(try convert(element, field: field), maxLength: maxLength)
            }
        }
        entries[type.rosTypeName] = Entry(
            fields: try type.fields.filter { $0.isPresent(in: distro) }.map { field in
                Field(
                    name: field.name, type: try convert(field.type, field: field.name),
                    defaultValue: field.defaultValue.map { DefinitionText.unquoted($0, type: field.type) })
            },
            constants: try type.constants.map { constant in
                guard case .plain(let plain) = try convert(constant.type, field: constant.name) else {
                    throw DynamicTypeError.unsupportedField(type: type.rosTypeName, field: constant.name)
                }
                return DynamicConstant(name: constant.name, type: plain, value: constant.value)
            })
        for message in nested { try add(message, distro: distro) }
    }
}
