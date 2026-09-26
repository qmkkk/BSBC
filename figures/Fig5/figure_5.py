#!/usr/bin/env python3
from __future__ import annotations
from dataclasses import dataclass
from pathlib import Path
import json, math, subprocess
import cairosvg

OUT = Path(__file__).resolve().parent
QA = OUT / 'qa'

# Single-column, deliberately portrait rather than square.
W, H = 250.56, 367.20   # 3.48 x 5.10 in; use the vertical budget rather than compressing routes

# Fig.1-derived architecture palette.
INK = '#222222'
TEXT2 = '#4A4A4A'
REGION_FILL = '#EDF5FB'
REGION_EDGE = '#4F6F8F'
BLOCK_EDGE = '#355C7D'
CONTROL = '#4F6F8F'
DATA = '#2A9D8F'
NEG = '#C65D3A'
NEG_FILL = '#FFF5F0'
NEUTRAL = '#F7F7F7'
WHITE = '#FFFFFF'
FONT = 'Nimbus Roman No9 L, Times New Roman, Liberation Serif, serif'

parts=[]
def add(s): parts.append(s)
def esc(s):
    return s.replace('&','&amp;').replace('<','&lt;').replace('>','&gt;')

@dataclass
class Box:
    name: str
    x: float; y: float; w: float; h: float
    title: str
    lines: tuple[str,...]=()
    fill: str=WHITE
    stroke: str=BLOCK_EDGE
    sw: float=.80
    title_size: float=7.6
    text_size: float=6.65
    title_color: str=INK

@dataclass
class Region:
    name: str
    x: float; y: float; w: float; h: float
    title: str

@dataclass
class Label:
    name: str
    x: float; y: float; text: str
    size: float=6.7
    color: str=TEXT2
    weight: str='normal'
    anchor: str='middle'
    italic: bool=False


def rect(x,y,w,h,fill=WHITE,stroke=BLOCK_EDGE,sw=.8,rx=.4,dash=None,fill_opacity=None):
    ds=f' stroke-dasharray="{dash}"' if dash else ''
    fo=f' fill-opacity="{fill_opacity:.2f}"' if fill_opacity is not None else ''
    add(f'<rect x="{x:.2f}" y="{y:.2f}" width="{w:.2f}" height="{h:.2f}" rx="{rx:.2f}" fill="{fill}"{fo} stroke="{stroke}" stroke-width="{sw:.2f}"{ds}/>')


def text(x,y,s,size=7.0,color=INK,weight='normal',anchor='middle',italic=False,rotate=None):
    style='italic' if italic else 'normal'
    tf=f' transform="rotate({rotate:.1f} {x:.2f} {y:.2f})"' if rotate is not None else ''
    add(f'<text x="{x:.2f}" y="{y:.2f}" font-family="{FONT}" font-size="{size:.2f}" fill="{color}" font-weight="{weight}" font-style="{style}" text-anchor="{anchor}"{tf}>{esc(s)}</text>')


def line(points, stroke=INK, sw=.8, dash=None):
    d='M ' + ' L '.join(f'{x:.2f} {y:.2f}' for x,y in points)
    ds=f' stroke-dasharray="{dash}"' if dash else ''
    add(f'<path d="{d}" fill="none" stroke="{stroke}" stroke-width="{sw:.2f}" stroke-linecap="butt" stroke-linejoin="miter"{ds}/>')


def arrow(points, stroke=INK, sw=.8, dash=None, head=3.7):
    line(points, stroke, sw, dash)
    (x0,y0),(x1,y1)=points[-2],points[-1]
    dx,dy=x1-x0,y1-y0
    if abs(dx) >= abs(dy):
        s=1 if dx>0 else -1
        pts=[(x1,y1),(x1-s*head,y1-head*.62),(x1-s*head,y1+head*.62)]
    else:
        s=1 if dy>0 else -1
        pts=[(x1,y1),(x1-head*.62,y1-s*head),(x1+head*.62,y1-s*head)]
    add('<polygon points="'+' '.join(f'{x:.2f},{y:.2f}' for x,y in pts)+f'" fill="{stroke}" stroke="{stroke}" stroke-width="0.15"/>')


def draw_region(r:Region, title_mode='horizontal'):
    # Very light functional-zone tint; structure comes from the dashed outline, not a heavy fill.
    rect(r.x,r.y,r.w,r.h,REGION_FILL,REGION_EDGE,.78,.55,'3 2',0.30)
    if title_mode == 'horizontal':
        text(r.x+8,r.y+13,r.title,7.65,REGION_EDGE,'bold','start')
    elif title_mode == 'vertical-left':
        # Human-style side label: rotate -90 degrees so the text's baseline/bottom faces the main flow to the right.
        # The label occupies a dedicated left-side strip and never intersects a route.
        text(r.x+13,r.y+r.h-9,r.title,7.35,REGION_EDGE,'bold','start',False,-90)


def draw_box(b:Box):
    rect(b.x,b.y,b.w,b.h,b.fill,b.stroke,b.sw,.45)
    if b.lines:
        title_y=b.y+11.2
        text(b.x+b.w/2,title_y,b.title,b.title_size,b.title_color,'bold')
        sep=b.y+17.4
        line([(b.x,sep),(b.x+b.w,sep)],b.stroke,.45)
        if len(b.lines)==1:
            ys=[b.y+b.h-8.2]
        else:
            usable=b.h-22.0
            step=usable/len(b.lines)
            ys=[b.y+21.0+step*(i+.52) for i in range(len(b.lines))]
        for yy,s in zip(ys,b.lines):
            text(b.x+b.w/2,yy,s,b.text_size,TEXT2)
    else:
        text(b.x+b.w/2,b.y+b.h/2+2.3,b.title,b.title_size,b.title_color,'bold')


def draw_label(lb:Label):
    # Transparent text object placed only after routes are fixed.
    text(lb.x,lb.y,lb.text,lb.size,lb.color,lb.weight,lb.anchor,lb.italic)


def main_svg():
    add(f'<svg xmlns="http://www.w3.org/2000/svg" width="3.48in" height="5.10in" viewBox="0 0 {W:.2f} {H:.2f}">')
    add('<title>BSBC cross-interrupt execution topology</title>')
    rect(0,0,W,H,WHITE,WHITE,0,0)

    # ================================================================
    # 1) GLOBAL COMPOSITION / REGIONS FIRST
    # ================================================================
    r1=Region('entry',8,8,234.5,82,'Interrupt entry / detach')
    r2=Region('parallel',8,99,234.5,96,'Concurrent execution')
    r3=Region('reuse',8,203,234.5,156,'Return / request-aware reuse')
    draw_region(r1)
    draw_region(r2)
    draw_region(r3,'vertical-left')

    # ================================================================
    # 2) BOXES, THEN TEXT INSIDE BOXES
    # ================================================================
    fg=Box('foreground_div',20,41,82,32,'Foreground DIV/REM',fill=WHITE)
    detach=Box('irq_detach',140,41,78,32,'IRQ / Detach',fill=WHITE)

    isr=Box('isr',22,134,78,34,'ISR execution',fill=WHITE)
    bg=Box('background',137,130,86,42,'Background DIV/REM',('same physical divider',),fill=WHITE,
           title_size=7.1,text_size=6.25)

    # Lower region is rebuilt around a clean top-to-bottom information flow.
    # A dedicated left-side strip is reserved for the rotated section title.
    reissue=Box('reissue',50,220,80,32,'mret / reissue',fill=WHITE,title_size=7.15)
    retention=Box('retention',143,216,84,50,'Retention Entry',('identity: PC, op, A, B','result + valid'),fill=WHITE,
                  title_size=7.15,text_size=6.05)
    eligible=Box('eligible',35,286,110,34,'Eligible request?',('identity match + result available',),fill=WHITE,
                 title_size=7.15,text_size=5.95)
    consume=Box('consume',35,339,88,19,'On acceptance: consume',fill=WHITE,title_size=6.15)
    recompute=Box('recompute',145,339,88,19,'Mismatch / invalid: recompute',fill=NEG_FILL,stroke=NEG,title_color=NEG,title_size=5.72)

    for b in (fg,detach,isr,bg,reissue,retention,eligible,consume,recompute):
        draw_box(b)

    # ================================================================
    # 3) SOURCE -> DESTINATION ROUTES (NO LABELS YET)
    # ================================================================
    # Active DIV/REM reaches interrupt boundary; IRQ/Detach captures the event.
    arrow([(102,57),(140,57)],CONTROL,.78,'3 2')

    # Detach fans into foreground interrupt service and background continuation.
    # Separate entry points and orthogonal routes prevent a visual knot.
    arrow([(160,73),(160,123),(61,123),(61,134)],CONTROL,.78,'3 2')
    arrow([(198,73),(198,112),(180,112),(180,130)],DATA,.92,None)

    # Foreground completes ISR and returns/reissues. The route enters the lower region through
    # open space to the right of the vertical section title, then lands on the box top edge.
    arrow([(61,168),(61,208),(90,208),(90,220)],CONTROL,.78,'3 2')

    # Background completion is given a full, readable terminal run into Retention Entry.
    arrow([(180,172),(180,216)],DATA,1.0,None)

    # The reissued request now goes straight down into the eligibility gate: no unexplained U-shaped detour.
    arrow([(90,252),(90,286)],CONTROL,.78,'3 2')

    # Retained metadata/result enters the gate from the right through its own port.
    arrow([(185,266),(185,275),(163,275),(163,303),(145,303)],DATA,.95,None)

    # Outcomes from the eligibility gate have explicit shaft length before the arrowheads.
    arrow([(74,320),(74,329),(79,329),(79,339)],BLOCK_EDGE,.82,None)
    arrow([(118,320),(118,329),(189,329),(189,339)],NEG,.78,'3 2')

    # ================================================================
    # 4) EXTERNAL TEXT BOXES LAST
    # ================================================================
    labels=[
        Label('irq',119,51,'IRQ',6.55,REGION_EDGE,'bold'),
        Label('done',188,187,'done',6.3,DATA,'bold','start'),
    ]
    for lb in labels: draw_label(lb)

    add('</svg>')
    return ''.join(parts)


def main():
    svg=main_svg()
    (OUT/'figure_5.svg').write_text(svg,encoding='utf-8')
    cairosvg.svg2pdf(bytestring=svg.encode(),write_to=str(OUT/'figure_5.pdf'))
    cairosvg.svg2png(bytestring=svg.encode(),write_to=str(OUT/'figure_5.png'),output_width=2088,output_height=3060)
    cairosvg.svg2png(bytestring=svg.encode(),write_to=str(OUT/'figure_5_publication.png'),output_width=626,output_height=918)

    topology=[
        {'source':'Foreground DIV/REM','target':'IRQ / Detach','kind':'interrupt/control','route':'horizontal'},
        {'source':'IRQ / Detach','target':'ISR execution','kind':'control','route':'orthogonal'},
        {'source':'IRQ / Detach','target':'Background DIV/REM','kind':'preserved work','route':'orthogonal'},
        {'source':'ISR execution','target':'mret / reissue','kind':'control','route':'vertical'},
        {'source':'Background DIV/REM','target':'Retention Entry','kind':'completion/result','route':'vertical','label':'done'},
        {'source':'mret / reissue','target':'Eligible request?','kind':'control','route':'orthogonal'},
        {'source':'Retention Entry','target':'Eligible request?','kind':'retained metadata/result','route':'orthogonal'},
        {'source':'Eligible request?','target':'On acceptance: consume','kind':'accepted','route':'orthogonal'},
        {'source':'Eligible request?','target':'Mismatch / invalid: recompute','kind':'fallback','route':'orthogonal'},
    ]
    QA.mkdir(exist_ok=True)
    (QA/'topology_source_destination.json').write_text(json.dumps(topology,indent=2),encoding='utf-8')
    checks={
        'canvas_inches':[3.48,5.10],
        'placement':'single-column portrait',
        'double_column_abandoned':True,
        'baseline_policies_removed':True,
        'three_functional_regions':True,
        'regions_use_light_blue_fill_and_dashed_blue_outline':True,
        'no_black_outer_group_box':True,
        'no_curved_routes':True,
        'no_white_label_patches':True,
        'floating_labels':['IRQ','done'],
        'all_other_semantics_inside_boxes':True,
        'workflow':['global composition','regions/boxes','internal text','source-destination routes','external labels','global review','minimum arrow-run review'],
        'region_fill_opacity':0.30,
        'return_region_title_orientation':'vertical-left, rotate -90; text bottom/baseline faces main flow',
        'mret_to_eligible_route':'direct vertical',
        'minimum_visible_terminal_arrow_run_pt':10,
    }
    (QA/'figure_5_checks.json').write_text(json.dumps(checks,indent=2),encoding='utf-8')

if __name__=='__main__':
    main()
