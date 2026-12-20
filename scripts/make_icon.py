#!/usr/bin/env python3
"""Génère l'icône 1024x1024 de VoxelMouche, Python stdlib uniquement.

Aucune dépendance (pas de PIL) : le PNG est écrit à la main avec
zlib + struct. Le dessin : fond dégradé sombre, cube voxel isométrique
(3 faces), fissure orange, quelques voxels détachés.

Usage : python3 scripts/make_icon.py
Sortie : VoxelMouche/Assets.xcassets/AppIcon.appiconset/icon-1024.png
"""

import struct
import zlib
from pathlib import Path

SIZE = 1024

# Palette
BG_TOP = (10, 14, 30)
BG_BOTTOM = (34, 22, 52)
GLOW = (58, 44, 92)
FACE_TOP = (128, 216, 204)
FACE_LEFT = (64, 146, 152)
FACE_RIGHT = (32, 86, 108)
EDGE = (16, 42, 56)
GRID = (24, 70, 84)
CRACK = (255, 122, 26)
CRACK_CORE = (255, 196, 64)
SHADOW = (6, 8, 18)


class Canvas:
    """Tampon RGB 8 bits avec quelques primitives de dessin."""

    def __init__(self, width, height):
        self.width = width
        self.height = height
        self.pixels = bytearray(width * height * 3)

    def fill_span(self, y, x0, x1, color):
        if y < 0 or y >= self.height:
            return
        x0 = max(0, x0)
        x1 = min(self.width, x1)
        if x1 <= x0:
            return
        start = (y * self.width + x0) * 3
        self.pixels[start:start + (x1 - x0) * 3] = bytes(color) * (x1 - x0)

    def blend_span(self, y, x0, x1, color, alpha):
        if y < 0 or y >= self.height:
            return
        x0 = max(0, x0)
        x1 = min(self.width, x1)
        inv = 1.0 - alpha
        for x in range(x0, x1):
            i = (y * self.width + x) * 3
            self.pixels[i] = int(self.pixels[i] * inv + color[0] * alpha)
            self.pixels[i + 1] = int(self.pixels[i + 1] * inv + color[1] * alpha)
            self.pixels[i + 2] = int(self.pixels[i + 2] * inv + color[2] * alpha)

    def vertical_gradient(self, top, bottom):
        for y in range(self.height):
            t = y / max(1, self.height - 1)
            color = tuple(int(top[c] + (bottom[c] - top[c]) * t) for c in range(3))
            self.fill_span(y, 0, self.width, color)

    def ellipse(self, cx, cy, rx, ry, color, alpha=1.0):
        for y in range(int(cy - ry), int(cy + ry) + 1):
            dy = (y - cy) / ry
            if abs(dy) > 1:
                continue
            half = int(rx * (1 - dy * dy) ** 0.5)
            if alpha >= 1.0:
                self.fill_span(y, int(cx - half), int(cx + half), color)
            else:
                self.blend_span(y, int(cx - half), int(cx + half), color, alpha)

    def polygon(self, points, color):
        """Remplissage scanline d'un polygone convexe ou simple."""
        ys = [p[1] for p in points]
        y_min, y_max = int(min(ys)), int(max(ys))
        count = len(points)
        for y in range(y_min, y_max + 1):
            scan_y = y + 0.5
            intersections = []
            for i in range(count):
                x1, y1 = points[i]
                x2, y2 = points[(i + 1) % count]
                if y1 == y2:
                    continue
                if min(y1, y2) <= scan_y < max(y1, y2):
                    t = (scan_y - y1) / (y2 - y1)
                    intersections.append(x1 + t * (x2 - x1))
            intersections.sort()
            for i in range(0, len(intersections) - 1, 2):
                self.fill_span(y, int(intersections[i]), int(intersections[i + 1]) + 1, color)

    def disc(self, cx, cy, radius, color):
        self.ellipse(cx, cy, radius, radius, color)

    def line(self, p1, p2, width, color):
        """Segment épais : disques le long du segment."""
        x1, y1 = p1
        x2, y2 = p2
        length = max(abs(x2 - x1), abs(y2 - y1), 1)
        steps = int(length) + 1
        radius = width / 2
        for i in range(steps + 1):
            t = i / steps
            self.disc(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, radius, color)

    def polyline(self, points, width, color):
        for i in range(len(points) - 1):
            self.line(points[i], points[i + 1], width, color)


def lerp(p1, p2, t):
    return (p1[0] + (p2[0] - p1[0]) * t, p1[1] + (p2[1] - p1[1]) * t)


def draw_cube(canvas, cx, cy, half_width, face_height,
              top_color=FACE_TOP, left_color=FACE_LEFT, right_color=FACE_RIGHT,
              grid=False):
    """Cube isométrique centré sur (cx, cy) = centre de la face du dessus.

    Retourne les sommets utiles : haut, droite, centre, gauche, bas.
    """
    top = (cx, cy - half_width * 0.58)
    right = (cx + half_width, cy)
    center = (cx, cy + half_width * 0.58)
    left = (cx - half_width, cy)
    bottom_center = (center[0], center[1] + face_height)
    bottom_left = (left[0], left[1] + face_height)
    bottom_right = (right[0], right[1] + face_height)

    canvas.polygon([left, center, bottom_center, bottom_left], left_color)
    canvas.polygon([center, right, bottom_right, bottom_center], right_color)
    canvas.polygon([top, right, center, left], top_color)

    if grid:
        # Quadrillage voxel : subdivisions des trois faces.
        divisions = 4
        for i in range(1, divisions):
            t = i / divisions
            # Face du dessus
            canvas.line(lerp(top, left, t), lerp(right, center, t), 5, GRID)
            canvas.line(lerp(top, right, t), lerp(left, center, t), 5, GRID)
            # Face gauche
            canvas.line(lerp(left, center, t), lerp(bottom_left, bottom_center, t), 5, GRID)
            canvas.line(lerp(left, bottom_left, t), lerp(center, bottom_center, t), 5, GRID)
            # Face droite
            canvas.line(lerp(center, right, t), lerp(bottom_center, bottom_right, t), 5, GRID)
            canvas.line(lerp(center, bottom_center, t), lerp(right, bottom_right, t), 5, GRID)

    # Arêtes
    for a, b in [(top, right), (right, center), (center, left), (left, top),
                 (left, bottom_left), (bottom_left, bottom_center),
                 (bottom_center, bottom_right), (bottom_right, right),
                 (center, bottom_center)]:
        canvas.line(a, b, 7, EDGE)

    return top, right, center, left, bottom_center


def draw_icon():
    canvas = Canvas(SIZE, SIZE)
    canvas.vertical_gradient(BG_TOP, BG_BOTTOM)

    # Halo derrière le cube + ombre au sol.
    canvas.ellipse(512, 470, 430, 400, GLOW, alpha=0.55)
    canvas.ellipse(512, 470, 320, 300, GLOW, alpha=0.35)
    canvas.ellipse(512, 845, 330, 58, SHADOW, alpha=0.65)

    # Cube principal.
    top, right, center, left, bottom = draw_cube(
        canvas, 512, 335, 262, 300, grid=True)

    # Fissure orange en zigzag, du dessus vers la face droite.
    crack = [(468, 268), (540, 330), (505, 405), (590, 470),
             (560, 560), (640, 640), (615, 725)]
    canvas.polyline(crack, 22, CRACK)
    canvas.polyline(crack, 9, CRACK_CORE)
    # Ramification vers la face gauche.
    branch = [(505, 405), (430, 455), (445, 545)]
    canvas.polyline(branch, 14, CRACK)
    canvas.polyline(branch, 6, CRACK_CORE)

    # Éclats / voxels détachés.
    draw_cube(canvas, 168, 742, 62, 72)
    draw_cube(canvas, 852, 716, 48, 56)
    draw_cube(canvas, 836, 238, 40, 46)
    draw_cube(canvas, 176, 252, 34, 40)

    # Étincelles orange autour de la fissure.
    for x, y, r in [(700, 420, 13), (745, 545, 10), (660, 300, 9),
                    (372, 585, 10), (770, 650, 8), (300, 430, 8)]:
        canvas.disc(x, y, r, CRACK)
        canvas.disc(x, y, max(2, r // 2), CRACK_CORE)

    return canvas


def write_png(canvas, path):
    """Écrit un PNG RGB 8 bits sans aucune dépendance externe."""
    raw = bytearray()
    row_bytes = canvas.width * 3
    for y in range(canvas.height):
        raw.append(0)  # filtre : aucun
        start = y * row_bytes
        raw.extend(canvas.pixels[start:start + row_bytes])

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", canvas.width, canvas.height, 8, 2, 0, 0, 0)
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", ihdr)
           + chunk(b"IDAT", zlib.compress(bytes(raw), 6))
           + chunk(b"IEND", b""))
    path.write_bytes(png)


def main():
    root = Path(__file__).resolve().parent.parent
    output = (root / "VoxelMouche" / "Assets.xcassets"
              / "AppIcon.appiconset" / "icon-1024.png")
    output.parent.mkdir(parents=True, exist_ok=True)
    write_png(draw_icon(), output)
    print(output)


if __name__ == "__main__":
    main()
