#!/usr/bin/env python3
from __future__ import annotations
from pathlib import Path
import json
import numpy as np
import pandas as pd
import matplotlib as mpl
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D

OUT = Path(__file__).resolve().parent
ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / 'final_data'
QA = ROOT / 'qa'

INK = '#222222'
AXIS = '#40474E'
GRID = '#DCE2E7'
MUTED = '#727A81'
# Match the accepted bright result palette used by the current Fig.2/Fig.3.
COL = {'B0':'#5AA7DC','B1MIN':'#ED8D73','BSBC':'#55BFAF'}
DISP = {'B0':'B0','B1MIN':'B1-min','BSBC':'BSBC'}
MARK = {'B0':'o','B1MIN':'s','BSBC':'D'}
LS = {'B0':'-','B1MIN':'--','BSBC':'-.'}
CFG = ['B0','B1MIN','BSBC']

mpl.rcParams.update({
    'font.family':'serif',
    'font.serif':['Nimbus Roman','Times New Roman','Liberation Serif'],
    'mathtext.fontset':'stix',
    'font.size':7.0,
    'axes.labelsize':7.3,
    'xtick.labelsize':6.7,
    'ytick.labelsize':6.7,
    'legend.fontsize':6.9,
    'axes.edgecolor':AXIS,
    'axes.linewidth':0.65,
    'text.color':INK,
    'figure.facecolor':'white',
    'savefig.facecolor':'white',
    'pdf.fonttype':42,
    'ps.fonttype':42,
    'svg.fonttype':'none',
})

def style(ax):
    ax.spines['top'].set_visible(False)
    ax.spines['right'].set_visible(False)
    ax.tick_params(length=2.2, width=.55, pad=2, color=AXIS)
    ax.grid(True, color=GRID, lw=.42, ls=(0,(2,2)), zorder=0)
    ax.set_axisbelow(True)


def below_caption(ax, text, y=-0.24):
    ax.text(0.5, y, text, transform=ax.transAxes, ha='center', va='top',
            fontsize=7.35, fontweight='bold', clip_on=False)


def evidence(ax, p):
    ax.axis('off')
    ax.set_xlim(0,1); ax.set_ylim(0,1)
    # No explanatory callouts: only the two measured quantities and their values.
    ax.text(.26,.74,'Total cycles',ha='center',va='center',fontsize=7.15,fontweight='bold')
    ax.text(.76,.74,'Arm-to-ISR marker',ha='center',va='center',fontsize=7.15,fontweight='bold')
    for y,cfg in zip([.56,.34,.12],CFG):
        r = p[p.config==cfg].iloc[0]
        cyc = float(r.total_cycles); lat = float(r.lat_avg)
        ax.text(.02,y,DISP[cfg],ha='left',va='center',fontsize=6.7,
                color=COL[cfg],fontweight='bold' if cfg=='BSBC' else 'normal')
        # total cycles local scale
        x0,x1=.11,.46; xx=x0+(cyc-32000)/(39500-32000)*(x1-x0)
        ax.plot([x0,xx],[y,y],color=COL[cfg],lw=1.15,alpha=.62)
        ax.plot(xx,y,marker=MARK[cfg],ms=4.4,mfc='white' if cfg=='BSBC' else COL[cfg],
                mec=COL[cfg],mew=.9)
        ax.text(xx+.009,y,f'{int(cyc):,}',ha='left',va='center',fontsize=6.25,color=COL[cfg])
        # marker local scale
        x0,x1=.60,.91; xx=x0+(lat-48)/(55-48)*(x1-x0)
        ax.plot([x0,xx],[y,y],color=COL[cfg],lw=1.15,alpha=.62)
        ax.plot(xx,y,marker=MARK[cfg],ms=4.4,mfc='white' if cfg=='BSBC' else COL[cfg],
                mec=COL[cfg],mew=.9)
        ax.text(xx+.009,y,f'{int(lat)}',ha='left',va='center',fontsize=6.25,color=COL[cfg])
    ax.plot([.52,.52],[.06,.78],color='#D9DEE2',lw=.6)
    ax.text(.5,-.02,'(a) P234 workload',ha='center',va='top',fontsize=7.35,fontweight='bold',clip_on=False)


def deadline(ax, d, scen, metric, caption, ylim, yticks, show_y=True, add_y_eq_x=False):
    style(ax)
    z=d[d.scen==scen]
    for cfg in CFG:
        q=z[z.config==cfg].sort_values('T')
        ax.plot(q['T'], q[metric], color=COL[cfg], ls=LS[cfg], lw=1.28,
                marker=MARK[cfg], ms=3.4,
                mfc='white' if cfg=='BSBC' else COL[cfg], mec=COL[cfg], mew=.78,
                zorder=3)
    if add_y_eq_x:
        # Pure reference geometry; no text label.
        xx=np.linspace(48,208,100)
        ax.plot(xx,xx,color='#A1A8AE',lw=.72,ls=(0,(2,2)),zorder=1)
    ax.set_xlim(44,260)
    ax.set_xticks([48,64,80,96,144,176,208,256])
    ax.set_ylim(*ylim)
    ax.set_yticks(yticks)
    if show_y:
        ax.set_ylabel('Deadline misses (of 200)' if metric=='miss_count' else 'Response p95 (cycles)')
    below_caption(ax, caption)


def main():
    p=pd.read_csv(DATA/'fig4a_p234.csv')
    d=pd.read_csv(DATA/'fig4b_deadline_all_points.csv')
    assert p[['total_cycles','lat_avg']].values.tolist()==[[33606,53],[38606,50],[33206,50]]
    assert len(d)==48

    # Final Fig.4 contains only the deadline operating-map evidence.
    # The low-information P234 / Arm-to-ISR inset was explicitly removed.
    fig=plt.figure(figsize=(7.16,3.30),dpi=170)
    gs=fig.add_gridspec(2,2,
                        left=.075,right=.985,bottom=.18,top=.88,hspace=.74,wspace=.23)
    a=fig.add_subplot(gs[0,0]); b=fig.add_subplot(gs[0,1])
    c=fig.add_subplot(gs[1,0]); e=fig.add_subplot(gs[1,1])

    deadline(a,d,0,'miss_count','(a) S0 — ISR without DIV',(0,210),[0,50,100,150,200],True,False)
    deadline(b,d,1,'miss_count','(b) S1 — ISR with DIV',(0,210),[0,50,100,150,200],False,False)
    deadline(c,d,0,'resp_p95','(c) S0 — response p95',(105,210),[120,140,160,180,200],True,True)
    deadline(e,d,1,'resp_p95','(d) S1 — response p95',(105,210),[120,140,160,180,200],False,True)

    # One shared x-axis label instead of repeating it in each panel.
    fig.text(.535,.045,'Release/deadline interval $T$ (cycles)',ha='center',va='center',fontsize=7.45)

    handles=[Line2D([0],[0],color=COL[cfg],ls=LS[cfg],lw=1.35,marker=MARK[cfg],ms=3.6,
                    mfc='white' if cfg=='BSBC' else COL[cfg],mec=COL[cfg],label=DISP[cfg]) for cfg in CFG]
    fig.legend(handles=handles,ncols=3,frameon=False,loc='upper right',bbox_to_anchor=(.985,.982),
               columnspacing=.9,handlelength=1.9)

    for ext in ['pdf','svg']:
        fig.savefig(OUT/f'figure_4.{ext}',bbox_inches=None,pad_inches=0)
    fig.savefig(OUT/'figure_4.png',dpi=600,bbox_inches=None,pad_inches=0)

    QA.mkdir(exist_ok=True)
    checks={
        'rows':len(d),
        'p234_panel_removed':True,
        'annotations_removed':True,
        'circled_points_removed':True,
        'vertical_key_guides_removed':True,
        'panel_labels_below':True,
        'y_eq_x_reference_unlabeled':True,
    }
    (QA/'figure_4_v1_checks.json').write_text(json.dumps(checks,indent=2),encoding='utf-8')
    plt.close(fig)

if __name__=='__main__':
    main()
