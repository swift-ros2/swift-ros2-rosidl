import Foundation

/// A command-line package value that is not of the form `<package>=<path>@<distro>`.
public struct PackageInputFormatError: Error, Equatable, CustomStringConvertible {
    /// What is wrong with the value, naming the option it was passed to.
    public let description: String

    /// Creates an error with the given message.
    public init(description: String) {
        self.description = description
    }
}

extension PackageInput {
    /// Parses a `<package>=<path>@<distro>` command-line value.
    ///
    /// The package name ends at the first `=` and the distribution starts after the last `@`, so
    /// the path may contain `=` and `@` (`pkg_msgs=/work/a@b/pkg_msgs@jazzy` reads `/work/a@b/pkg_msgs`).
    ///
    /// - Parameters:
    ///   - raw: the value, e.g. `std_msgs=/idl/std_msgs@jazzy`.
    ///   - option: the option the value was passed to (`--input`, `--dependency`), used in the
    ///     error message so a malformed value is reported against the option that carried it.
    /// - Throws: ``PackageInputFormatError`` when the `=`, the path or the `@<distro>` part is
    ///   missing, or the distribution is none of ``IRBuilder/distroOrder``.
    public static func parse(_ raw: String, option: String) throws -> PackageInput {
        let eqParts = raw.split(separator: "=", maxSplits: 1).map(String.init)
        guard eqParts.count == 2 else {
            throw PackageInputFormatError(
                description: "malformed \(option) '\(raw)' (expected '<package>=<path>@<distro>')")
        }
        let location = eqParts[1]
        guard let at = location.lastIndex(of: "@"), location.index(after: at) != location.endIndex else {
            throw PackageInputFormatError(description: "malformed \(option) '\(raw)' (missing '@<distro>')")
        }
        let path = String(location[..<at])
        let distro = String(location[location.index(after: at)...])
        guard !path.isEmpty else {
            throw PackageInputFormatError(description: "malformed \(option) '\(raw)' (missing '<path>')")
        }
        guard IRBuilder.distroOrder.contains(distro) else {
            throw PackageInputFormatError(
                description: DistroAllowList.unknownDistroMessage(distro, option: option, value: raw))
        }
        return PackageInput(
            name: eqParts[0], directory: URL(fileURLWithPath: path, isDirectory: true), distro: distro)
    }
}
