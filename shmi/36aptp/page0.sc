// Mac mini status UI for sHMIctrl36APTP 400x240
class app=loadcom(appbase);
class page=loadcom(page);
class lhost=loadcom(label);
class lhdmi=loadcom(label);
class p1=loadcom(label);
class p2=loadcom(label);
class p3=loadcom(label);
class p4=loadcom(label);
class p5=loadcom(label);
class c1=loadcom(label);
class c2=loadcom(label);
class c3=loadcom(label);
class c4=loadcom(label);
class c5=loadcom(label);
class t1=loadcom(label);
class t2=loadcom(label);
class t3=loadcom(label);
class t4=loadcom(label);
class t5=loadcom(label);
class t6=loadcom(label);
class v1=loadcom(label);
class v2=loadcom(label);
class v3=loadcom(label);
class v4=loadcom(label);
class v5=loadcom(label);
class v6=loadcom(label);
class b1=loadcom(button);
class b2=loadcom(button);
class b3=loadcom(button);
class b4=loadcom(button);
class b5=loadcom(button);
class bwL=loadcom(button);
class bwR=loadcom(button);
class ba=loadcom(button);
class bn=loadcom(button);

int wall=6;
int wauto=1;
int lastwall=0;

int dxv(int i)
{
	if(i==0) return 0;
	if(i==1) return 10;
	if(i==2) return 19;
	if(i==3) return 26;
	if(i==4) return 30;
	if(i==5) return 30;
	if(i==6) return 26;
	if(i==7) return 19;
	if(i==8) return 10;
	if(i==9) return 0;
	if(i==10) return -10;
	if(i==11) return -19;
	if(i==12) return -26;
	if(i==13) return -30;
	if(i==14) return -30;
	if(i==15) return -26;
	if(i==16) return -19;
	if(i==17) return -10;
	return 0;
}

int dyv(int i)
{
	if(i==0) return -30;
	if(i==1) return -29;
	if(i==2) return -24;
	if(i==3) return -16;
	if(i==4) return -6;
	if(i==5) return 6;
	if(i==6) return 16;
	if(i==7) return 24;
	if(i==8) return 29;
	if(i==9) return 30;
	if(i==10) return 29;
	if(i==11) return 24;
	if(i==12) return 16;
	if(i==13) return 6;
	if(i==14) return -6;
	if(i==15) return -16;
	if(i==16) return -24;
	if(i==17) return -29;
	return -30;
}

int pct_of(str key)
{
	str s;
	int n;
	s=bind_get(key);
	if(s=="") return 0;
	if(s=="ÎÞ") return 0;
	n=stoi(s,1);
	if(n<0) n=0;
	if(n>100) n=100;
	return n;
}

str cap_of(str key)
{
	if(key=="cpu") return "CPU";
	if(key=="gpu") return "GPU";
	if(key=="memory") return "ÄÚ´æ";
	if(key=="disk") return "Ó²ÅÌ";
	if(key=="swap") return "½»»»";
	if(key=="net") return "ÍøÂç";
	if(key=="battery") return "µç³Ø";
	return key;
}

str next_metric(str cur, str a, str b, str c, str d)
{
	int i;
	int start;
	str cand;
	start=0;
	if(cur=="gpu") start=1;
	if(cur=="memory") start=2;
	if(cur=="disk") start=3;
	if(cur=="net") start=4;
	if(cur=="swap") start=5;
	if(cur=="battery") start=6;
	for(i=1;i<=7;i++)
	{
		cand="cpu";
		if(((start+i)%7)==1) cand="gpu";
		if(((start+i)%7)==2) cand="memory";
		if(((start+i)%7)==3) cand="disk";
		if(((start+i)%7)==4) cand="net";
		if(((start+i)%7)==5) cand="swap";
		if(((start+i)%7)==6) cand="battery";
		if(cand!=a)
		{
			if(cand!=b)
			{
				if(cand!=c)
				{
					if(cand!=d) return cand;
				}
			}
		}
	}
	return cur;
}

void draw_ring(int cx, int cy, int pct, int col)
{
	int i;
	int n;
	int x;
	int y;
	circle(cx,cy,32,8);
	circle(cx,cy,31,8);
	circle(cx,cy,24,9);
	n=pct*18/100;
	for(i=0;i<n;i++)
	{
		x=cx+dxv(i);
		y=cy+dyv(i);
		circlefill(x,y,2,col);
	}
}

void apply_slot(int slot)
{
	str key;
	str pct;
	key="cpu";
	if(slot==1) key=bind_get("g1");
	if(slot==2) key=bind_get("g2");
	if(slot==3) key=bind_get("g3");
	if(slot==4) key=bind_get("g4");
	if(slot==5) key=bind_get("g5");
	if(key=="") key="cpu";
	pct=bind_get(key);
	if(pct=="") pct="0%";
	if(slot==1){ c1.text=cap_of(key); p1.text=pct; }
	if(slot==2){ c2.text=cap_of(key); p2.text=pct; }
	if(slot==3){ c3.text=cap_of(key); p3.text=pct; }
	if(slot==4){ c4.text=cap_of(key); p4.text=pct; }
	if(slot==5){ c5.text=cap_of(key); p5.text=pct; }
}

void cycle_slot(int slot)
{
	str g1;
	str g2;
	str g3;
	str g4;
	str g5;
	str cur;
	str neu;
	g1=bind_get("g1");
	g2=bind_get("g2");
	g3=bind_get("g3");
	g4=bind_get("g4");
	g5=bind_get("g5");
	if(slot==1){ cur=g1; neu=next_metric(cur,g2,g3,g4,g5); bind_set("g1",neu); }
	if(slot==2){ cur=g2; neu=next_metric(cur,g1,g3,g4,g5); bind_set("g2",neu); }
	if(slot==3){ cur=g3; neu=next_metric(cur,g1,g2,g4,g5); bind_set("g3",neu); }
	if(slot==4){ cur=g4; neu=next_metric(cur,g1,g2,g3,g5); bind_set("g4",neu); }
	if(slot==5){ cur=g5; neu=next_metric(cur,g1,g2,g3,g4); bind_set("g5",neu); }
	apply_slot(slot);
	page.draw();
	page.show();
}

void set_wall(int n)
{
	if(n<1) n=6;
	if(n>6) n=1;
	wall=n;
	page.pn=n;
	page.draw();
	page.show();
}

void b1.onclick(){ cycle_slot(1); }
void b2.onclick(){ cycle_slot(2); }
void b3.onclick(){ cycle_slot(3); }
void b4.onclick(){ cycle_slot(4); }
void b5.onclick(){ cycle_slot(5); }
void bwL.onclick(){ set_wall(wall-1); }
void bwR.onclick(){ set_wall(wall+1); }
void bn.onclick(){ set_wall(wall+1); }
void ba.onclick()
{
	if(wauto==0){ wauto=1; }
	else { wauto=0; }
}

void page.show()
{
	int n;
	str s;
	tranmode(1);
	n=stoi(bind_get("wall"),1);
	if(n>=1)
	{
		if(n<=6)
		{
			if(n!=lastwall)
			{
				lastwall=n;
				wall=n;
				page.pn=n;
				bpic(n);
			}
		}
	}
	s=bind_get("host");
	if(s!="") lhost.text=s;
	apply_slot(1);
	apply_slot(2);
	apply_slot(3);
	apply_slot(4);
	apply_slot(5);
	draw_ring(52,88,pct_of(bind_get("g1")),3);
	draw_ring(126,88,pct_of(bind_get("g2")),4);
	draw_ring(200,88,pct_of(bind_get("g3")),5);
	draw_ring(274,88,pct_of(bind_get("g4")),6);
	draw_ring(348,88,pct_of(bind_get("g5")),7);
	s=bind_get("uptime"); if(s!="") v1.text=s;
	s=bind_get("pressure"); if(s!="") v2.text=s;
	s=bind_get("diskIO"); if(s!="") v3.text=s;
	s=bind_get("load"); if(s!="") v4.text=s;
	s=bind_get("ip"); if(s!="") v5.text=s;
	s=bind_get("top"); if(s!="") v6.text=s;
	lhost.show();
	lhdmi.show();
	p1.show(); p2.show(); p3.show(); p4.show(); p5.show();
	c1.show(); c2.show(); c3.show(); c4.show(); c5.show();
	t1.show(); t2.show(); t3.show(); t4.show(); t5.show(); t6.show();
	v1.show(); v2.show(); v3.show(); v4.show(); v5.show(); v6.show();
}

void app.show()
{
	return;
}

void app.ontimer()
{
	page.show();
}

scc(1,65535);
scc(2,50712);
scc(3,1403);
scc(4,64804);
scc(5,1485);
scc(6,24063);
scc(7,59752);
scc(8,12584);
scc(9,8482);
if(bind_get("g1")=="") bind_set("g1","cpu");
if(bind_get("g2")=="") bind_set("g2","gpu");
if(bind_get("g3")=="") bind_set("g3","memory");
if(bind_get("g4")=="") bind_set("g4","disk");
if(bind_get("g5")=="") bind_set("g5","battery");
if(bind_get("wall")=="") bind_set("wall","6");
page.mode=1;
page.pn=6;
start();
