import Foundation
import Testing

@testable import SwiftROS2Gen

@Suite("Oracle samples")
struct OracleSampleEmitterTests {
    @Test("primitive samples are fixed non-default values")
    func primitives() {
        #expect(OracleSampleEmitter.sampleExpression(.primitive(.bool), nestedNameOverrides: [:]) == "true")
        #expect(OracleSampleEmitter.sampleExpression(.primitive(.int32), nestedNameOverrides: [:]) == "-70000")
        #expect(OracleSampleEmitter.sampleExpression(.primitive(.float64), nestedNameOverrides: [:]) == "-2.25")
        #expect(OracleSampleEmitter.sampleExpression(.primitive(.string), nestedNameOverrides: [:]) == "\"swift-ros2\"")
    }

    @Test("bounded strings and sequences stay within their bounds")
    func bounds() {
        #expect(
            OracleSampleEmitter.sampleExpression(.boundedString(isWide: false, upperBound: 4), nestedNameOverrides: [:])
                == "\"swif\"")
        #expect(
            OracleSampleEmitter.sampleExpression(
                .sequence(element: .primitive(.uint8), upperBound: 1), nestedNameOverrides: [:]) == "[7]")
        #expect(
            OracleSampleEmitter.sampleExpression(
                .sequence(element: .primitive(.uint8), upperBound: 0), nestedNameOverrides: [:]) == "[]")
        #expect(
            OracleSampleEmitter.sampleExpression(
                .sequence(element: .primitive(.uint8), upperBound: nil), nestedNameOverrides: [:]) == "[7, 7]")
        #expect(
            OracleSampleEmitter.sampleExpression(
                .array(element: .primitive(.float64), length: 3), nestedNameOverrides: [:])
                == "Array(repeating: -2.25, count: 3)")
    }

    @Test("nested types call their own sample, honoring name overrides")
    func nested() {
        #expect(
            OracleSampleEmitter.sampleExpression(
                .nested(package: "unique_identifier_msgs", typeName: "UUID"),
                nestedNameOverrides: Pipeline.defaultSwiftNameOverrides)
                == "UniqueIdentifierUUID.oracleSample()")
    }

    @Test("extension sets every field")
    func extensionSetsFields() {
        let ir = MessageIR(
            package: "builtin_interfaces", typeName: "Time",
            fields: [
                FieldIR(ros2Name: "sec", swiftName: "sec", type: .primitive(.int32), availability: .all),
                FieldIR(ros2Name: "nanosec", swiftName: "nanosec", type: .primitive(.uint32), availability: .all),
            ],
            perDistroHashes: ["jazzy": "RIHS01_x"])
        let out = OracleSampleEmitter.emitExtension(ir, structName: "Time", nestedNameOverrides: [:])
        #expect(out.contains("extension Time {"))
        #expect(out.contains("var value = Time()"))
        #expect(out.contains("value.sec = -70000"))
        #expect(out.contains("value.nanosec = 70000"))
    }

    @Test("a sequence whose sample does not fit a line has one element per line")
    func longSequence() {
        let ir = MessageIR(
            package: "type_description_interfaces", typeName: "TypeDescription",
            fields: [
                FieldIR(
                    ros2Name: "referenced_type_descriptions", swiftName: "referencedTypeDescriptions",
                    type: .sequence(
                        element: .nested(package: "type_description_interfaces", typeName: "IndividualTypeDescription"),
                        upperBound: nil),
                    availability: .all)
            ],
            perDistroHashes: ["jazzy": "RIHS01_x"])
        let out = OracleSampleEmitter.emitExtension(ir, structName: "TypeDescription", nestedNameOverrides: [:])
        #expect(
            out.contains(
                """
                        value.referencedTypeDescriptions = [
                            IndividualTypeDescription.oracleSample(),
                            IndividualTypeDescription.oracleSample(),
                        ]

                """))
    }

    @Test("pipeline writes one file per package plus the registry")
    func pipelineFiles() throws {
        let dir = try #require(
            Bundle.module.url(forResource: "builtin_interfaces", withExtension: nil, subdirectory: "Resources/IDL"))
        let files = try Pipeline.generateOracleSamples([
            .init(input: PackageInput(name: "builtin_interfaces", directory: dir))
        ])
        #expect(files.map(\.relativePath) == ["OracleSamples+BuiltinInterfaces.swift", "OracleSamples.swift"])
        let registry = try #require(files.last)
        #expect(registry.contents.contains("rosName: \"builtin_interfaces/msg/Time\""))
        #expect(registry.contents.contains("encode: { try oracleEncode(Time.oracleSample(), $0) }"))
        #expect(registry.contents.contains("reencode: { try oracleReencode(Time.self, $0, $1) }"))
        #expect(registry.contents.contains("\nimport BuiltinInterfaces\n"))
    }

    @Test("samples(for:) encodes with that distribution's schema")
    func samplesForDistroUseItsSchema() throws {
        let fixture = try MultiDistroFixture(MultiDistroFixture.modernVarying)
        defer { fixture.remove() }
        let registry = try #require(
            try Pipeline.generateOracleSamples(fixture.runs).first { $0.relativePath == "OracleSamples.swift" }
        ).contents
        // The requested distribution picks the codecs (Rolling's guards give it Lyrical's shape);
        // its stand-in only picks the types.
        #expect(
            registry.contains(
                """
                        let source = distro == "rolling" && !distributions.contains("rolling") ? "lyrical" : distro
                        guard distributions.contains(source) else { return nil }
                        let schema = ROS2Distro(rawValue: distro)
                        return types.filter { $0.distributions.contains(source) }.map { $0.sample(schema: schema) }
                """))
        #expect(registry.contains("static let all: [OracleSample] = types.map { $0.sample(schema: nil) }"))
        #expect(registry.contains("let encoder = schema.map { CDREncoder(distro: $0) } ?? CDREncoder()"))
        #expect(
            registry.contains(
                "let decoder = try schema.map { try CDRDecoder(data: data, distro: $0) } ?? CDRDecoder(data: data)"))
        #expect(registry.contains("return try oracleEncode(T(from: decoder), schema)"))
        #expect(registry.contains("encode: { try oracleEncode(ModernVarying.oracleSample(), $0) },"))
        #expect(registry.contains("\nimport SwiftROS2Messages\n"))
    }

    @Test("dependency types get an extension only when an emitted type reaches them")
    func dependencySamplesFollowReachability() throws {
        func dir(_ name: String) throws -> URL {
            try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Resources/IDL"))
        }
        let builtin = Pipeline.PackageRun(
            input: PackageInput(name: "builtin_interfaces", directory: try dir("builtin_interfaces")), emit: false)

        let withHeader = try Pipeline.generateOracleSamples([
            .init(input: PackageInput(name: "std_msgs", directory: try dir("std_msgs_with_header"))), builtin,
        ])
        #expect(
            withHeader.map(\.relativePath)
                == ["OracleSamples+StdMsgs.swift", "OracleSamples_Dependencies.swift", "OracleSamples.swift"])
        let dependencies = try #require(withHeader.first { $0.relativePath == "OracleSamples_Dependencies.swift" })
        #expect(dependencies.contents.contains("extension Time {"))
        #expect(!dependencies.contents.contains("extension DurationMsg {"))
        let registry = try #require(withHeader.last)
        #expect(!registry.contents.contains("rosName: \"builtin_interfaces/"))

        let primitives = try Pipeline.generateOracleSamples([
            .init(input: PackageInput(name: "std_msgs", directory: try dir("std_msgs_primitives"))), builtin,
        ])
        #expect(primitives.map(\.relativePath) == ["OracleSamples+StdMsgs.swift", "OracleSamples.swift"])
        #expect(!primitives.contains { $0.contents.contains("import BuiltinInterfaces") })
    }

    @Test("the dependency extensions file cannot collide with a package called `dependencies`")
    func dependencyFileNameIsCollisionFree() throws {
        func dir(_ name: String) throws -> URL {
            try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Resources/IDL"))
        }
        // A ROS package literally named `dependencies` PascalCases to the module `Dependencies`.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let packageDir = root.appendingPathComponent("dependencies")
        try FileManager.default.createDirectory(
            at: packageDir.appendingPathComponent("msg"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: try dir("std_msgs_with_header").appendingPathComponent("msg/Header.msg"),
            to: packageDir.appendingPathComponent("msg/Header.msg"))

        let files = try Pipeline.generateOracleSamples([
            .init(input: PackageInput(name: "dependencies", directory: packageDir)),
            .init(
                input: PackageInput(name: "builtin_interfaces", directory: try dir("builtin_interfaces")),
                emit: false),
        ])
        let paths = files.map(\.relativePath)
        #expect(Set(paths).count == paths.count)
        #expect(
            paths
                == ["OracleSamples+Dependencies.swift", "OracleSamples_Dependencies.swift", "OracleSamples.swift"])
        let own = try #require(files.first { $0.relativePath == "OracleSamples+Dependencies.swift" })
        let reached = try #require(files.first { $0.relativePath == "OracleSamples_Dependencies.swift" })
        #expect(own.contents.contains("extension Header {"))
        #expect(!own.contents.contains("extension Time {"))
        #expect(reached.contents.contains("extension Time {"))
    }
}
