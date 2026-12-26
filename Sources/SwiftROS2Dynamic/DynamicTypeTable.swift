// DynamicTypeTable.swift
// Makes dynamic types out of the flat lists a description or a set of definitions is: nested
// types are found by name, and every limit is checked here.

/// The parts of the types that a description or a set of definitions names.
struct DynamicTypeTable {
    /// A field's type, with a nested message still by its name.
    indirect enum FieldType {
        case plain(DynamicFieldType)
        case message(String)
        case array(FieldType, length: Int)
        case sequence(FieldType, maxLength: Int?)
    }

    struct Field {
        var name: String
        var type: FieldType
        var defaultValue: String?
    }

    struct Entry {
        var fields: [Field]
        var constants: [DynamicConstant] = []
        var constantGroups: [DynamicConstantGroup] = []
    }

    /// rosidl gives a message without fields this one, because an IDL structure needs a member.
    static let placeholderField = "structure_needs_at_least_one_member"

    var entries: [String: Entry] = [:]
    private var resolved: [String: DynamicMessageType] = [:]
    private var open: Set<String> = []

    /// The type named `name` with every type it refers to.
    mutating func type(named name: String, referrer: String? = nil) throws -> DynamicMessageType {
        if let type = resolved[name] { return type }
        guard let entry = entries[name] else { throw DynamicTypeError.missingType(name, referrer: referrer) }
        guard open.insert(name).inserted else { throw DynamicTypeError.recursiveType(name) }
        defer { open.remove(name) }
        guard open.count <= DynamicTypeLimits.depth else { throw DynamicTypeError.tooLarge(name) }

        var fields: [DynamicField] = []
        var minimumSize = 0
        var expandedFieldCount = 0
        var depth = 1
        for field in entry.fields where entry.fields.count > 1 || field.name != Self.placeholderField {
            let type = try resolve(field.type, in: name)
            fields.append(DynamicField(name: field.name, type: type, defaultValue: field.defaultValue))
            minimumSize += type.minimumSize
            expandedFieldCount += 1 + (type.messageType?.expandedFieldCount ?? 0)
            depth = max(depth, 1 + (type.messageType?.depth ?? 0))
            guard minimumSize <= DynamicTypeLimits.minimumSize,
                expandedFieldCount <= DynamicTypeLimits.expandedFields, depth <= DynamicTypeLimits.depth
            else { throw DynamicTypeError.tooLarge(name) }
        }
        let type = DynamicMessageType(
            name: name, fields: fields, constants: entry.constants, constantGroups: entry.constantGroups,
            minimumSize: max(1, minimumSize), expandedFieldCount: expandedFieldCount, depth: depth)
        resolved[name] = type
        return type
    }

    private mutating func resolve(_ type: FieldType, in name: String) throws -> DynamicFieldType {
        switch type {
        case .plain(let type): return type
        case .message(let nested): return .message(try self.type(named: nested, referrer: name))
        case .array(let element, let length):
            // Checked before the size is multiplied, which could overflow.
            guard length <= DynamicTypeLimits.minimumSize else { throw DynamicTypeError.tooLarge(name) }
            return .array(try resolve(element, in: name), length: length)
        case .sequence(let element, let maxLength):
            return .sequence(try resolve(element, in: name), maxLength: maxLength)
        }
    }
}
