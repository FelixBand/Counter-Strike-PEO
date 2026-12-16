import binascii
import json
import os
import struct
import sys
import zlib
from pathlib import Path

from mathutils import Vector


ROOT = Path(__file__).resolve().parents[1]
MODEL_DIR = ROOT / "cstrike" / "models"
MESH_DIR = ROOT / "images" / "cstrike" / "generated" / "mesh"
MODEL_DATA = MESH_DIR / "model_data_v2.png"
BASE_MANIFEST = Path(os.environ.get("CS_MESH_MANIFEST", Path(os.environ["TEMP"]) / "goldsrc_mesh_manifest.json"))
IMPORTER_DIR = os.environ.get("GOLDSRC_MDL_IMPORTER")
if not IMPORTER_DIR:
    raise RuntimeError("Set GOLDSRC_MDL_IMPORTER to the GoldSrc MDL importer directory.")
sys.path.insert(0, IMPORTER_DIR)

import src.mdl
import src.reader


WEAPONS = {
    "v_usp": (("idle", "idle", 8), ("shoot", "shoot1", 8), ("reload", "reload", 12), ("draw", "draw", 7)),
    "v_ak47": (("idle", "idle1", 8), ("shoot", "shoot1", 8), ("reload", "reload", 12), ("draw", "draw", 7)),
    "v_m3": (
        ("idle", "idle", 8),
        ("shoot", "shoot1", 8),
        ("draw", "draw", 7),
        ("reloadStart", "start_reload", 4),
        ("reloadInsert", "insert", 8),
        ("reloadEnd", "after_reload", 7),
    ),
    "v_awp": (("idle", "idle1", 8), ("shoot", "shoot1", 8), ("reload", "reload", 12), ("draw", "draw", 7)),
}
DATA_SIZE = 1024


def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", binascii.crc32(kind + data) & 0xFFFFFFFF)


def write_png(path, width, height, pixels):
    rows = b"".join(b"\x00" + bytes(pixels[y * width * 4 : (y + 1) * width * 4]) for y in range(height))
    payload = b"\x89PNG\r\n\x1a\n"
    payload += png_chunk(b"IHDR", struct.pack(">2I5B", width, height, 8, 6, 0, 0, 0))
    payload += png_chunk(b"IDAT", zlib.compress(rows, 9))
    payload += png_chunk(b"IEND", b"")
    Path(path).write_bytes(payload)


def encode_u16(value):
    return max(0, min(4095, int(round(value))))


def encode_position(value):
    return encode_u16((float(value) + 4.0) * (4095.0 / 8.0))


def encode_uv(value):
    return encode_u16(float(value) * 4095.0)


def append_pair(stream, first, second):
    stream.append((encode_u16(first), encode_u16(second)))


def encode_pairs(pairs):
    if len(pairs) > DATA_SIZE * DATA_SIZE:
        raise RuntimeError(f"Model data overflow: {len(pairs)} pairs")
    pixels = bytearray(DATA_SIZE * DATA_SIZE * 4)
    for index, (first, second) in enumerate(pairs):
        offset = index * 4
        pixels[offset : offset + 4] = bytes(
            (first >> 4, ((first & 15) << 4) | (second >> 8), second & 255, 255)
        )
    return pixels


def read_base_pairs(path, count):
    data = Path(path).read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise RuntimeError("Base packed model-data texture is not a PNG")
    offset, compressed = 8, bytearray()
    width = height = bit_depth = color_type = None
    while offset < len(data):
        length = struct.unpack_from(">I", data, offset)[0]
        kind = data[offset + 4 : offset + 8]
        chunk = data[offset + 8 : offset + 8 + length]
        if kind == b"IHDR":
            width, height, bit_depth, color_type = struct.unpack_from(">IIBB", chunk)
        elif kind == b"IDAT":
            compressed.extend(chunk)
        elif kind == b"IEND":
            break
        offset += length + 12
    if (width, bit_depth, color_type) not in ((512, 8, 6), (1024, 8, 6)):
        raise RuntimeError("Expected base model_data.png to be 512x512 or 1024x1024 RGBA8")
    if height * width < count:
        raise RuntimeError(f"Base packed model-data texture does not contain {count} pairs")
    raw = zlib.decompress(compressed)
    stride = width * 4
    pixels = bytearray(height * stride)
    for row in range(height):
        start = row * (stride + 1)
        if raw[start] != 0:
            raise RuntimeError("Unsupported PNG filter in base model_data.png")
        pixels[row * stride : (row + 1) * stride] = raw[start + 1 : start + 1 + stride]
    pairs = []
    for index in range(count):
        offset = (index % width + (index // width) * width) * 4
        red, green, blue, alpha = pixels[offset : offset + 4]
        if alpha != 255:
            raise RuntimeError(f"Base model data pair {index} is not opaque")
        pairs.append((red * 16 + green // 16, (green % 16) * 256 + blue))
    return pairs


def add_atlas_cells(model_name, model, cells, count):
    for part in model.body_parts:
        for body_model in part.models[:1]:
            for mesh in body_model.meshes:
                key = (model_name, mesh.texture_index)
                if key in cells:
                    continue
                texture = model.textures[mesh.texture_index]
                width, height = int(texture.width), int(texture.height)
                if count[0] >= 64 or width > 256 or height > 256:
                    raise RuntimeError(f"Unsupported atlas texture {key}: {width}x{height}")
                slot = count[0]
                count[0] += 1
                cells[key] = (slot % 8 * 256, slot // 8 * 256, width, height, min(width, 252), min(height, 252))


def atlas_uv(cells, key, u, v):
    x, y, width, height, scaled_width, scaled_height = cells[key]
    return (
        (x + 2.5 + max(0.0, min(float(width), float(u))) * scaled_width / width) / 2048.0,
        (y + 2.5 + max(0.0, min(float(height), float(v))) * scaled_height / height) / 2048.0,
    )


def triangulate(face):
    vertices = face.vertices
    result = []
    if face.primitive_type == src.mdl.PrimitiveType.TRIANGLE_STRIP:
        for index in range(len(vertices) - 2):
            triangle = [vertices[index], vertices[index + 1], vertices[index + 2]]
            if index % 2 == 0:
                triangle[1], triangle[2] = triangle[2], triangle[1]
            result.append(triangle)
    else:
        for index in range(1, len(vertices) - 1):
            result.append([vertices[index + 1], vertices[index], vertices[0]])
    return result


def world_bones(model, sequence, frame):
    matrices = []
    for index, bone in enumerate(model.bones):
        local = src.mdl.calc_bone_matrix(frame, bone, sequence.animations[index])
        matrices.append(matrices[bone.parent_index] @ local if bone.parent_index >= 0 else local)
    return matrices


def extract_raw(model_name, model, sequence, frame, cells):
    pose = world_bones(model, sequence, frame)
    triangles = []
    for part in model.body_parts:
        for body_model in part.models[:1]:
            if body_model.vertex_count == 0:
                continue
            for mesh in body_model.meshes:
                texture_key = (model_name, mesh.texture_index)
                for face in mesh.faces:
                    for face_triangle in triangulate(face):
                        if len({vertex.vertex_index for vertex in face_triangle}) < 3:
                            continue
                        points, uvs = [], []
                        for face_vertex in face_triangle:
                            vertex_index = face_vertex.vertex_index
                            bone_index = body_model.vertex_bone_indices[vertex_index]
                            source = Vector((*body_model.vertices[vertex_index], 1.0))
                            point = pose[bone_index] @ source
                            points.append(Vector((point.x, point.y, point.z)))
                            uvs.append(atlas_uv(cells, texture_key, face_vertex.u, face_vertex.v))
                        if (points[1] - points[0]).cross(points[2] - points[0]).length_squared > 1e-10:
                            triangles.append((points, uvs))
    return triangles


def sampled_frames(frame_count, sample_count):
    count = min(frame_count, sample_count)
    if count <= 1:
        return [0]
    return [int(round(index * (frame_count - 1) / (count - 1))) for index in range(count)]


def build_bvh(frames):
    triangle_count = len(frames[0])
    bounds = []
    for triangle_index in range(triangle_count):
        points = [frame[triangle_index][0][vertex] for frame in frames for vertex in range(3)]
        bounds.append(
            (
                [min(point[axis] for point in points) - 0.001 for axis in range(3)],
                [max(point[axis] for point in points) + 0.001 for axis in range(3)],
            )
        )
    centroids = [
        tuple((bounds[index][0][axis] + bounds[index][1][axis]) * 0.5 for axis in range(3))
        for index in range(triangle_count)
    ]
    nodes, ordered = [], []

    def recurse(indices):
        node_index = len(nodes)
        nodes.append(None)
        minimum = [min(bounds[index][0][axis] for index in indices) for axis in range(3)]
        maximum = [max(bounds[index][1][axis] for index in indices) for axis in range(3)]
        if len(indices) <= 8:
            first, count = len(ordered), len(indices)
            ordered.extend(indices)
        else:
            ranges = [
                max(centroids[index][axis] for index in indices) - min(centroids[index][axis] for index in indices)
                for axis in range(3)
            ]
            axis = max(range(3), key=lambda value: ranges[value])
            sorted_indices = sorted(indices, key=lambda index: centroids[index][axis])
            middle = len(sorted_indices) // 2
            recurse(sorted_indices[:middle])
            recurse(sorted_indices[middle:])
            first, count = 0, 0
        nodes[node_index] = (minimum, maximum, first, count, len(nodes))

    recurse(list(range(triangle_count)))
    return nodes, ordered


def append_model(pairs, model_name, model, cells):
    animation_frames, clips = [], {}
    for action, sequence_name, samples in WEAPONS[model_name]:
        sequence = next(
            (item for item in model.sequences if item.name.decode(errors="replace").rstrip("\x00") == sequence_name),
            None,
        )
        if sequence is None:
            raise RuntimeError(f"{model_name} is missing the {sequence_name} sequence")
        indices = sampled_frames(sequence.frame_count, samples)
        first_frame = len(animation_frames)
        reference = None
        for frame_index in indices:
            triangles = extract_raw(model_name, model, sequence, frame_index, cells)
            if reference is None:
                reference = triangles
            elif len(triangles) != len(reference):
                raise RuntimeError(f"{model_name}:{sequence_name} changed topology at frame {frame_index}")
            animation_frames.append(triangles)
        clips[action] = {
            "first": first_frame,
            "samples": len(indices),
            "sourceFrames": int(sequence.frame_count),
            "fps": float(sequence.fps),
            "loop": action == "idle",
        }

    points = [point for triangle, _ in animation_frames[0] for point in triangle]
    lower = [min(point[axis] for point in points) for axis in range(3)]
    upper = [max(point[axis] for point in points) for axis in range(3)]
    center_x, center_y, bottom_z = (lower[0] + upper[0]) * 0.5, (lower[1] + upper[1]) * 0.5, lower[2]
    for frame in animation_frames:
        for triangle, _ in frame:
            for index, point in enumerate(triangle):
                triangle[index] = Vector(
                    (1.0 - (point.y - center_y) * 0.03, 0.15 + (point.x - center_x) * 0.03, -0.30 + (point.z - bottom_z) * 0.03)
                )

    reference_uvs = animation_frames[0]
    for frame in animation_frames[1:]:
        for index, (_, uvs) in enumerate(frame):
            if any(abs(uvs[vertex][axis] - reference_uvs[index][1][vertex][axis]) > 1e-7 for vertex in range(3) for axis in range(2)):
                raise RuntimeError(f"{model_name} animation UVs changed unexpectedly")

    screen_bounds = [float("inf"), float("-inf"), float("inf"), float("-inf")]
    for frame in animation_frames:
        for triangle, _ in frame:
            for point in triangle:
                if point.x <= 0.0:
                    raise RuntimeError(f"{model_name} has a vertex behind the view-model camera")
                screen_bounds[0] = min(screen_bounds[0], point.y / point.x)
                screen_bounds[1] = max(screen_bounds[1], point.y / point.x)
                screen_bounds[2] = min(screen_bounds[2], point.z / point.x)
                screen_bounds[3] = max(screen_bounds[3], point.z / point.x)

    for clip in clips.values():
        bounds = [float("inf"), float("-inf"), float("inf"), float("-inf")]
        for frame in animation_frames[clip["first"] : clip["first"] + clip["samples"]]:
            for triangle, _ in frame:
                for point in triangle:
                    bounds[0] = min(bounds[0], point.y / point.x)
                    bounds[1] = max(bounds[1], point.y / point.x)
                    bounds[2] = min(bounds[2], point.z / point.x)
                    bounds[3] = max(bounds[3], point.z / point.x)
        clip["screenBounds"] = [bounds[0] - 0.02, bounds[1] + 0.02, bounds[2] - 0.02, bounds[3] + 0.02]

    nodes, order = build_bvh(animation_frames)
    if len(nodes) > 512:
        raise RuntimeError(f"{model_name} has {len(nodes)} BVH nodes (shader limit: 512)")
    node_base = len(pairs)
    for minimum, maximum, first, count, escape in nodes:
        fields = [encode_position(value) for value in (*minimum, *maximum)]
        fields.extend((encode_u16(first), encode_u16(count), encode_u16(escape)))
        for index in range(0, 9, 2):
            append_pair(pairs, fields[index], fields[index + 1] if index + 1 < len(fields) else 0)

    uv_base = len(pairs)
    for triangle_index in order:
        fields = [encode_uv(value) for uv in reference_uvs[triangle_index][1] for value in uv]
        for index in range(0, 6, 2):
            append_pair(pairs, fields[index], fields[index + 1])

    frame_base = len(pairs)
    for frame in animation_frames:
        for triangle_index in order:
            fields = [
                encode_position(value)
                for point in frame[triangle_index][0]
                for value in point
            ]
            for index in range(0, 9, 2):
                append_pair(pairs, fields[index], fields[index + 1] if index + 1 < len(fields) else 0)

    return {
        "nodeBase": node_base,
        "nodeCount": len(nodes),
        "uvBase": uv_base,
        "frameBase": frame_base,
        "triangleCount": len(order),
        "screenBounds": screen_bounds,
        "clips": clips,
    }


def main():
    base_manifest = json.loads(BASE_MANIFEST.read_text())
    pairs = read_base_pairs(MODEL_DATA, int(base_manifest["pairs"]))
    models = {
        name: src.reader.MdlReader.from_file(str(MODEL_DIR / f"{name}.mdl"))
        for name in WEAPONS
    }
    cells, cell_count = {}, [0]
    for name in WEAPONS:
        add_atlas_cells(name, models[name], cells, cell_count)

    manifest = {}
    for name in WEAPONS:
        manifest[name] = append_model(pairs, name, models[name], cells)
        print(name, manifest[name])

    write_png(MODEL_DATA, DATA_SIZE, DATA_SIZE, encode_pairs(pairs))
    (MESH_DIR / "weapon_animation_manifest.json").write_text(
        json.dumps({"pairs": len(pairs), "models": manifest}, indent=2)
    )
    print(f"Wrote {len(pairs)} packed pairs to {MODEL_DATA}")


main()
