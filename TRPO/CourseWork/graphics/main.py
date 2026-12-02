#!/usr/bin/env python3
"""Схема алгоритма отправки сообщения (ЗПОК) по ГОСТ 19.701-90 и СТП 01-2024 БГУИР.
 
  python3 send_message_flowchart.py
 
Результат в out/: send-message-sheet1..3.png|svg|pdf
и send-message.drawio (все листы, правится на https://app.diagrams.net).
 
Рисунок строится в миллиметрах и сохраняется в натуральную величину: вставляйте
в документ без масштабирования (ширина не более 165 мм). Параметры оформления
(СТП 01-2024, п. 2.5, 3.2): шрифт Times New Roman 14 пт, линии одной толщины,
стрелки с развалом 60 градусов, линии связи только горизонтальные и вертикальные.
"""
import math
import pathlib
import xml.sax.saxutils as sx
 
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Circle, FancyBboxPatch, Polygon, Rectangle
 
OUT = pathlib.Path(__file__).parent / "out"
FONT = "Liberation Serif"          # метрически совместим с Times New Roman
FS = 14                            # пт
LINE_PT = 1.0                      # около 0,35 мм
GAP = 8.0                          # мм между символами по вертикали
ARROW_L = 3.2                      # длина стрелки, мм (развал 60 градусов)
MARGIN = 3.0
MAX_W, MAX_H = 165.0, 245.0        # поле текста А4 и место под подпись
 
_fig = plt.figure(dpi=300)
_rend = _fig.canvas.get_renderer()
 
 
def measure(text):
    t = _fig.text(0, 0, text, fontsize=FS, fontfamily=FONT, linespacing=1.12)
    bb = t.get_window_extent(_rend)
    t.remove()
    return bb.width / 300 * 25.4, bb.height / 300 * 25.4
 
 
class Node:
    def __init__(self, nid, kind, text, side=None):
        self.id, self.kind, self.text, self.side = nid, kind, text, side
        self.tw, self.th = measure(text)
        self.cx = self.cy = 0.0
        self.w = self.h = 0.0
 
    def size(self):
        k = self.kind
        if k == "term":
            self.w, self.h = max(34, self.tw + 12), max(10, self.th + 4)
        elif k == "conn":
            self.w = self.h = 10
        elif k == "dec":
            self.w = self.tw + 2 * self.th + 5
            self.h = self.w / 2
        else:  # proc, predef, io
            self.w, self.h = self.tw + 9, max(12, self.th + 6)
            if k == "predef":
                self.w += 8
            if k == "io":
                self.w += 10
 
    def pt(self, port):
        x, y, w, h = self.cx, self.cy, self.w, self.h
        return {"t": (x, y - h / 2), "b": (x, y + h / 2),
                "l": (x - w / 2, y), "r": (x + w / 2, y)}[port]
 
 
class Sheet:
    def __init__(self, name):
        self.name, self.nodes, self.edges, self.labels = name, {}, [], []
 
    def add(self, nid, kind, text, side=None):
        self.nodes[nid] = Node(nid, kind, text, side)
        return self.nodes[nid]
 
    def layout(self, main_ids, side_gap=16.0):
        for n in self.nodes.values():
            n.size()
        groups = {}
        for n in self.nodes.values():
            if n.kind in ("proc", "predef", "io", "dec"):
                key = "dec" if n.kind == "dec" else "rect"      # прямоугольные символы одной ширины
                groups.setdefault((key, bool(n.side)), []).append(n)
        for ns in groups.values():                       # единая ширина однотипных символов
            w = max(n.w for n in ns)
            for n in ns:
                n.w = w
                if n.kind == "dec":
                    n.h = w / 2
        y = 0.0
        for i in main_ids:
            n = self.nodes[i]
            n.cx, n.cy = 0.0, y + n.h / 2
            y += n.h + GAP
        wmain = max(self.nodes[i].w for i in main_ids)
        sides = [n for n in self.nodes.values() if n.side]
        wside = max([n.w for n in sides], default=0)
        self.rx = wmain / 2 + side_gap + wside / 2       # ось бокового столбца
        for n in sides:
            anchor, dy = n.side
            n.cy = self.nodes[anchor].cy + dy
            n.cx = self.rx
 
    def edge(self, pts, label=None, label_at=None, arrow=True):
        self.edges.append((pts, arrow))
        if label:
            self.labels.append((label, label_at))
 
    def bounds(self):
        xs, ys = [], []
        for n in self.nodes.values():
            xs += [n.cx - n.w / 2, n.cx + n.w / 2]
            ys += [n.cy - n.h / 2, n.cy + n.h / 2]
        for e, _ in self.edges:
            for p in e:
                xs.append(p[0]); ys.append(p[1])
        return min(xs) - MARGIN, max(xs) + MARGIN, min(ys) - MARGIN, max(ys) + MARGIN
 
 
def arrow_poly(p_prev, p_tip):
    dx, dy = p_tip[0] - p_prev[0], p_tip[1] - p_prev[1]
    d = math.hypot(dx, dy)
    ux, uy = dx / d, dy / d
    nx, ny = -uy, ux
    half = ARROW_L * math.tan(math.radians(30))
    base = (p_tip[0] - ux * ARROW_L, p_tip[1] - uy * ARROW_L)
    return [p_tip, (base[0] + nx * half, base[1] + ny * half), (base[0] - nx * half, base[1] - ny * half)], base
 
 
def draw(sheet, path_stem):
    x0, x1, y0, y1 = sheet.bounds()
    W, H = x1 - x0, y1 - y0
    fig = plt.figure(figsize=(W / 25.4, H / 25.4), dpi=300)
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(x0, x1); ax.set_ylim(y1, y0); ax.axis("off")
    lw = dict(linewidth=LINE_PT, edgecolor="black", facecolor="white", joinstyle="miter")
    for n in sheet.nodes.values():
        x, y, w, h = n.cx, n.cy, n.w, n.h
        if n.kind == "term":
            ax.add_patch(FancyBboxPatch((x - w / 2, y - h / 2), w, h,
                                        boxstyle=f"round,pad=0,rounding_size={h / 2}", **lw))
        elif n.kind in ("proc", "predef"):
            ax.add_patch(Rectangle((x - w / 2, y - h / 2), w, h, **lw))
            if n.kind == "predef":
                for sgn in (-1, 1):
                    ax.plot([x + sgn * (w / 2 - 4)] * 2, [y - h / 2, y + h / 2], color="black", lw=LINE_PT)
        elif n.kind == "io":
            s = 5
            ax.add_patch(Polygon([(x - w / 2 + s, y - h / 2), (x + w / 2, y - h / 2),
                                  (x + w / 2 - s, y + h / 2), (x - w / 2, y + h / 2)], **lw))
        elif n.kind == "dec":
            ax.add_patch(Polygon([(x, y - h / 2), (x + w / 2, y), (x, y + h / 2), (x - w / 2, y)], **lw))
        elif n.kind == "conn":
            ax.add_patch(Circle((x, y), w / 2, **lw))
        ax.text(x, y, n.text, fontsize=FS, fontfamily=FONT, ha="center", va="center", linespacing=1.12)
    for pts, arrow in sheet.edges:
        line = pts
        if arrow:
            poly, base = arrow_poly(pts[-2], pts[-1])
            line = pts[:-1] + [base]
            ax.add_patch(Polygon(poly, closed=True, facecolor="black", edgecolor="black", linewidth=0.3))
        ax.plot([p[0] for p in line], [p[1] for p in line], color="black", lw=LINE_PT,
                solid_capstyle="butt", solid_joinstyle="miter")
    for text, (lx, ly) in sheet.labels:
        ax.text(lx, ly, text, fontsize=FS, fontfamily=FONT, ha="center", va="center")
    for ext, kw in (("png", dict(dpi=300)), ("svg", {}), ("pdf", {})):
        fig.savefig(f"{path_stem}.{ext}", **kw)
    plt.close(fig)
    return W, H
 
 
# ---------------------------------------------------------------------------
# Описание схемы
# ---------------------------------------------------------------------------
LBL_DY, LBL_DX = 3.4, 6.0
 
 
def yes(s, nid):
    n = s.nodes[nid]
    return ("Да", (n.cx + LBL_DX, n.pt("b")[1] + LBL_DY))
 
 
def no(s, nid):
    n = s.nodes[nid]
    return ("Нет", (n.pt("r")[0] + LBL_DX, n.pt("r")[1] - LBL_DY))
 
 
def build_sheet1():
    s = Sheet("Лист 1")
    s.add("start", "term", "Начало")
    s.add("inp", "io", "Ввод текста сообщения\nи выбор вложений")
    s.add("chk", "predef", "Проверка права отправки,\nдлины текста и вложений")
    s.add("ok", "dec", "Проверка\nпройдена?")
    s.add("enc", "predef", "Шифрование и подпись\nсообщения и вложений")
    s.add("save", "proc", "Сохранение сообщения в БД\n(статус «отправляется»)")
    s.add("send", "proc", "Отправка запроса\nна сервер (REST API)")
    s.add("net", "dec", "Сервер\nдоступен?")
    s.add("A", "conn", "А")
    s.add("err", "proc", "Вывод сообщения\nоб ошибке", side=("ok", 0))
    s.add("end", "term", "Конец", side=("ok", 0))
    s.add("que", "proc", "Помещение запроса в\nочередь, ожидание связи", side=("net", 0))
    s.layout(["start", "inp", "chk", "ok", "enc", "save", "send", "net", "A"])
    n = s.nodes
    n["end"].cy = n["err"].cy + n["err"].h / 2 + GAP + n["end"].h / 2
    P = lambda i, p: n[i].pt(p)
    e = s.edge
    for a, b in (("start", "inp"), ("inp", "chk"), ("chk", "ok")):
        e([P(a, "b"), P(b, "t")])
    e([P("ok", "b"), P("enc", "t")], *yes(s, "ok"))
    e([P("ok", "r"), P("err", "l")], *no(s, "ok"))
    e([P("err", "b"), P("end", "t")])
    for a, b in (("enc", "save"), ("save", "send"), ("send", "net")):
        e([P(a, "b"), P(b, "t")])
    e([P("net", "b"), P("A", "t")], *yes(s, "net"))
    e([P("net", "r"), P("que", "l")], *no(s, "net"))
    # повтор отправки: из очереди вправо, вверх и влево к линии перед блоком «Отправка запроса»
    yj = P("send", "t")[1] - 5.5
    xr = n["que"].cx + n["que"].w / 2 + 5
    e([P("que", "r"), (xr, n["que"].cy), (xr, yj), (0.0, yj)], arrow=False)
    return s
 
 
def build_sheet2():
    s = Sheet("Лист 2")
    s.add("A", "conn", "А")
    s.add("tok", "dec", "Токен сессии\nдействителен?")
    s.add("rig", "dec", "Есть право\nотправки в чате?")
    s.add("lim", "dec", "Размер и версия\nключа допустимы?")
    s.add("sv", "proc", "Сохранение сообщения в БД,\nвложений в хранилище")
    s.add("dl", "predef", "Доставка сообщения\nполучателям")
    s.add("okr", "proc", "Возврат клиенту\nподтверждения")
    s.add("B", "conn", "Б")
    s.add("er", "proc", "Возврат клиенту\nкода ошибки", side=("rig", 0))
    s.layout(["A", "tok", "rig", "lim", "sv", "dl", "okr", "B"], side_gap=17.0)
    n = s.nodes
    P = lambda i, p: n[i].pt(p)
    e = s.edge
    for a in ("A", "sv", "dl", "okr"):
        pass
    e([P("A", "b"), P("tok", "t")])
    e([P("tok", "b"), P("rig", "t")], *yes(s, "tok"))
    e([P("rig", "b"), P("lim", "t")], *yes(s, "rig"))
    e([P("lim", "b"), P("sv", "t")], *yes(s, "lim"))
    e([P("sv", "b"), P("dl", "t")])
    e([P("dl", "b"), P("okr", "t")])
    e([P("okr", "b"), P("B", "t")])
    # три «Нет» сходятся в один вход блока «Возврат клиенту кода ошибки»
    xe = n["er"].cx - n["er"].w / 2 - 7
    yer = n["er"].cy
    e([P("rig", "r"), P("er", "l")], *no(s, "rig"))
    e([P("tok", "r"), (xe, P("tok", "r")[1]), (xe, yer)], *no(s, "tok"), arrow=False)
    e([P("lim", "r"), (xe, P("lim", "r")[1]), (xe, yer)], *no(s, "lim"), arrow=False)
    yj = P("B", "t")[1] - 5.5
    e([P("er", "b"), (n["er"].cx, yj), (0.0, yj)], arrow=False)
    return s
 
 
def build_sheet3():
    s = Sheet("Лист 3")
    s.add("B", "conn", "Б")
    s.add("res", "dec", "Отправка\nуспешна?")
    s.add("done", "proc", "Установка статуса\n«отправлено»")
    s.add("end", "term", "Конец")
    s.add("fail", "proc", "Установка статуса «не\nотправлено», показ причины", side=("res", 0))
    s.layout(["B", "res", "done", "end"], side_gap=17.0)
    n = s.nodes
    P = lambda i, p: n[i].pt(p)
    e = s.edge
    e([P("B", "b"), P("res", "t")])
    e([P("res", "b"), P("done", "t")], *yes(s, "res"))
    e([P("res", "r"), P("fail", "l")], *no(s, "res"))
    e([P("done", "b"), P("end", "t")])
    yj = P("end", "t")[1] - 5.5
    e([P("fail", "b"), (n["fail"].cx, yj), (0.0, yj)], arrow=False)
    return s
 
 
# ---------------------------------------------------------------------------
# draw.io (редактируемый вариант)
# ---------------------------------------------------------------------------
SC = 4.0  # пикселей на мм
 
 
def drawio_page(sheet, pid):
    x0, x1, y0, y1 = sheet.bounds()
    X = lambda v: round((v - x0) * SC, 1)
    Y = lambda v: round((v - y0) * SC, 1)
    base = f"fontFamily=Times New Roman;fontSize={FS};strokeWidth=1.4;html=1;whiteSpace=wrap;fillColor=#ffffff;strokeColor=#000000;fontColor=#000000;"
    styles = {
        "term": "rounded=1;arcSize=50;" + base,
        "proc": "rounded=0;" + base,
        "predef": "shape=process;size=%.3f;" % (4 / 80) + base,
        "dec": "rhombus;" + base,
        "io": "shape=parallelogram;perimeter=parallelogramPerimeter;fixedSize=1;size=%d;" % (5 * SC) + base,
        "conn": "ellipse;aspect=fixed;" + base,
    }
    cells = ['<mxCell id="0"/>', '<mxCell id="1" parent="0"/>']
    for n in sheet.nodes.values():
        cells.append(
            f'<mxCell id="{pid}-{n.id}" value="{sx.escape(n.text.replace(chr(10), " "))}" '
            f'style="{styles[n.kind]}" vertex="1" parent="1"><mxGeometry x="{X(n.cx - n.w / 2)}" '
            f'y="{Y(n.cy - n.h / 2)}" width="{round(n.w * SC, 1)}" height="{round(n.h * SC, 1)}" as="geometry"/></mxCell>')
    for k, (pts, arrow) in enumerate(sheet.edges):
        pts = [(X(p[0]), Y(p[1])) for p in pts]
        mids = "".join(f'<mxPoint x="{x}" y="{y}"/>' for x, y in pts[1:-1])
        arr = f'<Array as="points">{mids}</Array>' if mids else ""
        cells.append(
            f'<mxCell id="{pid}-e{k}" style="endArrow={"block" if arrow else "none"};endFill=1;endSize=8;html=1;rounded=0;strokeWidth=1.4;strokeColor=#000000;" '
            f'edge="1" parent="1"><mxGeometry relative="1" as="geometry">'
            f'<mxPoint x="{pts[0][0]}" y="{pts[0][1]}" as="sourcePoint"/>'
            f'<mxPoint x="{pts[-1][0]}" y="{pts[-1][1]}" as="targetPoint"/>{arr}</mxGeometry></mxCell>')
    for k, (text, (lx, ly)) in enumerate(sheet.labels):
        cells.append(
            f'<mxCell id="{pid}-l{k}" value="{text}" style="text;html=1;align=center;verticalAlign=middle;'
            f'fontFamily=Times New Roman;fontSize={FS};" vertex="1" parent="1">'
            f'<mxGeometry x="{X(lx) - 20}" y="{Y(ly) - 12}" width="40" height="24" as="geometry"/></mxCell>')
    return (f'<diagram name="{sheet.name}" id="{pid}"><mxGraphModel dx="1200" dy="800" grid="1" gridSize="10" '
            f'page="1" pageWidth="827" pageHeight="1169"><root>{"".join(cells)}</root></mxGraphModel></diagram>')
 
 
def main():
    OUT.mkdir(exist_ok=True)
    sheets = [build_sheet1(), build_sheet2(), build_sheet3()]
    for i, sh in enumerate(sheets, 1):
        W, H = draw(sh, str(OUT / f"send-message-sheet{i}"))
        ok = "OK" if (W <= MAX_W and H <= MAX_H) else "ПРЕВЫШЕНИЕ"
        print(f"{sh.name}: {W:.0f} x {H:.0f} мм  ({ok}, предел {MAX_W:.0f} x {MAX_H:.0f})  символов: {len(sh.nodes)}")
    xml = ('<mxfile host="app.diagrams.net">' + drawio_page(sheets[0], "s1") + drawio_page(sheets[1], "s2") + drawio_page(sheets[2], "s3") + "</mxfile>")
    (OUT / "send-message.drawio").write_text(xml, encoding="utf-8")
 
 
if __name__ == "__main__":
    main()
 
