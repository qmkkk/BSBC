"""Point-coordinate vector drafting and measured text/line clearance QA."""
from pathlib import Path
import os,sys,csv,json,math
ROOT=Path(__file__).resolve().parents[1]
sys.dont_write_bytecode=True
os.environ.setdefault('MPLCONFIGDIR',str(ROOT/'qa/matplotlib_cache'))
import matplotlib as mpl
mpl.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle,Polygon

INK='#222222';SECOND='#555555';NEUTRAL='#F5F5F5';LIGHT='#FAFAFA'
PALE='#DCEAF6';PALE2='#EDF5FB';CONTROL='#4F6F8F';RETBORDER='#355C7D'
BLUE='#3B73A8';TEAL='#2A9D8F';ABORT='#C65D3A';GUIDE='#B8B8B8'

def point_segment(p,a,b):
    dx=b[0]-a[0];dy=b[1]-a[1]
    u=((p[0]-a[0])*dx+(p[1]-a[1])*dy)/(dx*dx+dy*dy) if dx or dy else 0
    u=max(0,min(1,u))
    return math.hypot(p[0]-a[0]-u*dx,p[1]-a[1]-u*dy)

def rect_segment(r,a,b):
    # Liang-Barsky segment/rectangle intersection, then exact Euclidean distance.
    x0,y0,x1,y1=r;dx=b[0]-a[0];dy=b[1]-a[1];lo,hi=0.,1.;intersects=True
    for p,q in [(-dx,a[0]-x0),(dx,x1-a[0]),(-dy,a[1]-y0),(dy,y1-a[1])]:
        if p==0:
            if q<0:intersects=False;break
        elif p<0:lo=max(lo,q/p)
        else:hi=min(hi,q/p)
    if intersects and lo<=hi:return 0.
    corners=[(x0,y0),(x1,y0),(x1,y1),(x0,y1)]
    def torect(p):return math.hypot(max(x0-p[0],0,p[0]-x1),max(y0-p[1],0,p[1]-y1))
    return min([torect(a),torect(b)]+[point_segment(p,a,b) for p in corners])

class Drawing:
    def __init__(self,num,height):
        mpl.rcParams.update({'font.family':'serif','font.serif':['Times New Roman','Liberation Serif','Nimbus Roman'],
            'mathtext.fontset':'stix','font.size':7.2,'text.color':INK,'figure.facecolor':'white',
            'savefig.facecolor':'white','pdf.fonttype':42,'svg.fonttype':'none','lines.scale_dashes':False})
        self.num=num;self.w=3.48*72;self.h=height*72
        self.fig=plt.figure(figsize=(3.48,height),dpi=144)
        self.ax=self.fig.add_axes([0,0,1,1]);self.ax.set(xlim=(0,self.w),ylim=(self.h,0));self.ax.axis('off')
        self.texts=[];self.lines=[];self.borders=[];self.geometry=[];self.arrows=[]
    def text(self,x,y,s,panel,size=7.2,ha='center',weight='normal',color=INK,container=None):
        t=self.ax.text(x,y,s,ha=ha,va='center',fontsize=size,fontweight=weight,color=color,bbox=None,zorder=8)
        self.texts.append((t,panel,container))
        return t
    def line(self,points,name,panel,color=INK,lw=.9,dashed=False,kind='line'):
        self.ax.plot(*zip(*points),color=color,lw=lw,ls=(0,(2.4,2)) if dashed else '-',
                     solid_capstyle='butt',dash_capstyle='butt',zorder=3)
        target=self.borders if kind=='border' else self.lines
        for a,b in zip(points,points[1:]):target.append({'a':a,'b':b,'name':name,'panel':panel,'lw':lw,'kind':kind})
        self.geometry.append({'element':name,'panel':panel,'type':kind,'coordinates_pt':json.dumps(points),'stroke_pt':lw})
    def box(self,x,y,w,h,name,panel,fill='white',border=INK,lw=.8):
        self.ax.add_patch(Rectangle((x,y),w,h,facecolor=fill,edgecolor='none',zorder=0))
        self.line([(x,y),(x+w,y),(x+w,y+h),(x,y+h),(x,y)],name,panel,border,lw,kind='border')
        return (x,y,x+w,y+h)
    def selector(self,points,name,panel,fill=LIGHT,border=RETBORDER,lw=.8):
        """Draw a filled selector body with explicit, QA-visible border segments."""
        self.ax.add_patch(Polygon(points,closed=True,facecolor=fill,edgecolor='none',zorder=1))
        self.line(points+[points[0]],name,panel,border,lw,kind='border')
        self.geometry.append({'element':name,'panel':panel,'type':'selector',
                              'coordinates_pt':json.dumps(points),'stroke_pt':lw})
        return points
    def arrow(self,points,name,panel,color=INK,control=False,meaning=''):
        # Explicit 4.2 x 3.0 pt triangle; line shaft ends at its base.
        a,b=points[-2:];length=math.hypot(b[0]-a[0],b[1]-a[1]);ux=(b[0]-a[0])/length;uy=(b[1]-a[1])/length
        base=(b[0]-4.2*ux,b[1]-4.2*uy)
        side1=(base[0]-1.5*uy,base[1]+1.5*ux);side2=(base[0]+1.5*uy,base[1]-1.5*ux)
        self.line(points[:-1]+[base],name,panel,color,.72 if control else .90,control)
        self.ax.add_patch(Polygon([b,side1,side2],closed=True,fc=color,ec='none',zorder=4))
        for u,v in [(b,side1),(side1,side2),(side2,b)]:
            self.lines.append({'a':u,'b':v,'name':name+' head','panel':panel,'lw':0,'kind':'arrowhead'})
        self.arrows.append({'arrow':name,'panel':panel,'meaning':meaning,'coordinates_pt':json.dumps(points),
                            'style':'control dashed' if control else 'normal solid'})
    def qa_export(self,folder):
        self.fig.canvas.draw();renderer=self.fig.canvas.get_renderer();scale=72/self.fig.dpi
        rows=[];bounds=[];fails=[]
        for t,panel,container in self.texts:
            b=t.get_window_extent(renderer)
            r=(b.x0*scale,self.h-b.y1*scale,b.x1*scale,self.h-b.y0*scale)
            def nearest(objects):
                if not objects:return ('none',float('inf'),None)
                distances=[(max(0,rect_segment(r,l['a'],l['b'])-l['lw']/2),l) for l in objects]
                d,l=min(distances,key=lambda a:a[0]);return l['name'],d,l
            lname,ld,l=nearest(self.lines);bname,bd,bor=nearest(self.borders)
            errors=[]
            if t.get_fontsize()<6.8:errors.append('font')
            if min(r[0],r[1],self.w-r[2],self.h-r[3])<0:errors.append('canvas')
            # Check every line: an arrowhead uses the stricter 4.5 pt clearance.
            for line in self.lines:
                dist=max(0,rect_segment(r,line['a'],line['b'])-line['lw']/2)
                need=4.5 if line['kind']=='arrowhead' else 3.5
                if dist<need-1e-5:errors.append(f"{line['name']} {dist:.2f}<{need}")
            if bd<3.5-1e-5:errors.append(f'border {bname} {bd:.2f}')
            if t.get_bbox_patch() is not None:errors.append('opaque background')
            if container:
                x0,y0,x1,y1=container
                if min(r[0]-x0,x1-r[2])<4:errors.append('horizontal padding')
                if min(r[1]-y0,y1-r[3])<3.5:errors.append('vertical padding')
                if r[2]-r[0]>.88*(x1-x0-8):errors.append('box text width')
            rows.append({'text':t.get_text(),'panel':panel,'font_size_pt':t.get_fontsize(),
                         'nearest_line':lname,'minimum_line_clearance_pt':round(ld,3),
                         'nearest_border':bname,'minimum_border_clearance_pt':round(bd,3),
                         'status':'PASS' if not errors else 'FAIL'})
            if errors:fails.append((t.get_text(),errors))
            bounds.append((t.get_text(),r))
        for i,(a,r) in enumerate(bounds):
            for b,s in bounds[i+1:]:
                if min(r[2],s[2])>max(r[0],s[0]) and min(r[3],s[3])>max(r[1],s[1]):fails.append((a,['text collision: '+b]))
        for name,content in [(f'figure_{self.num}_text_collision_report.csv',rows),
                              (f'figure_{self.num}_geometry_report.csv',self.geometry),
                              (f'figure_{self.num}_arrow_semantics.csv',self.arrows)]:
            with (ROOT/'qa'/name).open('w',newline='',encoding='utf-8') as f:
                writer=csv.DictWriter(f,fieldnames=list(content[0]));writer.writeheader();writer.writerows(content)
        # Save a draft only to QA on failure; canonical exports require all checks to pass.
        self.fig.savefig(ROOT/'qa'/f'figure_{self.num}_draft.png',dpi=160)
        assert not fails,json.dumps(fails,indent=2)
        for ext in ['pdf','svg','png']:
            self.fig.savefig(ROOT/f'figure_{self.num}.{ext}',dpi=600 if ext=='png' else 144)
        plt.close(self.fig)
        print(f'Figure {self.num}: all {len(rows)} text labels pass measured clearance and collision checks.')
