/// A `--distros` value that holds an empty item or a distribution the generator does not know.
public struct DistroAllowListFormatError: Error, Equatable, CustomStringConvertible {
    /// What is wrong with the value, naming the option it was passed to.
    public let description: String

    /// Creates an error with the given message.
    public init(description: String) {
        self.description = description
    }
}

/// The comma-separated list of distributions that `swift-ros2-gen --distros` takes.
public enum DistroAllowList {
    /// Parses a comma-separated list of distribution names, such as `jazzy,lyrical`.
    ///
    /// Every item must be one of ``IRBuilder/distroOrder``, exactly as written there: an empty
    /// item (`jazzy,`), a name with spaces around it (`jazzy, lyrical`) and a capitalized name
    /// (`Jazzy`) are errors.
    ///
    /// - Parameters:
    ///   - raw: the value, e.g. `jazzy,lyrical`.
    ///   - option: the option the value was passed to (`--distros`), used in the error message.
    /// - Returns: the names, in the order given.
    /// - Throws: ``DistroAllowListFormatError`` when an item is empty or names an unknown
    ///   distribution.
    public static func parse(_ raw: String, option: String) throws -> [String] {
        let items = raw.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        for item in items {
            guard !item.isEmpty else {
                throw DistroAllowListFormatError(
                    description: "empty distro in \(option) '\(raw)' (known distros: \(knownDistros))")
            }
            guard IRBuilder.distroOrder.contains(item) else {
                throw DistroAllowListFormatError(
                    description: unknownDistroMessage(item, option: option, value: raw))
            }
        }
        return items
    }

    /// The distributions the generator knows, oldest first, for an error message.
    static var knownDistros: String {
        IRBuilder.distroOrder.joined(separator: ", ")
    }

    /// The message for `distro`, found in `value` of `option`, that is none of ``IRBuilder/distroOrder``.
    static func unknownDistroMessage(_ distro: String, option: String, value: String) -> String {
        "unknown distro '\(distro)' in \(option) '\(value)' (known distros: \(knownDistros))"
    }
}
