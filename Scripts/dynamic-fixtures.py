#!/usr/bin/env python3
"""Writes Tests/SwiftROS2DynamicTests/Resources/described-types.json from a running ROS 2.

Usage: dynamic-fixtures.py <output file>

For each type of TYPES the file holds what a node says of it in answer to
`~/get_type_description` (the serialized response, so with its real numbers and texts), the
definition that rosbag2 records for it, and messages with pseudo-random values that rclpy
serialized, beside those values. It needs rclpy and rosbag2 of Kilted or later with test_msgs and
sensor_msgs. rclpy leaves alignment padding uninitialized;
the padding is written as zeros here, as the Swift encoder writes it.
"""
import base64
import importlib.util
import json
import random
import re
import sys
from pathlib import Path

import rclpy
import rclpy.action
from ament_index_python.packages import get_package_share_directory
from rclpy.executors import SingleThreadedExecutor
from rclpy.node import Node
from rclpy.serialization import serialize_message
from rosbag2_py import LocalMessageDefinitionSource
from rosidl_runtime_py.utilities import get_interface
from type_description_interfaces.srv import GetTypeDescription

TYPES = [
    "test_msgs/msg/Arrays",
    "test_msgs/msg/BasicTypes",
    "test_msgs/msg/BoundedSequences",
    "test_msgs/msg/Constants",
    "test_msgs/msg/Defaults",
    "test_msgs/msg/Empty",
    "test_msgs/msg/MultiNested",
    "test_msgs/msg/Nested",
    "test_msgs/msg/Strings",
    "test_msgs/msg/UnboundedSequences",
    "test_msgs/msg/WStrings",
    "test_msgs/srv/BasicTypes",
    "test_msgs/srv/Empty",
    "sensor_msgs/msg/BatteryState",
    "test_msgs/action/Fibonacci",
    "test_msgs/action/NestedMessage",
]
TEXTS = ["", "a", "map", "Größe", "日本語", "two words", 'say "yes"']
INTEGERS = {
    "octet": (0, 255), "char": (0, 255), "uint8": (0, 255), "int8": (-128, 127),
    "uint16": (0, 2**16 - 1), "int16": (-(2**15), 2**15 - 1),
    "uint32": (0, 2**32 - 1), "int32": (-(2**31), 2**31 - 1),
    "uint64": (0, 2**64 - 1), "int64": (-(2**63), 2**63 - 1),
}

oracle_file = Path(__file__).with_name("cdr-oracle.py")
spec = importlib.util.spec_from_file_location("cdr_oracle", oracle_file)
oracle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(oracle)


def scalar(rng, field_type):
    """A value of a primitive type, and how JSON has it."""
    if field_type == "boolean":
        value = rng.random() < 0.5
        return value, value
    if field_type in INTEGERS:
        low, high = INTEGERS[field_type]
        value = rng.choice([low, high, rng.randint(low, high)])
        return (bytes([value]) if field_type == "octet" else value), value
    if field_type in ("float", "double"):
        value = rng.randint(-4096, 4096) / 64
        return value, value
    if field_type.startswith("string"):
        value = rng.choice(TEXTS)
        return value, value
    message = message_class(field_type)()
    return message, fill(rng, message)


def message_parts(name):
    """The message classes of a type by what rosidl appends to its name: those of a service or an
    action, or the message itself."""
    interface = get_interface(name)

    def service(suffix, interface):
        return {f"{suffix}_{part}": getattr(interface, part) for part in ("Request", "Response", "Event")}

    if "/srv/" in name:
        return service("", interface)
    if "/action/" in name:
        return {
            "_Goal": interface.Goal, "_Result": interface.Result, "_Feedback": interface.Feedback,
            **service("_SendGoal", interface.Impl.SendGoalService),
            **service("_GetResult", interface.Impl.GetResultService),
            "_FeedbackMessage": interface.Impl.FeedbackMessage,
        }
    return {"": interface}


# By the name a field has for its type, without `srv` or `action`.
PART_CLASSES = {
    re.sub("/(srv|action)/", "/", name) + suffix: part
    for name in TYPES if "/msg/" not in name for suffix, part in message_parts(name).items()
}


def message_class(field_type):
    """The class of `geometry_msgs/Pose`, or of a part of a service or an action."""
    return PART_CLASSES.get(field_type) or get_interface(field_type.replace("/", "/msg/"))


def fill(rng, message):
    """Gives every field of `message` a value and returns the values as JSON has them."""
    values = {}
    for name, field_type in message.get_fields_and_field_types().items():
        sequence = re.fullmatch(r"sequence<(.+?)(?:,\s*(\d+))?>", field_type)
        array = re.fullmatch(r"(.+)\[(\d+)\]", field_type)
        if sequence or array:
            element = (sequence or array).group(1)
            count = int(array.group(2)) if array else rng.randint(0, int(sequence.group(2) or 4))
            items = [scalar(rng, element) for _ in range(count)]
            setattr(message, name, [item[0] for item in items])
            values[name] = [item[1] for item in items]
        else:
            value, values[name] = scalar(rng, field_type)
            setattr(message, name, value)
    return values


def serialized(message):
    data = bytearray(serialize_message(message))
    for offset in oracle.padding_offsets(message):
        data[offset] = 0
    return base64.b64encode(bytes(data)).decode()


def samples(name, seed):
    result = []
    for suffix, part in message_parts(name).items():
        # An event has a request and a response at random: enough of them for every case.
        for index in range(8 if suffix.endswith("_Event") else 2):
            message = part()
            values = fill(random.Random(f"{name}{suffix}{index}{seed}"), message)
            result.append({"type": name + suffix, "values": values, "data": serialized(message)})
        result.append({"type": name + suffix, "values": None, "data": serialized(part())})
    return result


def main(output):
    rclpy.init()
    node, asker = Node("described"), Node("asker")
    client = asker.create_client(GetTypeDescription, "/described/get_type_description")
    executor = SingleThreadedExecutor()
    executor.add_node(node)
    executor.add_node(asker)
    assert client.wait_for_service(timeout_sec=20)
    entries, actions = [], []
    for index, name in enumerate(TYPES):
        interface = get_interface(name)
        # A node describes the types of its own topics, services and actions.
        if "/action/" in name:
            actions.append(rclpy.action.ActionServer(node, interface, f"action{index}", lambda goal: None))
        elif "/srv/" in name:
            node.create_service(interface, f"service{index}", lambda request, response: response)
        else:
            node.create_publisher(interface, f"topic{index}", 1)
        request = GetTypeDescription.Request(type_name=name, type_hash=type_hash(name))
        future = client.call_async(request)
        executor.spin_until_future_complete(future, timeout_sec=10)
        answer = future.result()
        assert answer.successful, f"{name}: {answer.failure_reason}"
        entry = {"type": name, "answer": base64.b64encode(serialize_message(answer)).decode()}
        entry["definition"] = recorded_definition(name)
        entry["messages"] = [] if name.endswith("WStrings") else samples(name, 0)
        entries.append(entry)
    # One type per line, so that a difference names it.
    lines = [json.dumps(entry, ensure_ascii=False, separators=(",", ":")) for entry in entries]
    Path(output).write_text("[\n" + ",\n".join(lines) + "\n]\n", encoding="utf-8")


def recorded_definition(name):
    """What rosbag2 writes as the schema of a channel of the type, of a service's events or of an
    action's topics; None where it has none."""
    try:
        definition = LocalMessageDefinitionSource().get_full_text(name)
    except RuntimeError:  # rosbag2 0.32 fails for an action that refers to no other type
        return None
    return definition.encoded_message_definition if definition.encoding == "ros2msg" else None


def type_hash(name):
    package, kind, base = name.split("/")
    table = json.loads((Path(get_package_share_directory(package)) / kind / f"{base}.json").read_text())
    return next(entry["hash_string"] for entry in table["type_hashes"] if entry["type_name"] == name)


if __name__ == "__main__":
    main(sys.argv[1])
