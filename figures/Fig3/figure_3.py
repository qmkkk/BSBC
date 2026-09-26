#!/usr/bin/env python3
from pathlib import Path
import json
import numpy as np
import pandas as pd
import matplotlib as mpl
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D

OUT=Path(__file__).resolve().parent
ROOT=OUT.parent
DATA=ROOT/'final_data'/'fig3_c1_rounds.csv'
QA=ROOT/'qa'

INK='#25282B'; AXIS='#59636B'; GRID='#E5E9EC'
COL={'B0':'#5AA7DC','B1MIN':'#ED8D73','BSBC':'#55BFAF'}
LS={'B0':'-','B1MIN':'-','BSBC':'--'}
LW={'B0':1.55,'B1MIN':1.55,'BSBC':1.70}
DISP={'B0':'B0','B1MIN':'B1-min','BSBC':'BSBC'}; CFG=['B0','B1MIN','BSBC']

mpl.rcParams.update({
 'font.family':'serif','font.serif':['Nimbus Roman'],'mathtext.fontset':'stix',
 'font.size':7.1,'axes.labelsize':7.5,'xtick.labelsize':7.0,'ytick.labelsize':7.0,'legend.fontsize':7.2,
 'text.color':INK,'axes.edgecolor':AXIS,'axes.linewidth':.65,
 'figure.facecolor':'white','savefig.facecolor':'white','pdf.fonttype':42,'ps.fonttype':42,'svg.fonttype':'none'
})

def ecdf(v):
    x=np.sort(np.asarray(v,dtype=float)); y=np.arange(1,len(x)+1,dtype=float)/len(x)
    return np.r_[x[0],x],np.r_[0.,y]

def style(ax):
    ax.spines['top'].set_visible(False); ax.spines['right'].set_visible(False)
    ax.grid(True,color=GRID,lw=.45,ls=(0,(3,3))); ax.set_axisbelow(True)
    ax.tick_params(length=2.3,width=.55,pad=2,color=AXIS)
    ax.set_ylim(0,1); ax.set_yticks([0,.25,.5,.75,1])

def main():
    d=pd.read_csv(DATA)
    if d.isr_div.dtype!=bool: d['isr_div']=d.isr_div.astype(str).str.lower().map({'true':True,'false':False})
    assert len(d)==24000
    key=['config','arrival_mode','seed','round']
    for metric in ['lat','resume']:
        a=d[d.isr_div==False][key+[metric]].sort_values(key).reset_index(drop=True)
        b=d[d.isr_div==True][key+[metric]].sort_values(key).reset_index(drop=True)
        assert a[key].equals(b[key]) and np.array_equal(a[metric].to_numpy(),b[metric].to_numpy())

    # Keep the previously approved ECDF visual grammar; only collapse the duplicate ISR-mode panel.
    fig,axs=plt.subplots(1,2,figsize=(7.16,2.62),dpi=180)
    plt.subplots_adjust(left=.085,right=.985,bottom=.22,top=.78,wspace=.18)
    specs=[('lat','(a) Response',(27,85),[30,40,50,60,70,80]),('resume','(b) Recovery',(29,91),[30,40,50,60,70,80,90])]
    for ax,(metric,title,xlim,xticks) in zip(axs,specs):
        style(ax)
        for cfg in CFG:
            z=d[d.config==cfg]
            x,y=ecdf(z[metric].to_numpy())
            ax.step(x,y,where='post',color=COL[cfg],ls=LS[cfg],lw=LW[cfg],zorder=3)
        ax.set_xlim(*xlim); ax.set_xticks(xticks)
        ax.text(0,1.045,title,transform=ax.transAxes,ha='left',va='bottom',fontsize=8.2,fontweight='bold')
    axs[0].set_ylabel('ECDF')
    fig.text(.535,.085,'Latency (cycles)',ha='center',va='center',fontsize=7.6)
    handles=[Line2D([0],[0],color=COL[c],ls=LS[c],lw=1.8,label=DISP[c]) for c in CFG]
    fig.legend(handles=handles,ncols=3,frameon=False,loc='upper center',bbox_to_anchor=(.54,.965),handlelength=2.4,columnspacing=1.25)

    fig.savefig(OUT/'figure_3.pdf'); fig.savefig(OUT/'figure_3.svg'); fig.savefig(OUT/'figure_3.png',dpi=600)
    QA.mkdir(exist_ok=True)
    (QA/'figure_3_qa.json').write_text(json.dumps({
      'visual_grammar':'approved historical ECDF style','panels':['Response','Recovery'],
      'duplicate_isr_mode_panel_removed':True,'events':24000,'font_floor_pt':7.0
    },indent=2),encoding='utf-8')
    plt.close(fig)

if __name__=='__main__': main()
