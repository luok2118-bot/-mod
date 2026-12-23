"""生成「环太平洋」Mod 的程序占位 PNG 素材。

只使用 Python 标准库，手写 PNG 编码。输出到 模组/环太平洋/graphics/。
"""

from pathlib import Path
import math
import struct
import zlib


ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "模组" / "环太平洋" / "graphics"


class Canvas:
    def __init__(self, width, height, background=(0, 0, 0, 0)):
        self.width = width
        self.height = height
        self.pixels = [[background for _ in range(width)] for _ in range(height)]

    def put(self, x, y, color):
        x = int(x)
        y = int(y)
        if 0 <= x < self.width and 0 <= y < self.height:
            self.pixels[y][x] = color

    def blend(self, x, y, color):
        x = int(x)
        y = int(y)
        if not (0 <= x < self.width and 0 <= y < self.height):
            return
        r, g, b, a = color
        if a >= 255:
            self.pixels[y][x] = color
            return
        dr, dg, db, da = self.pixels[y][x]
        alpha = a / 255.0
        out_a = alpha + da / 255.0 * (1 - alpha)
        if out_a <= 0:
            self.pixels[y][x] = (0, 0, 0, 0)
            return
        nr = (r * alpha + dr * (da / 255.0) * (1 - alpha)) / out_a
        ng = (g * alpha + dg * (da / 255.0) * (1 - alpha)) / out_a
        nb = (b * alpha + db * (da / 255.0) * (1 - alpha)) / out_a
        self.pixels[y][x] = (int(nr), int(ng), int(nb), int(out_a * 255))

    def rect(self, x0, y0, x1, y1, color):
        for y in range(int(y0), int(y1)):
            for x in range(int(x0), int(x1)):
                self.put(x, y, color)

    def border(self, x0, y0, x1, y1, color, width=1):
        for i in range(width):
            self.rect(x0 + i, y0 + i, x1 - i, y0 + i + 1, color)
            self.rect(x0 + i, y1 - i - 1, x1 - i, y1 - i, color)
            self.rect(x0 + i, y0 + i, x0 + i + 1, y1 - i, color)
            self.rect(x1 - i - 1, y0 + i, x1 - i, y1 - i, color)

    def circle(self, cx, cy, radius, color):
        r2 = radius * radius
        for y in range(int(cy - radius) - 1, int(cy + radius) + 2):
            for x in range(int(cx - radius) - 1, int(cx + radius) + 2):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r2:
                    self.blend(x, y, color)

    def line(self, x0, y0, x1, y1, width, color):
        steps = max(abs(x1 - x0), abs(y1 - y0), 1)
        for i in range(int(steps) + 1):
            t = i / steps
            x = x0 + (x1 - x0) * t
            y = y0 + (y1 - y0) * t
            self.circle(x, y, width / 2.0, color)

    def triangle(self, p0, p1, p2, color):
        xs = [p0[0], p1[0], p2[0]]
        ys = [p0[1], p1[1], p2[1]]
        min_x, max_x = int(min(xs)), int(max(xs)) + 1
        min_y, max_y = int(min(ys)), int(max(ys)) + 1

        def sign(ax, ay, bx, by, cx, cy):
            return (ax - cx) * (by - cy) - (bx - cx) * (ay - cy)

        for y in range(min_y, max_y + 1):
            for x in range(min_x, max_x + 1):
                d1 = sign(x, y, p0[0], p0[1], p1[0], p1[1])
                d2 = sign(x, y, p1[0], p1[1], p2[0], p2[1])
                d3 = sign(x, y, p2[0], p2[1], p0[0], p0[1])
                has_neg = d1 < 0 or d2 < 0 or d3 < 0
                has_pos = d1 > 0 or d2 > 0 or d3 > 0
                if not (has_neg and has_pos):
                    self.blend(x, y, color)

    def save(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        raw = bytearray()
        for row in self.pixels:
            raw.append(0)
            for r, g, b, a in row:
                raw.extend((r, g, b, a))

        def chunk(tag, data):
            body = tag + data
            return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

        png = b"\x89PNG\r\n\x1a\n"
        png += chunk(b"IHDR", struct.pack(">IIBBBBB", self.width, self.height, 8, 6, 0, 0, 0))
        png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        png += chunk(b"IEND", b"")
        path.write_bytes(png)


def icon_background(canvas, color, border):
    canvas.rect(0, 0, canvas.width, canvas.height, color)
    canvas.border(0, 0, canvas.width, canvas.height, border, 3)


def make_gpt_icon():
    c = Canvas(64, 64)
    icon_background(c, (70, 16, 16, 255), (220, 70, 60, 255))
    # 竖直的刀身
    c.triangle((32, 8), (25, 24), (39, 24), (255, 190, 180, 255))
    c.rect(29, 24, 35, 42, (255, 220, 215, 255))
    # 护手与刀柄
    c.rect(20, 42, 44, 47, (255, 140, 120, 255))
    c.rect(29, 47, 35, 57, (140, 60, 40, 255))
    c.circle(32, 57, 4, (255, 140, 120, 255))
    c.save(OUT / "icons" / "gpt.png")


def make_claude_icon():
    c = Canvas(64, 64)
    icon_background(c, (14, 36, 76, 255), (70, 150, 255, 255))
    # 枪身与枪管
    c.rect(10, 25, 50, 35, (190, 225, 255, 255))
    c.rect(50, 27, 60, 33, (120, 180, 255, 255))
    # 弹匣与握把
    c.rect(22, 35, 31, 52, (120, 180, 255, 255))
    c.rect(36, 35, 43, 47, (90, 150, 230, 255))
    c.circle(48, 30, 3, (240, 250, 255, 255))
    c.save(OUT / "icons" / "claude.png")


def make_deepseek_icon():
    c = Canvas(64, 64)
    icon_background(c, (38, 18, 72, 255), (170, 100, 255, 255))
    # 导弹弹体（斜向）
    c.line(18, 48, 46, 20, 11, (215, 185, 255, 255))
    c.triangle((44, 18), (58, 6), (50, 24), (255, 230, 255, 255))
    # 尾翼
    c.triangle((16, 50), (8, 44), (20, 40), (150, 90, 235, 255))
    c.triangle((18, 52), (12, 60), (28, 52), (150, 90, 235, 255))
    # 尾焰
    c.line(14, 52, 6, 60, 5, (255, 150, 80, 255))
    c.save(OUT / "icons" / "deepseek.png")


def make_frontline_icon():
    c = Canvas(64, 64)
    icon_background(c, (46, 34, 18, 255), (255, 170, 60, 255))
    # 堡垒主体
    c.rect(12, 28, 52, 52, (230, 190, 120, 255))
    c.rect(12, 28, 52, 34, (255, 150, 50, 255))
    # 城垛
    for x in (12, 24, 36, 48):
        c.rect(x, 20, x + 6, 28, (255, 150, 50, 255))
    # 大门与炮塔
    c.rect(26, 38, 38, 52, (90, 60, 30, 255))
    c.circle(32, 16, 6, (255, 220, 150, 255))
    c.line(32, 16, 42, 10, 3, (255, 220, 150, 255))
    c.save(OUT / "icons" / "frontline.png")


def make_tech_icon():
    c = Canvas(128, 128)
    c.rect(0, 0, 128, 128, (18, 22, 34, 255))
    c.border(0, 0, 128, 128, (90, 170, 255, 255), 4)
    # 三个机甲色块呈三角排列
    c.circle(64, 38, 16, (220, 70, 60, 255))
    c.circle(38, 84, 16, (70, 150, 255, 255))
    c.circle(90, 84, 16, (170, 100, 255, 255))
    # 连线
    c.line(64, 38, 38, 84, 3, (150, 170, 200, 255))
    c.line(64, 38, 90, 84, 3, (150, 170, 200, 255))
    c.line(38, 84, 90, 84, 3, (150, 170, 200, 255))
    c.circle(64, 68, 6, (240, 240, 250, 255))
    c.save(OUT / "icons" / "tech.png")


def make_unit_sheet(filename, body_color, accent_color, weapon):
    frame = 48
    directions = 8
    sheet = Canvas(frame * directions, frame)
    for d in range(directions):
        angle = -math.pi / 2 + d * (math.pi / 4)  # 0 = 北，顺时针
        cx = d * frame + frame / 2
        cy = frame / 2
        # 深色描边底盘
        sheet.circle(cx, cy, 15, (20, 20, 26, 255))
        sheet.circle(cx, cy, 13, body_color)
        # 朝向标记（武器）
        dx = math.cos(angle)
        dy = math.sin(angle)
        if weapon == "blade":
            sheet.line(cx + dx * 4, cy + dy * 4, cx + dx * 21, cy + dy * 21, 4, accent_color)
        elif weapon == "gun":
            sheet.line(cx + dx * 4, cy + dy * 4, cx + dx * 20, cy + dy * 20, 5, accent_color)
            sheet.circle(cx + dx * 20, cy + dy * 20, 3, (240, 250, 255, 255))
        else:
            sheet.line(cx + dx * 4, cy + dy * 4, cx + dx * 19, cy + dy * 19, 7, accent_color)
            sheet.triangle(
                (cx + dx * 24, cy + dy * 24),
                (cx + dx * 14 - dy * 5, cy + dy * 14 + dx * 5),
                (cx + dx * 14 + dy * 5, cy + dy * 14 - dx * 5),
                (255, 235, 255, 255),
            )
        # 核心
        sheet.circle(cx, cy, 4, accent_color)
    sheet.save(OUT / "entity" / filename)


def make_frontline_sprite():
    c = Canvas(160, 160)
    # 地基阴影
    c.rect(14, 26, 146, 142, (20, 20, 24, 120))
    # 主体
    c.rect(18, 22, 142, 136, (120, 96, 56, 255))
    c.rect(18, 22, 142, 44, (255, 150, 50, 255))
    c.border(18, 22, 142, 136, (70, 52, 30, 255), 4)
    # 城垛
    for x in range(24, 140, 20):
        c.rect(x, 10, x + 10, 24, (255, 150, 50, 255))
        c.border(x, 10, x + 10, 24, (70, 52, 30, 255), 2)
    # 装甲板
    c.rect(34, 58, 126, 118, (170, 140, 86, 255))
    c.border(34, 58, 126, 118, (70, 52, 30, 255), 3)
    # 大门
    c.rect(64, 78, 96, 118, (60, 42, 24, 255))
    c.rect(68, 82, 92, 118, (30, 22, 14, 255))
    # 中央雷达与指示灯
    c.circle(80, 48, 12, (255, 220, 150, 255))
    c.circle(80, 48, 6, (255, 90, 60, 255))
    c.line(80, 48, 110, 30, 4, (255, 220, 150, 255))
    # 两侧炮塔
    for tx in (28, 132):
        c.circle(tx, 96, 10, (90, 90, 100, 255))
        c.circle(tx, 96, 5, (200, 200, 210, 255))
    c.save(OUT / "entity" / "frontline.png")


def main():
    make_gpt_icon()
    make_claude_icon()
    make_deepseek_icon()
    make_frontline_icon()
    make_tech_icon()
    make_unit_sheet("gpt-mech.png", (200, 50, 44, 255), (255, 200, 190, 255), "blade")
    make_unit_sheet("claude-mech.png", (40, 110, 210, 255), (190, 225, 255, 255), "gun")
    make_unit_sheet("deepseek-mech.png", (120, 60, 200, 255), (215, 185, 255, 255), "missile")
    make_frontline_sprite()
    print("已生成占位素材：", OUT)


if __name__ == "__main__":
    main()
