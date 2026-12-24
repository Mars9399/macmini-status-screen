/*标准控件模板

*/
//-------声明控件的基础属性，基础属性不可以调整顺序
int x1=0;#defattr(x1,int,"左上角X1坐标");
int y1=0;#defattr(y1,int,"左上角y1坐标");
int x2=200;#defattr(x2,int,"右下角X2坐标");
int y2=150;#defattr(y2,int,"右下角y2坐标");
int status=0x00000080;#defattr(status,status,"状态寄存器");
int status2=0x00;#defattr(status2,status2,"状态寄存器");

//--------开始在此定义控件的用户属性----------
str text="文本，段落";#defattr(text,text,"显示字符串");
int dotm=16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int cc=15;#defattr(cc,color,"显示汉字的颜色");
int bc=11;#defattr(bc,color,"背景色");
int boxc=0;#defattr(boxc,color,"边框颜色");
int zjj=0;#defattr(zjj,int,"字间距");
int hjj=0;#defattr(hjj,int,"行间距");
int line=0;#defattr(line,int,"当前显示的行，0表示第一行");
int mode=0;#defattr(mode,select,"控制模式","0:仅显示;1:自动滚动到底停;2:反复滚动;");
//--------开始定义内部属性
int tl=1;	//总行数

//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create(){
	//在此书写当前页的初始化

}
void draw(){//绘制背景
	
}

void show(){	//刷新数据
	int ll;
	automode(bc);
	box(x1,y1,x2,y2,boxc);
	ll=showboxstring();
	//echo(ll);
	if (ll>tl) tl=ll;
}

void onmouse(int t,int rn){
	//触摸时间
}

void ontimer(){
	line++;
	if (line>tl) line=0;
	
}

