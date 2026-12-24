//-------声明控件的基础属性，基础属性不可以调整顺序
int x1=0;#defattr(x1,int,"左上角X1坐标");
int y1=0;#defattr(y1,int,"左上角y1坐标");
int x2=479;#defattr(x2,int,"右下角X2坐标");
int y2=319;#defattr(y2,int,"右下角y2坐标");
int status=0x00000000;#defattr(status,status,"状态寄存器");
int status2=0;#defattr(status2,status2,"状态寄存器");

//--------开始在此定义控件的用户属性----------
str text="演示系统";#defattr(text,str,"显示字符串");
int dotm=16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int cc=15;#defattr(cc,color,"显示汉字的颜色");
int bc=11;#defattr(bc,color,"背景色");

int ali=1;#defattr(ali,select,"显示位置","0:居左;1:居中;2:居右");
int btype=0;#defattr(btype,int,"边框类型");
int cbc=8;#defattr(cbc,color,"按下时的背景色");
int picn=0;#defattr(picn,pic,"图标库的图号");
int xn=0;#defattr(xn,int,"图标库X方向图标数量");
int yn=0;#defattr(yn,int,"图标库Y方向图标数量");

int menu_xn=5;#defattr(menu_xn,int,"界面X方向菜单数量");
int menu_yn=3;#defattr(menu_yn,int,"界面Y方向菜单数量");

//--------开始定义内部属性
str memo="";	#defattr(memo,text,"存储菜单信息，一行一个，格式：0|图标序号|标题|跳转页面");//存储菜单信息
int w=0;	//子菜单显示区域宽
int h=0;	//子菜单显示区域高
int slist=0;	//strlist句柄



void makehotarea(){
	int x;
	int y;
	int co;
	int i;
	x=0;y=dotm*2;
	co=strlist_count(slist);
	//echo ("[[[");echo(co);echo("]]]");
	for (i=0;i<co ;i++ )
	{	//echo (i);echo ("=:");
		addhotarea(x,y,x+w-1,y+h-1,i,32);
		x=x+w;
		if (x>=x2-w)
		{	y=y+h;
			x=0;
			if (y>y2)
			{	return;
			}
		}
	}
}
//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create(){
	//在此书写当前页的初始化
	#defattr(create,function,"菜单的初始化代码");
	w=(x2-x1)/menu_xn;
	h=(y2-y1-dotm*2)/menu_yn;
	slist=strlist_creat(memo);
	makehotarea();

}
void onclick(){}
void draw(){//绘制背景
	
}

void show(){	//刷新数据
//从(0,40)开始 到>y2为止
	int x;
	int y;
	int co;
	int i;
	str ms;
	int pn;
	int iconn;
	int xs;
	int ys;
	tranmode(0);
	label(dotm,x1,y1,x2,y1+dotm+6,text,cc,3,1);
	co=strlist_count(slist);
	x=0;y=dotm*2;
	tranmode(1);
	for (i=0;i<co ;i++ )
	{	ms=strlist_get(slist,i);
	//echo (ms);
		xs=x+(w-32)/2;
		ys=(h-58)/3;
		pn=explode_num(ms,"|",0);
		iconn=explode_num(ms,"|",1);
		if (pn==0){
		icon(xs,y+ys,picn,xn,yn,iconn);
		}
		else pic(xs,y+ys,pn);

		label(dotm,x+2,y+ys*2+32,x+w-2,y+ys*2+32+dotm,explode_str(ms,"|",2),cc,bc,ali);
		//echo ("[");echo(x);echo("]");
		x=x+w;
		if (x>=x2-w)
		{	y=y+h;
			x=0;
			if (y>y2)
			{	return;
			}
		}
	}
}

void onmouse(int t,int rn){
	//触摸时间
	str ms;
	int pn;
	//showbutton(t,rn);
	//echo ("{");echo(rn);echo("-");echo(t);echo("}");

	tranmode(1);
	hotbox(t,rn,1,63);
	if (t==2)
	{	ms=strlist_get(slist,rn);
		//echo(ms);
		pn=explode_num(ms,"|",3);
		gopage(pn);
	}
}



