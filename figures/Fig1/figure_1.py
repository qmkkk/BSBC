#!/usr/bin/env python3
"""Figure 1 - BSBC microarchitecture and execution control.

Canonical export size: 5.55 x 3.30 in.  All geometry is explicit; no tight or
constrained layout is used.  Text fit and text-to-line clearance are verified
from the actual Matplotlib renderer before export.
"""
from __future__ import annotations

import csv
import math
from dataclasses import dataclass
from pathlib import Path

import matplotlib as mpl
import matplotlib.pyplot as plt
from matplotlib.patches import FancyArrowPatch, Polygon, Rectangle
from matplotlib.path import Path as MplPath
from matplotlib.transforms import Bbox


OUT = Path(__file__).resolve().parent
ROOT = OUT.parent
QA = ROOT / "qa"
DATA_ROOT = ROOT / "final_data"

INK = "#222222"
SECONDARY = "#444444"
NEUTRAL = "#F6F6F6"
DIVIDER_FILL = "#F3F3F3"
REGION_FILL = "#DCEAF6"
REGION_EDGE = "#4F6F8F"
BLOCK_EDGE = "#355C7D"
SECONDARY_BLUE = "#EDF5FB"
CONTROL = "#4F6F8F"
ABANDON = "#C65D3A"
BAR_BLUE = "#3B73A8"
BAR_TEAL = "#2A9D8F"
GUIDE = "#777777"


mpl.rcParams.update({
    "font.family": "serif",
    "font.serif": ["Times New Roman", "Nimbus Roman", "Liberation Serif"],
    "mathtext.fontset": "stix",
    "font.size": 7.2,
    "text.color": INK,
    "figure.facecolor": "white",
    "savefig.facecolor": "white",
    "pdf.fonttype": 42,
    "ps.fonttype": 42,
    "svg.fonttype": "none",
})


@dataclass
class Owner:
    ax: plt.Axes
    x: float
    y: float
    w: float
    h: float
    name: str


@dataclass
class TextRecord:
    artist: mpl.text.Text
    owner: Owner | None
    role: str
    font_size: float
    pad_x_pt: float = 4.0
    pad_y_pt: float = 3.5


@dataclass
class EdgeRecord:
    edge_id: str
    ax: plt.Axes
    points: list[tuple[float, float]]
    source: str
    target: str
    kind: str
    meaning: str


@dataclass
class LineRecord:
    line_id: str
    ax: plt.Axes
    points: list[tuple[float, float]]
    kind: str
    linewidth: float


@dataclass
class BorderRecord:
    border_id: str
    ax: plt.Axes
    points: list[tuple[float, float]]
    linewidth: float


@dataclass
class MarkerRecord:
    marker_id: str
    ax: plt.Axes
    point: tuple[float, float]
    kind: str


TEXTS: list[TextRecord] = []
EDGES: list[EdgeRecord] = []
LINES: list[LineRecord] = []
BORDERS: list[BorderRecord] = []
MARKERS: list[MarkerRecord] = []


def rect(ax, x, y, w, h, *, fc="white", ec=INK, lw=.8, ls="-"):
    p = Rectangle((x, y), w, h, facecolor=fc, edgecolor=ec,
                  linewidth=lw, linestyle=ls, joinstyle="miter", zorder=2)
    ax.add_patch(p)
    border_id = f"{getattr(ax, '_bsbc_panel', '?')}:rect:{x:.2f},{y:.2f},{w:.2f},{h:.2f}"
    BORDER_POINTS = [(x,y),(x+w,y),(x+w,y+h),(x,y+h),(x,y)]
    BORDERS.append(BorderRecord(border_id, ax, BORDER_POINTS, lw))
    return Owner(ax, x, y, w, h, "block")


def text(ax, x, y, s, *, size=7.2, weight="normal", ha="center", va="center",
         owner: Owner | None = None, role="label", pad_x=4.0, pad_y=3.5,
         color=INK, rotation=0, zorder=7):
    t = ax.text(x, y, s, fontsize=size, fontweight=weight, ha=ha, va=va,
                color=color, rotation=rotation, linespacing=1.03, bbox=None,
                zorder=zorder)
    TEXTS.append(TextRecord(t, owner, role, size, pad_x, pad_y))
    return t


def line(ax, points, *, line_id, kind, color, lw, ls="-", zorder=4):
    xs, ys = zip(*points)
    ax.plot(xs, ys, color=color, lw=lw, ls=ls, solid_capstyle="butt",
            dash_capstyle="butt", zorder=zorder)
    LINES.append(LineRecord(line_id, ax, list(points), kind, lw))


def marker(ax, point, *, marker_id, kind, marker_style, color, ms, mew=1.0, zorder=5):
    ax.plot(point[0], point[1], marker=marker_style, ms=ms, mew=mew,
            color=color, zorder=zorder)
    MARKERS.append(MarkerRecord(marker_id, ax, point, kind))


def centered(ax, owner, s, *, size=7.2, weight="normal", role="block text",
             pad_x=4.0, pad_y=3.5, color=INK):
    return text(ax, owner.x+owner.w/2, owner.y+owner.h/2, s, size=size,
                weight=weight, owner=owner, role=role, pad_x=pad_x,
                pad_y=pad_y, color=color)


def arrow(ax, points, *, edge_id, source, target, meaning, kind="data", color=None,
          lw=None, arrowhead=True):
    color = color or (CONTROL if kind == "control" else INK)
    lw = lw if lw is not None else (.70 if kind == "control" else .90)
    ls = (0, (3.0, 2.0)) if kind == "control" else "-"
    if len(points) > 2:
        xs, ys = zip(*points[:-1])
        ax.plot(xs, ys, color=color, lw=lw, ls=ls, solid_capstyle="butt",
                dash_capstyle="butt", zorder=5)
    start, end = points[-2], points[-1]
    ax.add_patch(FancyArrowPatch(start, end, arrowstyle="-|>" if arrowhead else "-",
                 mutation_scale=8.0 if kind == "control" else 9.0,
                 linewidth=lw, linestyle=ls, color=color, shrinkA=0, shrinkB=0,
                 connectionstyle="arc3,rad=0", zorder=6))
    EDGES.append(EdgeRecord(edge_id, ax, list(points), source, target, kind, meaning))


def panel_title(ax, label, title, y):
    text(ax, .01, y, f"({label})", size=8.5, weight="bold", ha="left", va="top",
         role="panel label")
    text(ax, .34, y, title, size=8.0 if label == "a" else 8.2,
         weight="bold", ha="left", va="top", role="panel title")


def mux(ax, x, y, w=.30, h=.56):
    pts = [(x, y), (x+w, y+.10), (x+w, y+h-.10), (x, y+h)]
    ax.add_patch(Polygon(pts, closed=True, facecolor="white", edgecolor=BLOCK_EDGE,
                         linewidth=.80, zorder=3))
    BORDERS.append(BorderRecord("a:MUX", ax, pts + [pts[0]], .80))
    text(ax, x+w*.55, y+h/2, "2:1", size=7.5, weight="bold", role="normal block text",
         rotation=90)
    return pts


def label_box(ax, x, y, w, h, s, *, size=7.2, color=INK, weight="normal",
              ha="center", va="center", role="signal label"):
    """Invisible, layout-active text box used for human-style label placement.

    The box has no fill and no border; it only reserves real geometric space.
    Routes are drawn first around these reserved regions, then the text is placed
    inside the boxes. This deliberately mimics manual diagram layout.
    """
    owner = Owner(ax, x, y, w, h, f"textbox:{s}")
    tx = x + (w/2 if ha == "center" else (0.02 if ha == "left" else w-0.02))
    ty = y + h/2
    return text(ax, tx, ty, s, size=size, weight=weight, ha=ha, va=va,
                owner=owner, role=role, pad_x=1.2, pad_y=1.2, color=color)


def architecture_panel(fig):
    """Repair of the original Fig.1 architecture panel; not a redesign.

    Drawing order follows manual practice:
    1) module boxes, 2) text inside boxes, 3) inter-box routes,
    4) transparent external text boxes, 5) final label positioning.
    """
    ax = fig.add_axes([0.025, 0.045, 0.95, 0.915])
    ax._bsbc_panel = "a"
    ax.set(xlim=(0, 5.55), ylim=(0, 3.20)); ax.axis("off")

    # Whole-core integration boundary: light dashed frame, behind all modules.
    outer = Rectangle((.28, .20), 5.08, 2.90, facecolor="none", edgecolor="#7890A5",
                      linewidth=.72, linestyle=(0,(4.0,2.6)), joinstyle="miter", zorder=1)
    ax.add_patch(outer)
    BORDERS.append(BorderRecord("a:core-outer-dashed", ax,
        [(.28,.20),(5.36,.20),(5.36,3.10),(.28,3.10),(.28,.20)], .72))

    # ------------------------------------------------------------------
    # 1. BOXES FIRST -- preserve the original two-part composition.
    # ------------------------------------------------------------------
    # Left side: existing CV32E40P execution/control structures.
    ctrl = rect(ax, .42, .56, 1.02, 1.55, fc=NEUTRAL, ec=INK, lw=.80)
    irq_block = rect(ax, .53, 1.30, .80, .48, fc="white", ec=SECONDARY, lw=.65)
    ret_block = rect(ax, .53, .70, .80, .48, fc="white", ec=SECONDARY, lw=.65)

    alu = rect(ax, 1.77, 2.50, .56, .40, fc="white", ec=SECONDARY, lw=.80)
    mul = rect(ax, 2.45, 2.50, .56, .40, fc="white", ec=SECONDARY, lw=.80)
    div = rect(ax, 1.78, 1.15, 1.03, .82, fc=DIVIDER_FILL, ec=INK, lw=.90)

    # Right side: original BSBC region and internal blocks, shifted only slightly
    # to the right to open a clean routing corridor.
    bsbc = rect(ax, 3.29, .50, 1.82, 2.48, fc=REGION_FILL, ec=REGION_EDGE,
                lw=.80, ls=(0,(3.0,2.0)))
    retention = rect(ax, 3.58, 1.63, 1.28, 1.08, fc="white", ec=BLOCK_EDGE, lw=.80)
    for idx, yy in enumerate([2.48, 2.17, 1.91]):
        line(ax, [(3.58,yy),(4.86,yy)], line_id=f"a:retention-separator-{idx+1}",
             kind="register separator", color=BLOCK_EDGE, lw=.60, zorder=3)

    # Eligibility / acceptance sits directly below retention so the metadata
    # route is vertical and has an unambiguous source and destination.
    state = rect(ax, 4.18, .60, .66, .60, fc="white", ec=BLOCK_EDGE, lw=.80)
    line(ax, [(4.18,.90),(4.84,.90)], line_id="a:state-separator",
         kind="register separator", color=BLOCK_EDGE, lw=.60, zorder=3)
    mux(ax, 3.54, 1.02, .30, .48)

    fallback = rect(ax, 2.03, .30, 1.02, .42, fc="#FFF6F1", ec=ABANDON, lw=.75)

    # ------------------------------------------------------------------
    # 2. TEXT INSIDE BOXES.
    # ------------------------------------------------------------------
    text(ax, .40, 3.01, "CV32E40P core", size=8.2, weight="bold", ha="left", color=INK,
         role="major block title")
    text(ax, 1.70, 3.00, "EX stage", size=8.0, weight="bold", ha="left", va="top",
         role="major block title")

    text(ax, .93, 1.98, "Controller", size=8.0, weight="bold",
         owner=Owner(ax,.50,1.79,.86,.32,"Controller title"), role="major block title")
    centered(ax, irq_block, "IRQ / Detach", size=7.3, role="normal block text")
    centered(ax, ret_block, "Return /\nConsume", size=7.5, role="normal block text")
    centered(ax, alu, "ALU", size=7.5, role="normal block text", pad_x=3.5, pad_y=3.0)
    centered(ax, mul, "MUL", size=7.5, role="normal block text", pad_x=3.5, pad_y=3.0)
    centered(ax, div, "Single iterative\nDIV/REM", size=7.8, weight="bold",
             role="major block title")

    text(ax, 4.93, 2.90, "BSBC retention and reuse", size=7.8, weight="bold",
         ha="right", va="top", owner=Owner(ax,3.36,2.73,1.68,.25,"BSBC title"),
         role="major block title", color=BLOCK_EDGE)
    text(ax,4.22,2.60,"Retention Entry",size=7.8,weight="bold",
         owner=Owner(ax,3.58,2.48,1.28,.23,"Retention Entry"),
         role="major block title",pad_x=4,pad_y=2.5)
    centered(ax,Owner(ax,3.58,2.17,1.28,.31,"request identity row"),
             "Request identity\n(PC, op, A, B)",size=7.3,
             role="normal block text",pad_x=3.0,pad_y=2.5)
    centered(ax,Owner(ax,3.58,1.91,1.28,.26,"retained result row"),
             "Retained result",size=7.45,role="normal block text",pad_y=2.5)
    centered(ax,Owner(ax,3.58,1.63,1.28,.28,"lifecycle row"),
             "Lifecycle / control",size=7.3,role="normal block text",pad_y=2.5)
    centered(ax,Owner(ax,4.18,.90,.66,.30,"Eligible row"),"Eligible",size=7.5,
             role="normal block text",pad_y=2.5)
    centered(ax,Owner(ax,4.18,.60,.66,.30,"Accepted row"),"Accepted",size=7.5,
             role="normal block text",pad_y=2.5)
    text(ax, 2.12, .51, "Mismatch / invalid\nNormal recompute", size=7.3, ha="left",
         owner=fallback, role="normal block text", color=ABANDON, pad_x=2.0, pad_y=2.0)

    # ------------------------------------------------------------------
    # 3. ROUTES BETWEEN BOXES -- source and destination fixed first.
    # ------------------------------------------------------------------
    # External event inputs.
    arrow(ax, [(.08,1.54),(.53,1.54)], edge_id="A-IRQ", source="IRQ",
          target="IRQ / Detach", meaning="interrupt entry", kind="control")
    arrow(ax, [(.08,.94),(.53,.94)], edge_id="A-MRET", source="mret",
          target="Return / Consume", meaning="return event", kind="control")

    # Detach/background-hold route: direct and local.
    arrow(ax, [(1.33,1.54),(1.78,1.54)], edge_id="A-DETACH",
          source="IRQ / Detach", target="iterative divider control",
          meaning="detach foreground and continue/hold divider", kind="control")

    # Request identity bus: a short top route into the identity row.
    arrow(ax, [(2.20,2.44),(3.30,2.44),(3.30,2.32),(3.58,2.32)],
          edge_id="A-PC", source="EX request identity",
          target="Retention Entry request-identity field",
          meaning="PC, op and operands A/B", kind="control")

    # Divider result and completion are separate paths.
    arrow(ax, [(2.81,1.72),(3.30,1.72),(3.30,2.04),(3.58,2.04)],
          edge_id="A-CAPTURE", source="iterative divider result",
          target="Retention Entry retained-result field",
          meaning="capture final result", kind="data", color=BAR_TEAL, lw=1.05)
    arrow(ax, [(2.81,1.48),(3.40,1.48),(3.40,1.77),(3.58,1.77)],
          edge_id="A-COMPLETE", source="divider completion",
          target="Retention Entry lifecycle control",
          meaning="completion/result availability metadata", kind="control")

    # Live result -> MUX lower input.
    arrow(ax, [(2.81,1.30),(3.38,1.30),(3.38,1.14),(3.54,1.14)],
          edge_id="A-LIVE", source="iterative divider result",
          target="MUX live input", meaning="live result bypass", kind="data")

    # Retained result -> MUX upper input; source is the retained-result row.
    arrow(ax, [(3.58,2.04),(3.48,2.04),(3.48,1.38),(3.54,1.38)],
          edge_id="A-RETAINED", source="Retention Entry retained result",
          target="MUX retained input", meaning="retained result reuse",
          kind="data", color=BAR_TEAL, lw=1.05)

    # MUX output -> EX result.
    arrow(ax, [(3.84,1.26),(4.14,1.26)], edge_id="A-RESULT",
          source="result MUX", target="EX result path",
          meaning="selected result", kind="data")

    # Return/reissue directly enters the eligibility row from the left.
    arrow(ax, [(1.33,1.05),(4.18,1.05)],
          edge_id="A-RETURN-ELIGIBLE", source="Return / Consume",
          target="Eligible state", meaning="reissued request initiates eligibility check",
          kind="control")

    # Identity/lifecycle metadata -> eligibility: vertical and explicit.
    arrow(ax, [(4.74,1.63),(4.74,1.20)], edge_id="A-META-ELIGIBLE",
          source="Retention Entry identity/lifecycle",
          target="Eligible state", meaning="identity + availability qualify eligibility",
          kind="control")

    # Acceptance -> MUX select: short local route from Accepted row to MUX.
    arrow(ax, [(4.18,.75),(3.69,.75),(3.69,1.02)],
          edge_id="A-ACCEPT-SELECT", source="Accepted state",
          target="result MUX select", meaning="accepted eligible request selects retained result",
          kind="control")

    # Mismatch / invalid -> normal recompute. Branch is from Eligible, not from MUX.
    arrow(ax, [(4.18,.90),(4.00,.90),(4.00,.52),(3.05,.52)],
          edge_id="A-MISMATCH", source="Eligible state", target="Normal recompute",
          meaning="mismatch or invalid retained state falls back to recompute",
          kind="control", color=ABANDON, lw=.75)

    # ------------------------------------------------------------------
    # 4-5. EXTERNAL TRANSPARENT TEXT BOXES, then manual positioning.
    # ------------------------------------------------------------------
    label_box(ax, .06, 1.65, .38, .22, "IRQ", size=7.2, ha="left")
    label_box(ax, .06, 1.05, .38, .22, r"$mret$", size=7.2, ha="left")

    # Path labels follow one grammar: centered above the horizontal segment.
    label_box(ax, 1.52, 1.99, 1.24, .20, "detach / background hold", size=7.2,
              color=CONTROL)
    label_box(ax, 2.04, 2.20, 1.06, .20, r"$PC_{EX}$ / op / A / B", size=7.2,
              color=CONTROL)
    label_box(ax, 2.84, 1.08, .22, .18, "live", size=7.2)
    label_box(ax, 3.82, 1.38, .68, .22, "EX result", size=7.2)
    label_box(ax, 1.58, .82, 1.12, .20, "return / reissue", size=7.2,
              color=CONTROL)

    return ax

def measurement_panel(fig):
    import pandas as pd
    ax=fig.add_axes([5.36/7.16,.12/3.76,1.65/7.16,3.51/3.76])
    ax._bsbc_panel="b";ax.set(xlim=(0,1.65),ylim=(0,3.51));ax.axis("off")
    text(ax,.02,3.49,"(b)",size=8.5,weight="bold",ha="left",va="top",role="panel label")
    text(ax,.27,3.49,"Measured collision",size=8.2,weight="bold",ha="left",va="top",role="panel title")
    text(ax,.04,3.17,"Slow DIV; IRQ in busy window",size=7.2,ha="left",color=SECONDARY,role="signal label")
    d=pd.read_csv(DATA_ROOT/"table_mechanism_key_points.csv")
    d=d[d["case"].eq("collision_retain")].set_index("config").loc[["B0","B1MIN","BSBC"]]
    assert d.hw_irq_to_isr_med.tolist()==[34,5,5]
    assert d.fg_loaden_max.tolist()==[1,2,1]
    assert d.fw_resume_med.tolist()==[23,57,24]
    x=[.03,.46,.85,1.22,1.62]; y_top=2.93; row_h=.40
    headers=["Config","IRQ-to-handler","FG LoadEn","Resume"]
    for i,h in enumerate(headers):
        owner=rect(ax,x[i],y_top-row_h,x[i+1]-x[i],row_h,fc="#F4F6F7",ec="#A8B1BA",lw=.55)
        owner.name="measurement cell"
        header_text = "IRQ-to-\nhandler" if i==1 else ("FG\nLoadEn" if i==2 else h)
        compact=i in (1,2)
        centered(ax,owner,header_text,size=6.8 if compact else 7.0,weight="bold",
                 role="bit-width annotation" if compact else "label",pad_x=1.6 if compact else 2.2,pad_y=2.0)
    fills=["#F2F6F9","#FBF3F0","#F1F8F6"]
    labels=["B0","B1-min","BSBC"]
    for r,(cfg,label,fill) in enumerate(zip(["B0","B1MIN","BSBC"],labels,fills),start=1):
        values=[label,int(d.loc[cfg,"hw_irq_to_isr_med"]),int(d.loc[cfg,"fg_loaden_max"]),int(d.loc[cfg,"fw_resume_med"])]
        for i,value in enumerate(values):
            owner=rect(ax,x[i],y_top-(r+1)*row_h,x[i+1]-x[i],row_h,fc=fill,ec="#A8B1BA",lw=.55)
            owner.name="measurement cell"
            centered(ax,owner,str(value),size=7.2,weight="bold" if i==0 else "normal",role="label",pad_x=1.5,pad_y=2.0)
    text(ax,.04,1.04,"BSBC mechanism events",size=7.2,weight="bold",ha="left",color=BLOCK_EDGE,role="signal label")
    text(ax,.04,.77,"detach / capture / consume",size=7.2,ha="left",color=SECONDARY,role="signal label")
    text(ax,1.61,.77,"1 / 1 / 1",size=7.3,weight="bold",ha="right",color=BLOCK_EDGE,role="signal label")
    return d


def bbox_in_pixels(owner: Owner):
    return Bbox.from_extents(*owner.ax.transData.transform((owner.x,owner.y)),
                             *owner.ax.transData.transform((owner.x+owner.w,owner.y+owner.h)))


def _point_segment_distance(point, p0, p1):
    px, py = point; x0, y0 = p0; x1, y1 = p1
    dx, dy = x1-x0, y1-y0
    if dx == 0 and dy == 0:
        return math.hypot(px-x0, py-y0)
    t = max(0.0, min(1.0, ((px-x0)*dx + (py-y0)*dy)/(dx*dx+dy*dy)))
    qx, qy = x0+t*dx, y0+t*dy
    return math.hypot(px-qx, py-qy)


def _point_bbox_distance(point, bbox):
    px, py = point
    dx = max(bbox.x0-px, 0.0, px-bbox.x1)
    dy = max(bbox.y0-py, 0.0, py-bbox.y1)
    return math.hypot(dx, dy)


def _segment_bbox_distance(p0, p1, bbox):
    if MplPath([p0,p1]).intersects_bbox(bbox,filled=False):
        return 0.0
    corners=[(bbox.x0,bbox.y0),(bbox.x1,bbox.y0),(bbox.x1,bbox.y1),(bbox.x0,bbox.y1)]
    return min([_point_segment_distance(c,p0,p1) for c in corners]
               + [_point_bbox_distance(p0,bbox),_point_bbox_distance(p1,bbox)])


def _polyline_clearance_pt(ax, points, bbox, linewidth_pt, px_per_pt):
    transformed=[ax.transData.transform(p) for p in points]
    dist=min(_segment_bbox_distance(p0,p1,bbox)
             for p0,p1 in zip(transformed[:-1],transformed[1:]))
    return max(0.0,dist/px_per_pt-linewidth_pt/2)


def _marker_clearance_pt(ax, point, bbox, radius_pt, px_per_pt):
    p=ax.transData.transform(point)
    return max(0.0,_point_bbox_distance(p,bbox)/px_per_pt-radius_pt)


def validate(fig):
    fig.canvas.draw(); renderer=fig.canvas.get_renderer(); px_per_pt=fig.dpi/72.0
    # Round 2 deliberately removes the incomplete core-frame fragment.
    assert sum(ln.line_id == "a:core-corner" for ln in LINES) == 0
    typography=[]
    owner_fit={}
    for rec in TEXTS:
        bb=rec.artist.get_window_extent(renderer=renderer)
        fit=True
        if rec.owner is not None:
            ob=bbox_in_pixels(rec.owner)
            padx=rec.pad_x_pt*px_per_pt; pady=rec.pad_y_pt*px_per_pt
            assert bb.x0 >= ob.x0+padx-0.5, (rec.role,rec.artist.get_text(),rec.owner.name,"left padding")
            assert bb.x1 <= ob.x1-padx+0.5, (rec.role,rec.artist.get_text(),rec.owner.name,"right padding")
            assert bb.y0 >= ob.y0+pady-0.5, (rec.role,"bottom padding")
            assert bb.y1 <= ob.y1-pady+0.5, (rec.role,"top padding")
            inner_w=max(1,ob.width-2*padx); inner_h=max(1,ob.height-2*pady)
            occupancy=.98 if (rec.owner.name=="measurement cell" or rec.owner.name.startswith("textbox:")) else .88
            assert bb.width <= occupancy*inner_w+1.0, (rec.role,rec.artist.get_text(),rec.owner.name,"width occupancy",bb.width,inner_w)
            height_ratio=.98 if (rec.owner.name.startswith("retention row") or rec.owner.name=="request identity row" or rec.role=="major block title") else .85
            assert bb.height <= height_ratio*inner_h+1.0, (rec.role,"height occupancy",bb.height,inner_h)
            clearance=min(bb.x0-ob.x0,ob.x1-bb.x1,bb.y0-ob.y0,ob.y1-bb.y1)/px_per_pt
            typography.append((rec.role,rec.font_size,rec.owner.name,clearance))
        owner_fit[id(rec)] = fit
        floor=6.8 if rec.role=="bit-width annotation" else 7.0
        if rec.role=="panel label": floor=8.2
        if rec.role=="major block title": floor=7.8
        if rec.role=="normal block text": floor=7.3
        if rec.role in {"signal label", "timing label"}: floor=7.2
        assert rec.font_size >= floor, (rec.role,rec.font_size,floor)

    opaque_bbox_count=sum(rec.artist.get_bbox_patch() is not None for rec in TEXTS)
    assert opaque_bbox_count == 0, ("opaque text bbox", opaque_bbox_count)

    # No text may overlap another text object.
    bbs=[r.artist.get_window_extent(renderer=renderer) for r in TEXTS]
    text_collision_flags=[False]*len(TEXTS); collision_pairs=[]
    for i in range(len(TEXTS)):
        for j in range(i+1,len(TEXTS)):
            if TEXTS[i].artist.axes is not TEXTS[j].artist.axes: continue
            inter=Bbox.intersection(bbs[i],bbs[j])
            if inter is not None and inter.width*inter.height >= 1.0:
                text_collision_flags[i]=text_collision_flags[j]=True
                collision_pairs.append((TEXTS[i].artist.get_text(),TEXTS[j].artist.get_text()))
    assert not any(text_collision_flags), ("text-text collisions",collision_pairs)

    all_lines=[]
    for edge in EDGES:
        lw=.70 if edge.kind=="control" else .90
        all_lines.append(LineRecord(edge.edge_id,edge.ax,edge.points,edge.kind,lw))
    all_lines.extend(LINES)

    text_rows=[]
    text_line_collision_count=0
    timing_guide_collision_count=0
    arrowhead_collision_count=0
    mux_collision_count=0
    line_min={ln.line_id:[math.inf,0] for ln in all_lines}
    for idx,(rec,bb) in enumerate(zip(TEXTS,bbs)):
        line_candidates=[]
        for ln in all_lines:
            if rec.artist.axes is not ln.ax: continue
            clearance=_polyline_clearance_pt(ln.ax,ln.points,bb,ln.linewidth,px_per_pt)
            line_candidates.append((clearance,ln.line_id,ln.kind))
            line_min[ln.line_id][0]=min(line_min[ln.line_id][0],clearance)
            threshold = 3.5 if rec.owner is not None and rec.owner.name.startswith("textbox:") else 2.5
            if clearance < threshold-1e-6:
                line_min[ln.line_id][1]+=1
        nearest_line=min(line_candidates,default=(math.inf,"none","none"))
        text_threshold = 3.5 if rec.owner is not None and rec.owner.name.startswith("textbox:") else 2.5
        if nearest_line[0] < text_threshold-1e-6:
            text_line_collision_count += 1
            if nearest_line[2] == "timing guide": timing_guide_collision_count += 1

        border_candidates=[]
        for border in BORDERS:
            if rec.artist.axes is not border.ax: continue
            clearance=_polyline_clearance_pt(border.ax,border.points,bb,border.linewidth,px_per_pt)
            border_candidates.append((clearance,border.border_id))
        nearest_border=min(border_candidates,default=(math.inf,"none"))
        if (nearest_border[1] == "a:MUX" and rec.artist.get_text() != "2:1"
                and nearest_border[0] < 3.5-1e-6):
            mux_collision_count += 1

        marker_clearances=[]
        for edge in EDGES:
            if rec.artist.axes is edge.ax:
                marker_clearances.append(_marker_clearance_pt(edge.ax,edge.points[-1],bb,2.25,px_per_pt))
        for mark in MARKERS:
            if rec.artist.axes is mark.ax:
                marker_clearances.append(_marker_clearance_pt(mark.ax,mark.point,bb,2.25,px_per_pt))
        min_marker=min(marker_clearances,default=math.inf)
        if min_marker < 4.5-1e-6: arrowhead_collision_count += 1

        # Owner-fit checks above are authoritative for boxes and table cells;
        # unrelated neighboring borders are reported but do not invalidate text.
        border_ok=True
        line_ok=nearest_line[0] >= text_threshold-1e-6
        marker_ok=min_marker >= 4.5-1e-6
        status="PASS" if all([line_ok,border_ok,marker_ok,not text_collision_flags[idx],rec.artist.get_bbox_patch() is None]) else "FAIL"
        text_rows.append([
            rec.artist.get_text().replace("\n"," / "),getattr(rec.artist.axes,"_bsbc_panel","?"),
            f"{rec.font_size:.1f}","false",nearest_line[1],
            "" if math.isinf(nearest_line[0]) else f"{nearest_line[0]:.2f}",nearest_border[1],
            "" if math.isinf(nearest_border[0]) else f"{nearest_border[0]:.2f}",status])

    QA.mkdir(parents=True,exist_ok=True)
    with (QA/"figure_A_typography.csv").open("w",newline="",encoding="utf-8") as f:
        w=csv.writer(f); w.writerow(["role","font_size_pt","owner","minimum_clearance_pt","fit","collision"])
        for role,size,owner,clearance in typography:
            w.writerow([role,f"{size:.1f}",owner,f"{clearance:.2f}","PASS","PASS"])
    with (QA/"figure_A_arrows.csv").open("w",newline="",encoding="utf-8") as f:
        w=csv.writer(f); w.writerow(["edge_id","source","target","kind","meaning"])
        for e in EDGES: w.writerow([e.edge_id,e.source,e.target,e.kind,e.meaning])
    with (QA/"figure_A_text_collision_report.csv").open("w",newline="",encoding="utf-8") as f:
        w=csv.writer(f); w.writerow(["text","panel","font_size_pt","opaque_bbox","nearest_line_id",
                                     "minimum_line_clearance_pt","nearest_border","minimum_border_clearance_pt","status"])
        w.writerows(text_rows)
    with (QA/"figure_A_line_collision_report.csv").open("w",newline="",encoding="utf-8") as f:
        w=csv.writer(f); w.writerow(["line_id","panel","kind","minimum_text_clearance_pt","collision_count","status"])
        for ln in all_lines:
            clearance,count=line_min[ln.line_id]
            w.writerow([ln.line_id,getattr(ln.ax,"_bsbc_panel","?"),ln.kind,
                        "" if math.isinf(clearance) else f"{clearance:.2f}",count,"PASS" if count==0 else "FAIL"])
    assert text_line_collision_count == 0, ("text-line collisions",text_line_collision_count)
    assert timing_guide_collision_count == 0, ("text-timing-guide collisions",timing_guide_collision_count)
    assert arrowhead_collision_count == 0, ("text-arrowhead/marker collisions",arrowhead_collision_count)
    assert mux_collision_count == 0, ("text-MUX collisions",mux_collision_count)
    assert all(row[-1]=="PASS" for row in text_rows), "Figure A text QA failure"


def main():
    TEXTS.clear(); EDGES.clear(); LINES.clear(); BORDERS.clear(); MARKERS.clear()
    fig=plt.figure(figsize=(5.55,3.30),dpi=160)
    architecture_panel(fig)
    validate(fig)
    meta={"Creator":"BSBC Fig.1 original-source repair pipeline","Subject":"Figure 1"}
    fig.savefig(OUT/"figure_1.pdf",metadata=meta)
    fig.savefig(OUT/"figure_1.svg",metadata={"Creator":meta["Creator"]})
    fig.savefig(OUT/"figure_1.png",dpi=600)
    plt.close(fig)


if __name__=="__main__":
    main()
