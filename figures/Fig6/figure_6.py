from pathlib import Path
import sys
sys.dont_write_bytecode=True
sys.path.insert(0,str(Path(__file__).resolve().parent/'scripts'))
from drawing import *

def main():
    d=Drawing(6,4.20);p='a'
    d.text(12,11,'(a) Request-aware reuse and commit',p,8.2,ha='left',weight='bold')
    ys=[22,57,92,128,169,202]
    names=['Foreground DIV','Background active','Result retained','Return / reissue','Consume','Clear']
    fills=['white',PALE2,PALE,PALE2,PALE,'white']
    edges=[INK,CONTROL,RETBORDER,CONTROL,RETBORDER,INK]
    for y,name,fill,border in zip(ys,names,fills,edges):
        r=d.box(12,y,96,18,name,p,fill,border,.8)
        d.text(60,y+9,name,p,7.4,container=r)
    labels=['IRQ','done','mret',None,'consume']
    for i,label in enumerate(labels):
        a=ys[i]+18;b=ys[i+1]
        d.arrow([(60,a),(60,b)],f'{names[i]} to {names[i+1]}',p,CONTROL,True,
                meaning='representative logical phase transition; see RTL guards and asynchronous completion ordering in QA')
        if label:d.text(70,(a+b)/2,label,p,7.0,ha='left')
    d.text(70,157,'on acceptance',p,6.8,ha='left',color=RETBORDER)

    # Metadata controls eligibility; it never feeds the result selector as data.
    metadata=d.box(122,48,60,36,'request metadata',p,'white',RETBORDER,.78)
    d.text(152,56,'Request identity',p,6.9)
    d.text(152,66,'(PC, op, A, B)',p,6.8)
    d.text(149,75,'Lifecycle ctrl.',p,6.8)
    eligible=d.box(122,94,60,30,'eligibility decision',p,PALE2,RETBORDER,.82)
    d.text(152,102,'Eligible request?',p,7.0,weight='bold')
    d.text(152,115,'match + available',p,6.8)
    d.arrow([(176,84),(176,94)],'metadata to eligibility',p,CONTROL,True,
            meaning='request identity and lifecycle metadata control eligibility')

    # Both data sources are explicit and solid; the retained-result line starts
    # at the retained-result state rather than appearing as a floating arrow.
    live=d.box(192,57,44,20,'live result source',p,'white',BLUE,.78)
    d.text(214,67,'Live result',p,7.0,container=live)
    retained=d.box(192,108,44,24,'retained result source',p,'white',TEAL,.82)
    d.text(214,115.5,'Retained',p,7.0)
    d.text(214,124,'result',p,7.0)
    d.selector([(158,153),(180,140),(180,172),(158,160)],
               'live retained 2-to-1 selector',p,PALE2,RETBORDER,.86)
    d.arrow([(192,67),(186,67),(186,147),(180,147)],'live result into selector',p,BLUE,
            meaning='live divider result enters selector input 0')
    d.arrow([(192,120),(184,120),(184,165),(180,165)],'retained result into selector',p,TEAL,
            meaning='retained final result enters selector input 1')
    d.arrow([(182,109),(188,109),(188,136),(169,136),(169,143)],'eligibility controls selector',p,CONTROL,True,
            meaning='eligibility controls selection but carries no result data')
    d.arrow([(158,156),(148,156),(148,178),(108,178)],'selector output into consume',p,RETBORDER,
            meaning='selected result reaches consume; commit still requires acceptance')

    fallback=d.box(126,203,78,18,'normal recompute fallback',p,'white',ABORT,.78)
    d.text(165,212,'Normal recompute',p,7.0,container=fallback)
    d.arrow([(122,109),(116,109),(116,212),(126,212)],'mismatch invalid fallback',p,ABORT,True,
            meaning='mismatch or invalid retained state follows the normal recompute path')
    d.text(120,193,'mismatch / invalid',p,6.8,ha='left',color=ABORT)

    d.line([(12,229),(238,229)],'panel separator','global',GUIDE,.55,kind='border')
    p='b';d.text(12,239,'(b) Same-FU contention',p,8.2,ha='left',weight='bold')
    d.text(12,253,'ISR requests DIV/REM',p,7.5,ha='left')
    d.text(232,253,r'$K=4$',p,7.0,ha='right')
    d.line([(18,263),(18,290)],'contention branch',p,CONTROL,.72,True)
    for y,condition,action,color in [(269,r'$N_{\mathrm{rem}}\leq K$','finish background',TEAL),
                                      (290,r'$N_{\mathrm{rem}}>K$','abandon background',ABORT)]:
        d.arrow([(18,y),(30,y)],action+' case',p,color,True,meaning=action+' then serve ISR DIV on the same occupied unit')
        d.text(36,y,condition,p,7.0,ha='left')
        d.text(78,y,action,p,7.0,ha='left')
        d.arrow([(142,y),(159,y)],action+' to ISR',p,color,meaning='same divider is available to ISR after '+action)
        d.text(168,y,'ISR DIV/REM',p,7.0,ha='left')
    d.qa_export('figure_6')

if __name__=='__main__':main()
