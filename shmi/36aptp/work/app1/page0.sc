// Mac mini status UI for sHMIctrl36APTP 400x240. Image overlays, not primitives.
class app=loadcom(appbase);
class page=loadcom(page);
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

int pct_of(str key)
{
	str s;
	int n;
	s=bind_get(key);
	if(s=="") return 0;
	if(s=="无") return 0;
	n=stoi(s,1);
	if(n<0) n=0;
	if(n>100) n=100;
	return n;
}

int cap_frame(str key)
{
	if(key=="cpu") return 0;
	if(key=="gpu") return 1;
	if(key=="memory") return 2;
	if(key=="disk") return 3;
	if(key=="net") return 4;
	if(key=="swap") return 5;
	if(key=="battery") return 6;
	return 0;
}

str slot_key(int slot)
{
	str key;
	key="cpu";
	if(slot==1) key=bind_get("g1");
	if(slot==2) key=bind_get("g2");
	if(slot==3) key=bind_get("g3");
	if(slot==4) key=bind_get("g4");
	if(slot==5) key=bind_get("g5");
	if(key=="") key="cpu";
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

int ring_frame(int pct)
{
	int f;
	f=(pct*20+50)/100;
	if(f<0) f=0;
	if(f>20) f=20;
	return f;
}

void draw_ascii(int x, int y, str s, int maxn)
{
	int i;
	int n;
	int code;
	int fr;
	n=strlen(s);
	if(n>maxn) n=maxn;
	for(i=0;i<n;i++)
	{
		code=asc(s,i);
		if(code<32) code=63;
		if(code>126) code=63;
		fr=code-32;
		icon(x,y,10,95,1,fr);
		x=x+10;
	}
}

void draw_value(int x, int y, str s, int maxn)
{
	if(s=="正常")
	{
		icon(x,y,17,3,1,0);
		return;
	}
	if(s=="警告")
	{
		icon(x,y,17,3,1,1);
		return;
	}
	if(s=="临界")
	{
		icon(x,y,17,3,1,2);
		return;
	}
	draw_ascii(x,y,s,maxn);
}

void draw_pct(int cx, int y, str s)
{
	int n;
	int i;
	int code;
	int fr;
	int x;
	int w;
	if(s=="") s="0%";
	if(s=="无")
	{
		icon(cx-6,y,9,12,1,11);
		return;
	}
	n=strlen(s);
	if(n>4) n=4;
	w=n*12;
	x=cx-w/2;
	for(i=0;i<n;i++)
	{
		code=asc(s,i);
		fr=10;
		if(code>=48)
		{
			if(code<=57) fr=code-48;
		}
		icon(x,y,9,12,1,fr);
		x=x+12;
	}
}

void draw_slot(int slot, int cx)
{
	str key;
	str pct;
	key=slot_key(slot);
	pct=bind_get(key);
	if(pct=="") pct="0%";
	icon(cx-34,40,7,21,1,ring_frame(pct_of(key)));
	draw_pct(cx,65,pct);
	icon(cx-30,112,8,7,1,cap_frame(key));
}

void draw_ui()
{
	str s;
	tranmode(1);
	pic(0,0,14);
	icon(4,3,15,2,1,0);
	icon(374,3,15,2,1,1);
	s=bind_get("host");
	if(s=="") s="Mac mini";
	draw_ascii(28,5,s,14);
	pic(318,5,12);
	draw_slot(1,52);
	draw_slot(2,126);
	draw_slot(3,200);
	draw_slot(4,274);
	draw_slot(5,348);
	pic(0,162,13);
	icon(8,167,11,6,1,0);
	icon(216,167,11,6,1,1);
	icon(8,191,11,6,1,2);
	icon(216,191,11,6,1,3);
	icon(8,215,11,6,1,4);
	icon(216,215,11,6,1,5);
	s=bind_get("uptime"); if(s=="") s="--"; draw_value(62,167,s,15);
	s=bind_get("pressure"); if(s=="") s="--"; draw_value(270,167,s,12);
	s=bind_get("diskIO"); if(s=="") s="--"; draw_value(62,191,s,15);
	s=bind_get("load"); if(s=="") s="--"; draw_value(270,191,s,12);
	s=bind_get("ip"); if(s=="") s="--"; draw_value(62,215,s,15);
	s=bind_get("top"); if(s=="") s="--"; draw_value(270,215,s,12);
	if(wauto==1)
	{
		icon(172,5,16,2,1,1);
	}
	else
	{
		icon(172,5,16,2,1,0);
	}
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
	page.draw();
	page.show();
}

void set_wall(int n)
{
	if(n<1) n=6;
	if(n>6) n=1;
	wall=n;
	page.pn=n;
	lastwall=0;
	page.draw();
	page.show();
}

void b1.show(){ return; }
void b2.show(){ return; }
void b3.show(){ return; }
void b4.show(){ return; }
void b5.show(){ return; }
void bwL.show(){ return; }
void bwR.show(){ return; }
void ba.show(){ return; }
void bn.show(){ return; }

void b1.onmouse(int t,int rn){ if(t==2) cycle_slot(1); }
void b2.onmouse(int t,int rn){ if(t==2) cycle_slot(2); }
void b3.onmouse(int t,int rn){ if(t==2) cycle_slot(3); }
void b4.onmouse(int t,int rn){ if(t==2) cycle_slot(4); }
void b5.onmouse(int t,int rn){ if(t==2) cycle_slot(5); }
void bwL.onmouse(int t,int rn){ if(t==2) set_wall(wall-1); }
void bwR.onmouse(int t,int rn){ if(t==2) set_wall(wall+1); }
void bn.onmouse(int t,int rn){ if(t==2) set_wall(wall+1); }
void ba.onmouse(int t,int rn)
{
	if(t==2)
	{
		if(wauto==0){ wauto=1; }
		else { wauto=0; }
		page.show();
	}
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
	draw_ui();
}

void app.show()
{
	return;
}

void app.ontimer()
{
	page.show();
}

if(bind_get("g1")=="") bind_set("g1","cpu");
if(bind_get("g2")=="") bind_set("g2","gpu");
if(bind_get("g3")=="") bind_set("g3","memory");
if(bind_get("g4")=="") bind_set("g4","disk");
if(bind_get("g5")=="") bind_set("g5","battery");
if(bind_get("wall")=="") bind_set("wall","6");
page.mode=1;
page.pn=6;
bpic(6);
lastwall=6;
start();
