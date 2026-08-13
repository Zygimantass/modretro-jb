#!/usr/bin/env python3
"""Rasterize the supplied Paradigm SVG mark to the CGB boot-logo canvas."""

import argparse
import re
import struct
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path


WIDTH = 128
HEIGHT = 24
CONTENT_HEIGHT = 22
SUPERSAMPLE = 4


def parse_path(path_data):
    tokens = re.findall(
        r"[A-Za-z]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?", path_data
    )
    polygons = []
    polygon = []
    position = (0.0, 0.0)
    start = None
    command = None
    index = 0

    def close_polygon():
        nonlocal polygon
        if polygon:
            polygons.append(polygon)
            polygon = []

    while index < len(tokens):
        if tokens[index].isalpha():
            command = tokens[index]
            index += 1

        if command in "Zz":
            close_polygon()
            position = start
            command = None
            continue

        if command in "MmLl":
            x, y = float(tokens[index]), float(tokens[index + 1])
            index += 2
            if command.islower():
                x += position[0]
                y += position[1]
            if command in "Mm":
                close_polygon()
                start = (x, y)
                polygon = [(x, y)]
                command = "l" if command == "m" else "L"
            else:
                polygon.append((x, y))
            position = (x, y)
        elif command in "Hh":
            x = float(tokens[index])
            index += 1
            if command == "h":
                x += position[0]
            position = (x, position[1])
            polygon.append(position)
        elif command in "Vv":
            y = float(tokens[index])
            index += 1
            if command == "v":
                y += position[1]
            position = (position[0], y)
            polygon.append(position)
        else:
            raise ValueError(f"unsupported SVG path command: {command}")

    close_polygon()
    return polygons


def inside_nonzero(x, y, polygons):
    winding = 0
    for polygon in polygons:
        for index, (x1, y1) in enumerate(polygon):
            x2, y2 = polygon[(index + 1) % len(polygon)]
            cross = (x2 - x1) * (y - y1) - (x - x1) * (y2 - y1)
            if y1 <= y < y2 and cross > 0:
                winding += 1
            elif y2 <= y < y1 and cross < 0:
                winding -= 1
    return winding != 0


def png_chunk(kind, data):
    return (
        struct.pack(">I", len(data))
        + kind
        + data
        + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    )


def render(source, output):
    root = ET.parse(source).getroot()
    paths = root.findall("{http://www.w3.org/2000/svg}path")
    if len(paths) != 1:
        raise ValueError("expected exactly one SVG path")
    polygons = parse_path(paths[0].attrib["d"])

    min_x = min(x for polygon in polygons for x, _ in polygon)
    max_x = max(x for polygon in polygons for x, _ in polygon)
    min_y = min(y for polygon in polygons for _, y in polygon)
    max_y = max(y for polygon in polygons for _, y in polygon)
    scale = CONTENT_HEIGHT / (max_y - min_y)
    offset_x = (WIDTH - (max_x - min_x) * scale) / 2 - min_x * scale
    offset_y = (HEIGHT - (max_y - min_y) * scale) / 2 - min_y * scale

    rows = []
    for y in range(HEIGHT):
        row = []
        for x in range(WIDTH):
            covered = 0
            for sample_y in range(SUPERSAMPLE):
                for sample_x in range(SUPERSAMPLE):
                    path_x = (
                        x + (sample_x + 0.5) / SUPERSAMPLE - offset_x
                    ) / scale
                    path_y = (
                        y + (sample_y + 0.5) / SUPERSAMPLE - offset_y
                    ) / scale
                    covered += inside_nonzero(path_x, path_y, polygons)
            row.append(0 if covered * 2 >= SUPERSAMPLE**2 else 255)
        rows.append(row)

    raw = b"".join(b"\0" + bytes(row) for row in rows)
    png = b"\x89PNG\r\n\x1a\n"
    png += png_chunk(
        b"IHDR", struct.pack(">IIBBBBB", WIDTH, HEIGHT, 8, 0, 0, 0, 0)
    )
    png += png_chunk(b"IDAT", zlib.compress(raw, 9))
    png += png_chunk(b"IEND", b"")
    Path(output).write_bytes(png)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source")
    parser.add_argument("output")
    args = parser.parse_args()
    render(args.source, args.output)


if __name__ == "__main__":
    main()
