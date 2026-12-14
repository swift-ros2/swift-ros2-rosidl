import Testing

@testable import SwiftROS2Gen

@Suite("--distros parsing")
struct DistroAllowListParsingTests {
    @Test("a list of known distros is read in the order given")
    func knownDistros() throws {
        #expect(try DistroAllowList.parse("lyrical,jazzy", option: "--distros") == ["lyrical", "jazzy"])
        #expect(try DistroAllowList.parse("rolling", option: "--distros") == ["rolling"])
    }

    @Test("every supported distro is accepted alone", arguments: IRBuilder.distroOrder)
    func eachKnownDistro(distro: String) throws {
        #expect(try DistroAllowList.parse(distro, option: "--distros") == [distro])
    }

    @Test(
        "an unknown distro names the option, the value and the known distros",
        arguments: [
            ("jazy", "jazy"), ("jazzy,Lyrical", "Lyrical"), ("jazzy, lyrical", " lyrical"),
        ])
    func unknownDistro(raw: String, distro: String) {
        #expect(
            throws: DistroAllowListFormatError(
                description:
                    "unknown distro '\(distro)' in --distros '\(raw)' (known distros: humble, jazzy, kilted, lyrical, rolling)"
            )
        ) {
            try DistroAllowList.parse(raw, option: "--distros")
        }
    }

    @Test("an empty item is an error", arguments: ["", "jazzy,", ",jazzy", "jazzy,,lyrical"])
    func emptyItem(raw: String) {
        #expect(
            throws: DistroAllowListFormatError(
                description:
                    "empty distro in --distros '\(raw)' (known distros: humble, jazzy, kilted, lyrical, rolling)")
        ) {
            try DistroAllowList.parse(raw, option: "--distros")
        }
    }
}
