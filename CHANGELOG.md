# Changelog

## Unreleased

### Fixed

- A type that a node on `rmw_cyclonedds_cpp` described has its constants. The node ends the text of
  a definition with a NUL, which made the text unreadable and left the type without them.

## 1.6.0

`SwiftROS2Dynamic` knows actions, the events of services and the definitions in a recording, so a
tool can record a robot's service calls and action goals and read a rosbag2 file whose types it
was not built with. The wire bytes, the type hashes and the generated code of existing types do not
change.

### Added

- `DynamicServiceType.event`, the type of a service's events (`std_srvs/srv/SetBool_Event`), and
  `encodeEvent(_:request:response:)`, which writes one around a serialized request or response.
  `DynamicMessageType(named:definitions:)` takes the name of an event too and reads it from the
  text of its service.
- `DynamicServiceType(describing:distro:)`, from a generated service.
- `DynamicActionType`, an action's goal, result and feedback, with what rosidl makes of them: the
  services `sendGoal` and `getResult`, with their events, and `feedbackMessage`. It is made from a
  node's description, from the text of a `.action` file or from a generated action, and every
  part has its name in `DynamicMessageType(named:definitions:)` and
  `DynamicServiceType(named:definitions:)` too (`nav2_msgs/action/Wait_FeedbackMessage`).
- `DynamicMessageType(named:messageDefinition:)`, from the text that a recording has for a type:
  the `ros2msg` schema of an MCAP channel, as rosbag2 writes it for a topic, for the events of a
  service and for the topics of an action.
- `DynamicMessageType.messageDefinition`, the definition with its dependencies in the `ros2msg`
  form that MCAP records.
- `ServiceMsgs`, the generated `service_msgs` package of Jazzy and later: `ServiceEventInfo`.

## 1.5.0

`SwiftROS2Dynamic` reads and writes messages of types that are known only at run time, so a tool
can show a topic of any package without a generated type for it. `TypeDescriptionInterfaces` is the
service with which a node of Jazzy and later describes its types. The wire bytes, the type hashes
and the generated code of existing types do not change.

### Added

- `SwiftROS2Dynamic`, a module that reads and writes messages of types that are known only at run
  time. `DynamicMessageType` and `DynamicServiceType` are made from a node's description of its
  types, from the text of `.msg` and `.srv` files or from a generated type. `DynamicMessage` reads a
  serialized message along one, and `DynamicMessageType.encode(_:)` writes one.
- `TypeDescriptionInterfaces`, the generated `type_description_interfaces` package of Jazzy and
  later: `TypeDescription`, `TypeSource` and the `GetTypeDescriptionSrv` that every node answers.

### Fixed

- `Scripts/cdr-oracle.py` finds the padding of a message with a bounded string (`string<=N`). It
  failed on the name that rclpy gives such a field (`string<22>`).
- `--emit-oracle-samples` writes a sequence that does not fit in 120 columns with one element per
  line, as `swift format lint` wants it.

## 1.4.0

`CDRDecoder` reads a string of more than 64 KiB, so a message that carries one arrives: a robot's
URDF on `/robot_description`, JSON in a `String`. `swift-ros2-gen` rejects a distribution it does
not know, where 1.3.0 took a misspelled one without a word, and a package path may contain `@`.
`DistroAllowList` is new in `SwiftROS2Gen`. The wire bytes, the type hashes and the generated
code do not change.

### Added

- `DistroAllowList.parse(_:option:)` and `DistroAllowListFormatError` in `SwiftROS2Gen`: the
  comma-separated list of distributions that `swift-ros2-gen --distros` takes, checked as the
  command checks it.

### Fixed

- `swift-ros2-gen` rejects a distribution it does not know (#57, #63). A misspelled distribution
  in `--input` or `--dependency` (`@jazy`) was taken without a word, and `--distros` ignored an
  unknown name or an empty item (`jazzy,`). Each is now an error that names the option, the
  whole value and the known distributions:
  `unknown distro 'jazy' in --input 'demo_msgs=idl/demo_msgs@jazy' (known distros: humble,
  jazzy, kilted, lyrical, rolling)`. This is stricter than 1.3.0: such a command exited 0 and
  now fails, and `PackageInput.parse(_:option:)` throws for an unknown distribution.
- A package path may contain `@`. The distribution of a `<package>=<path>@<distro>` value is
  what follows the last `@`, not the first: `pkg_msgs=/work/a@b/pkg_msgs@jazzy` looked for the
  package in `/work/a`. A value without a path (`pkg_msgs=@jazzy`) says that the path is missing.
- `CDRDecoder` reads a string of more than 64 KiB. `CDRDecoder.maxStringLength` was 64 KiB and a
  longer string threw `CDRDecodingError.stringTooLarge`, so a subscriber dropped every message
  that carried one: a robot's URDF on `/robot_description` (one `std_msgs/msg/String`, often
  hundreds of kilobytes), JSON in a `String`, a `robot_description` parameter. The cap is now
  that of a byte sequence, `CDRDecoder.maxByteSequenceLength` (256 MiB). The smaller cap
  protected nothing: a string is sliced out of the bytes that have arrived, after the check
  that they are all there, and nothing is reserved from its length prefix. A bounded string
  (`string<=N`) keeps its own bound, and one whose bound is above 64 KiB is now read up to it.
  `CDREncoder` wrote such strings all along; the wire bytes and the generated code do not
  change.

## 1.3.0

Generated types describe themselves: every message, service request and response, and action
part conforms to `ROS2DescribedMessage` (its ROS fields with their types and defaults, its
constants, a field's value without reflection, and its `ros2msg` definition), and
`swift-ros2-gen --emit-type-lists` lists a package's message types. Arrays and sequences of
fixed-width primitives are written and read in one pass, and a sequence field keeps its
default value. The wire bytes and the type hashes do not change.

### Added

- `ROS2DescribedMessage` in `SwiftROS2Messages`. Every generated message, service request and
  response, and action part conforms: `rosTypeName`; `fields`, each field's ROS name
  (`angle_min`), `ROS2FieldType`, default value and the distributions that have it; `constants`;
  `value(ofFieldAt:)` and `value(ofField:)`, a field of a message as a `ROS2FieldValue` without
  reflection (an array as a `ROS2ArrayValue` that reads its elements in place); and
  `messageDefinition(for:)`, the definition of one distribution with every message type it
  reaches, in the `ros2msg` form that rosbag2 and MCAP store as a channel's schema.
- `swift-ros2-gen --emit-type-lists` writes `<Package>MessageTypes.swift` per emitted package,
  an enum whose `all` lists the package's message types sorted by ROS type name. The build
  plugin does not pass it.
- `CDRDecoder.read<T>Array(count:)` for `bool`, `int8`, `uint8`, `int16`, `uint16`, `int32`,
  `uint32`, `int64` and `uint64` (`float32` and `float64` had one), and
  `readByteSequenceCount()`, the length of a `uint8[]` with the byte-sequence cap of
  `readUInt8Sequence()`; `CDREncoder.write<T>Array(_:)` for all eleven. They align once, before
  the first element, check the whole length before allocating, and copy the elements in one
  pass on a little-endian host; an empty array writes and reads nothing, not even padding.

### Changed

- Generated code writes and reads an array or sequence of fixed-width primitives with one of
  these calls instead of a call per element. On x86-64 Linux (release build), a 4000×4000
  `nav_msgs/OccupancyGrid` decodes in 1.4 ms instead of 51 ms and encodes in 1.3 ms instead of
  670 ms, a 640×480 `rgb8` `sensor_msgs/Image` decodes in 27 µs instead of 90 µs, a 1440-point
  `sensor_msgs/LaserScan` in 0.6 µs instead of 16 µs, and an `Imu` encodes in 1.3 µs instead of
  2.5 µs. A `uint8[]` is read into its array with one copy instead of two. Strings, bounded
  strings and nested messages keep the loop. The wire bytes do not change. The existing
  `readFloat64Array`, `readFloat32Array`, the typed sequence helpers and their writers use the
  same path.

### Fixed

- A sequence field keeps its default value, as rosidl does (#56): `int32[] values [1, 2, 3]`
  generates `values: [Int32] = [1, 2, 3]` instead of `[]`, and the field's description carries
  it. A bounded sequence's default may not hold more elements than its bound. A comma inside a
  quoted string item of an array or sequence default no longer splits it, and an empty item
  (`[1, , 2]`) is an error. Type hashes do not change.

## 1.2.0

Actions and services whose IDL differs between distributions are merged across them, as
messages already were, on one merge path with one error format; an action's goal, result and
feedback have their constants. Messages and services that are the same in every distribution
generate as in 1.1.1, and so do actions that have no constants; the runtime modules do not
change.

### Added

- Actions whose `.action` differs between distributions, such as
  `nav2_msgs/action/NavigateToPose`; they were rejected. Their goal, result and feedback are
  merged like messages: a field that only some distributions have is written and read only for
  them, and the constants are those of every distribution. The five wrappers are shared, and
  `typeInfo(for:)` returns each distribution's hashes of the parts, the wrappers and the
  SendGoal and GetResult services, as rosidl computes them from that distribution's `.action`.
  New `IRBuilder.build(perDistro:)` overload for `[String: IDLAction]`.
- Services whose `.srv` differs between distributions, such as `nav2_msgs/srv/IsPathValid`,
  whose request gains fields in Kilted and Lyrical and whose response gains `success` in
  Lyrical; they were rejected. The request and the response are merged like messages: a field
  that only some distributions have is written and read only for them, and the constants are
  those of every distribution. `<Name>Srv.typeInfo(for:)` returns each distribution's request,
  response and service hashes, as rosidl computes them from that distribution's `.srv`, and
  `--verify-hashes` checks the service's event type on each distribution too.

### Changed

- An action whose goal, result or feedback field changes type between distributions is
  reported at that field's line in the `.action` of the first distribution that changes it,
  with the type of every distribution (`action 'J' cannot be merged across distributions: goal
  field 'g' changes type: int32 in [jazzy], int64 in [lyrical]`).
- Messages, services and actions are merged across distributions on one path, and every type
  that cannot be merged is reported in the format above: at the line of the `.msg`, `.srv` or
  `.action` of the distribution that introduces the problem, with the type, its part and, for a
  field that changes type, its type in every distribution. This covers a message field that
  changes type (a bare `IRMergeError` that named no file), shared fields in a different order,
  and a field that skips a distribution (`GeneratorError.modernDistroDivergence`, which the
  pipeline no longer throws). A `.srv` whose parts parse to the same IDL apart from comments and
  layout is no longer rejected and generates as the oldest distribution's `.srv`, and an invalid
  default or constant in a `.srv` names the file's path, as in a `.msg` or `.action`. A type that
  is the same in every distribution is decided on the parsed IDL, never on a float comparison, so
  a `nan` default is the same as itself and `0.0` differs from `-0.0`.
  Services and actions now use the union of the runs' `--types` lists, as messages already did;
  only programmatic callers that pass a different list per run are affected, and a run with
  `nil` adds nothing to the union, as for messages.

### Fixed

- A generated action has the constants of its goal, result and feedback (for example
  `FollowJointTrajectoryAction.Result.INVALID_GOAL` of
  `control_msgs/action/FollowJointTrajectory`); they were dropped. The three parts are now
  emitted by the message emitter, as the action's wrappers already were.
- `IRMergeError.conflictingFieldType` lists the type of every distribution that has the field.
  With three or more distributions it could give the first distribution's type for one that
  changed it, and leave distributions out.

## 1.1.1

A fix for the oracle check of large types.

### Fixed

- `swift-ros2-gen --verify-hashes` no longer hangs on a `<Type>.json` larger than a pipe
  buffer (64 KiB), such as the files of `moveit_msgs/action/MoveGroup`: the oracle client
  reads the output of `docker run` while the container runs instead of after it exits.

## 1.1.0

Message fields that differ among the distributions after Humble, with one type hash per
distribution where they differ. Types that differ only on Humble generate as in 1.0.

### Added

- Message fields that differ among the distributions after Humble. Pass a package once per
  distribution and the generator merges the IDL into one type: a field that only some
  distributions have is written and read only for them (`encoder.schemaDistro >= .lyrical`),
  is decoded as its IDL default elsewhere, and says so in its doc comment. A message, service
  or action whose hash differs among distributions, including one that only reaches such a
  type (even one read for more distributions than the type itself), gets `typeInfo(for:)` with
  one hash per change; `typeInfo` stays the Jazzy one. A
  distribution with no IDL passed (Rolling) takes the newest passed distribution that is not
  newer (`IRBuilder.schemaDistro(for:read:)`). Types that differ only on Humble generate as
  before.
- `ROS2Distro` is `Comparable` in release order, Rolling greatest.
- `CDREncoder(distro:)`, `CDRDecoder(data:distro:)` and `schemaDistro` on both, and
  `schemaDistroName` in `SwiftROS2CDR`. The existing initializers keep the 1.0 behaviour
  (Humble when legacy, otherwise Jazzy).
- `typeInfo(for:)` requirements on `ROS2MessageType`, `ROS2ServiceType` and `ROS2Action`, with
  default implementations that return `typeInfo` without its hashes on Humble, and
  `withoutTypeHashes` on the three type info structs. swift-ros2 needs them to send the
  layout and hash of the distribution it runs against.
- `SwiftEmitter.emitServiceUmbrella(…, hashesByDistro:, …)` and `ServiceHashes`.
- The generated oracle corpus encodes and decodes the samples of `OracleSamples.samples(for:)`
  with that distribution's message schemas (`OracleSamples.all` keeps the default ones), and
  `RosidlOracleCorpus` round-trips both sets.

### Changed

- Fields that two distributions have in a different order are rejected (`IRBuildError`); the
  merged type used the first distribution's order for all of them.
- `GeneratorError.modernDistroDivergence` now reports a field missing from a distribution
  between two that have it; any other difference among modern distributions is supported.
- `RIHS01.hash(_:for:registry:)` projects a merged type onto the distribution it was read for
  that gives its shape (see above) when asked for a distribution it was not read for.
- `swift-ros2-gen --verify-hashes --distros <d>` reads every `--input` distribution and checks
  every type on every selected distribution (default: every distribution of the inputs but
  Humble) with the hash its generated `typeInfo(for:)` returns there, including distributions
  its package was not read for (Rolling); a type missing from a distribution its package was
  read for is skipped there. The `interface-oracles.yml` hash oracle passes every
  generated distribution (`Scripts/generator-args.sh` without an argument) with
  `--distros <row>`, so it verifies the hashes the generated code carries rather than one
  distribution's IDL alone.

### Fixed

- A message with no fields in some distributions writes and reads rosidl's
  `structure_needs_at_least_one_member` byte in exactly those distributions (Humble splits
  included), matching its hash; the codec wrote nothing there.
- A field a later distribution adds in the middle of a message is placed where that
  distribution has it, not at the end.
- `IRBuilder.populateActionHashes(_:distro:extraRegistry:)` projects the types an action
  references onto `distro` instead of hashing every field any distribution has.

## 1.0.1

Patch release for the reusable oracle workflow; the package code is unchanged since 1.0.0.

### Fixed

- The `interface-oracles.yml` reusable workflow upgrades the oracle image's packages after
  installing `apt-packages`, so freshly installed packages no longer fail against an older
  published `osrf/ros` image (for example a missing `ServiceEventInfo` symbol on Lyrical).
  Callers without `apt-packages` get the same image as before.

## 1.0.0

First stable release; the public API is now covered by semantic versioning. The code is
unchanged since 1.0.0-rc.3, which was checked against live ROS 2 Humble, Jazzy, Kilted and
Lyrical hosts over Zenoh and DDS through swift-ros2 3.0.0-rc.3.

- The README now says `--module` only changes the generated `import`s (files still land in
  `<PascalCasePackage>/`), quotes the full unresolved-nested-type error, and excludes `srv/`
  and `action/` directories when using the build plugin (#34).

## 1.0.0-rc.3

Last release candidate before the 1.0.0 API freeze.

### Removed (breaking)

- Dead public API: the `ROS2Publishable` / `ROS2Subscribable` aliases, the three-hash
  `ROS2ActionTypeInfo` initializer, `CDRDecodingError.invalidArraySize`,
  `Pipeline.generate(for:)` (use `generateMulti`) with `RIHS01.hash(_:)`,
  `Pipeline.buildMessageRegistry`, `FieldType.rosTypeName`, and the swift-ros2-gen options
  `--extra-import` and `--exclude-types` (#21).
- `CDRSerializationError` keeps only the cases generated code throws (#23).

### Changed

- Malformed IDL is reported as an error with the file and line instead of stopping
  swift-ros2-gen on a precondition failure: `IRBuilder.build(jazzy:)` throws, and every pipeline
  error is printed as `error: ...` with exit status 1 (#22).
- Generated `encode(to:)` throws `CDRSerializationError` for fixed arrays and bounded sequences
  of the wrong length instead of trapping (#23).
- Bounded strings (`string<=N`, and arrays and sequences of them) are length-checked: encoding
  throws `CDRSerializationError.stringTooLong`, decoding throws
  `CDRDecodingError.boundedStringTooLong`, counting UTF-8 bytes without the terminating NUL as
  rosidl does; new `CDRDecoder.readString(maxLength:)` (#30).
- `wstring` fields (bounded or not, alone or in arrays and sequences) are rejected with
  `wstring is not supported yet` until the generator implements the RMW encodings; `wstring`
  constants are still accepted (#31).
- Generated service umbrella files no longer import `SwiftROS2CDR`, and every generated file's
  `// Source:` line is `<pkg>/<kind>/<Type>.<kind>` (#24, #25).

### Internal

- One IDL directory walk for messages, services and actions; development-phase comments
  replaced (#24, #26).
- Drift guards for the build plugin's naming table and the distro list; DocC builds every
  library target; CI caches the Swift toolchain and SDK downloads and retries them
  (#27, #28, #29).

## 1.0.0-rc.2

- `ROS2ServiceTypeInfo.serviceTypeHash` carries the service-level type hash, and
  `ROS2ActionTypeInfo.sendGoalServiceTypeHash` / `getResultServiceTypeHash` carry the hashes
  of an action's `SendGoal` and `GetResult` services. rmw_zenoh_cpp keys services and action
  services by these hashes, not by the request hash. The new initializer parameters default
  to `nil`, so existing call sites compile unchanged.
- swift-ros2-gen emits these hashes for every `.srv` and `.action` (nil for Humble). It builds
  the `<Srv>_Event` and `ServiceEventInfo` types that the service description needs, so no
  `service_msgs` dependency is required, and `--verify-hashes` also checks service-level,
  `_Event` and action-level hashes. `ActionMsgs` and `RclInterfaces` are regenerated.
- swift-ros2-gen reports an unresolved element type of an array or sequence field
  (`Foo[]`, `Foo[3]`, `Foo[<=3]`) as `GeneratorError.unresolvedNestedType` instead of
  stopping on a precondition failure.
- The README walks through generating a message package, packaging it as a Swift module and
  publishing it with swift-ros2, and documents `SwiftROS2GenPlugin` and `--verify-hashes`.

## 1.0.0-rc.1

- Extracted from swift-ros2 2.3.2 (CDR, message protocols, runtime interfaces, swift-ros2-gen)
  with its history; the 2.3.2 state is commit `be8a4ae5f2e8b5499b6bb199d60684a29ae481f8` of this repository.
- `ROS2Distro` moved here from `SwiftROS2Wire`; wire-only members stay in swift-ros2.
- Removed the RCL marshalling and registry emitters, `Pipeline.generateRclMarshalling` and the `--emit-rcl-marshalling` CLI flags (RCL is a swift-ros2 runtime concern).
- Runtime interfaces are generated as one module per ROS package (`BuiltinInterfaces`, `UniqueIdentifierMsgs`, `ActionMsgs`, `RclInterfaces`).
- `swift-ros2-gen --dependency <pkg>=<path>@<distro>` takes packages that are referenced but not emitted.
- `swift-ros2-gen --module <pkg>=<Module>` overrides the module name of a package.
- Generated files import the modules of the packages they reference (derived imports).
- Distro-safe `typeInfo(for:)`: Humble gets the legacy schema and every later distribution the modern hash; a field that differs among modern distributions stops generation.
- ROS names equal to a Swift standard-library type get a `Msg` suffix, now including `DurationMsg`, `RangeMsg` and `ClockMsg`.
- The generator emits CDR oracle samples, and a Swift round-trip check verifies them. Each
  sample lists the distributions whose IDL has its type, and the corpus executable takes a
  distribution argument (`<corpus> <output-dir> <distro>`) that writes only that
  distribution's samples; `interface-oracles.yml` passes the row's distribution.
- Services and actions of a package read from several distributions carry the distributions
  that have them, as messages do: an action that only a later distribution has is generated
  (it was read from the first distribution only), an action whose shape differs between
  distributions is rejected like a service, and `--verify-hashes` checks service halves and
  action parts in each distribution that has them.
- Upstream IDL is pinned in `idl.lock` and fetched by `Scripts/fetch-idl.sh` into a gitignored cache (no submodules); generated Swift is committed.
- Reusable `interface-oracles.yml` workflow for hash and CDR oracles in interface repositories, with an `apt-packages` input.
- Empty action goals, results and feedback encode and decode rosidl's `structure_needs_at_least_one_member` byte, as empty messages and service halves already did; before, they wrote no body and rosidl subscribers rejected them.

### Known issues

- `wstring` (bounded or not) is encoded like `string` (UTF-8, NUL-terminated), which no RMW accepts: Fast-CDR-based RMWs (`rmw_fastrtps_cpp`, `rmw_zenoh_cpp`) and Jazzy's `rmw_cyclonedds_cpp` expect a UTF-16 code-unit count followed by one 4-byte unit per UTF-16 code unit, and Lyrical's `rmw_cyclonedds_cpp` expects a byte count followed by 2-byte units.
