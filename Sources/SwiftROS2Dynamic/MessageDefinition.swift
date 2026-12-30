// MessageDefinition.swift
// The text of a type that is known only at run time.

extension DynamicMessageType {
    /// The definition in the `ros2msg` form that MCAP records as a channel's schema: the constants
    /// and the fields, then each message type they reach, once, after a line of 80 `=` and a
    /// `MSG: <package>/<Type>` line.
    ///
    /// It serves every type, also one that no `.msg` file defines: the ``DynamicServiceType/event``
    /// of a service. A field's type is always qualified with its package, and the comments that
    /// remain are those above the constants. Default values are left out, because a recorded
    /// message has all its fields.
    public var messageDefinition: String {
        var text = body
        var seen: Set<String> = [name]
        var pending = Array(nestedTypes.reversed())
        while let next = pending.popLast() {
            guard seen.insert(next.name).inserted else { continue }
            text += String(repeating: "=", count: 80) + "\n"
            text += "MSG: \(DynamicFieldType.message(next).definitionText)\n"
            text += next.body
            pending.append(contentsOf: next.nestedTypes.reversed())
        }
        return text
    }

    /// The constant and field lines, each ending in a newline.
    private var body: String {
        var text = ""
        func add(_ constants: ArraySlice<DynamicConstant>) {
            for constant in constants {
                text += "\(constant.type.definitionText) \(constant.name)=\(constant.value)\n"
            }
        }
        if constantGroups.isEmpty { add(constants[...]) }
        for group in constantGroups {
            // An empty line keeps two runs of constants apart.
            if !text.isEmpty { text += "\n" }
            if !group.comment.isEmpty { text += "# \(group.comment)\n" }
            add(constants[group.constants])
        }
        for field in fields { text += "\(field.type.definitionText) \(field.name)\n" }
        return text
    }

    private var nestedTypes: [DynamicMessageType] { fields.compactMap(\.type.messageType) }
}
