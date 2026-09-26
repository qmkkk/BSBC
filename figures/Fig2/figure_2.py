#!/usr/bin/env python3
from pathlib import Path
import csv, json
import numpy as np
import pandas as pd
import matplotlib as mpl
import matplotlib.pyplot as plt
from matplotlib.patches import Patch

OUT=Path(__file__).resolve().parent
ROOT=OUT.parent
DATA=ROOT/'final_data'/'fig3_c1_rounds.csv'
QA=ROOT/'qa'

INK='#25282B'; AXIS='#59636B'; GRID='#E7EBEE'
# Bright, high-luminance result palette: no muddy brown/olive/teal-dark tones.
FILL={'B0':'#A8D4F2','B1MIN':'#F8C1AE','BSBC':'#A7E2D7'}
EDGE={'B0':'#5AA7DC','B1MIN':'#ED8D73','BSBC':'#55BFAF'}
DISP={'B0':'B0','B1MIN':'B1-min','BSBC':'BSBC'}
CFG=['B0','B1MIN','BSBC']; GROUPS=['early','mid','late','rnd']; GL=['Early','Mid','Late','Random']

mpl.rcParams.update({
 'font.family':'serif','font.serif':['Nimbus Roman'],'mathtext.fontset':'stix',
 'font.size':7.1,'axes.labelsize':7.6,'xtick.labelsize':7.0,'ytick.labelsize':7.0,'legend.fontsize':7.2,
 'text.color':INK,'axes.edgecolor':AXIS,'axes.linewidth':.65,'figure.facecolor':'white','savefig.facecolor':'white',
 'pdf.fonttype':42,'ps.fonttype':42,'svg.fonttype':'none'
})

def stats(d,metric,mode,cfg):
    s=d[(d.config==cfg)&(d.isr_div==False)&(d.arrival_mode==mode)]
    assert len(s)==1000 and s.groupby('seed').size().eq(200).all()
    sm=s.groupby('seed')[metric].mean()
    return float(sm.mean()),float(sm.std(ddof=1))

def main():
    d=pd.read_csv(DATA)
    if d.isr_div.dtype!=bool: d['isr_div']=d.isr_div.astype(str).str.lower().map({'true':True,'false':False})
    assert len(d)==24000
    # Frozen C1 has identical no-DIV / ISR-DIV timing; verify and avoid a redundant subplot.
    key=['config','arrival_mode','seed','round']
    for metric in ['lat','resume']:
        a=d[d.isr_div==False][key+[metric]].sort_values(key).reset_index(drop=True)
        b=d[d.isr_div==True][key+[metric]].sort_values(key).reset_index(drop=True)
        assert a[key].equals(b[key]) and np.array_equal(a[metric].to_numpy(),b[metric].to_numpy())

    # One unified axis: Response and Recovery are sections, not subplots.
    fig=plt.figure(figsize=(7.16,2.72),dpi=180)
    ax=fig.add_axes([.075,.22,.90,.63])
    ax.spines['top'].set_visible(False); ax.spines['right'].set_visible(False)
    ax.grid(axis='y',color=GRID,lw=.45,ls=(0,(2,2)),zorder=0); ax.set_axisbelow(True)
    ax.tick_params(length=2.4,width=.55,pad=2,color=AXIS)

    centers=np.r_[np.arange(4,dtype=float), np.arange(4,dtype=float)+4.85]
    width=.245; offsets={'B0':-.245,'B1MIN':0,'BSBC':.245}
    rows=[]
    for sec,(metric,start) in enumerate([('lat',0),('resume',4)]):
        for gi,mode in enumerate(GROUPS):
            x=centers[start+gi]
            for cfg in CFG:
                mean,sd=stats(d,metric,mode,cfg)
                ax.bar(x+offsets[cfg],mean,width=width,color=FILL[cfg],edgecolor=EDGE[cfg],linewidth=.55,
                       yerr=sd,capsize=2.1,error_kw={'ecolor':'#747D84','elinewidth':.7,'capthick':.7},zorder=3)
                rows.append([metric,mode,cfg,mean,sd])

    ax.set_xlim(-.7,8.75); ax.set_ylim(0,96); ax.set_yticks([0,20,40,60,80])
    ax.set_ylabel('Mean latency (cycles)')
    ax.set_xticks(centers, GL+GL)
    # A subtle separator and two section labels; still one plot/one axis.
    ax.axvline(3.825,color='#D8DEE3',lw=.65,zorder=1)
    ax.text(1.5,1.035,'Response',transform=ax.get_xaxis_transform(),ha='center',va='bottom',fontsize=8.0,fontweight='bold')
    ax.text(6.35,1.035,'Recovery',transform=ax.get_xaxis_transform(),ha='center',va='bottom',fontsize=8.0,fontweight='bold')
    handles=[Patch(facecolor=FILL[c],edgecolor=EDGE[c],linewidth=.55,label=DISP[c]) for c in CFG]
    fig.legend(handles=handles,ncols=3,frameon=False,loc='upper center',bbox_to_anchor=(.52,.975),
               handlelength=1.35,handleheight=.8,handletextpad=.35,columnspacing=1.1)

    fig.savefig(OUT/'figure_2.pdf'); fig.savefig(OUT/'figure_2.svg'); fig.savefig(OUT/'figure_2.png',dpi=600)
    QA.mkdir(exist_ok=True)
    with (QA/'figure_2_seed_mean_stats.csv').open('w',newline='',encoding='utf-8') as f:
        w=csv.writer(f); w.writerow(['metric','arrival_mode','config','mean_of_seed_means','sd_across_seed_means']); w.writerows(rows)
    (QA/'figure_2_qa.json').write_text(json.dumps({
        'single_axis':True,'redundant_isr_mode_subplot_removed':True,'bars':24,
        'statistic':'mean of five seed-level means ± 1 sample SD','font_floor_pt':7.0
    },indent=2),encoding='utf-8')
    plt.close(fig)

if __name__=='__main__': main()
