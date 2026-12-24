//button控件
int x1=10;#defattr(x1,int,"左上角X1坐标");
int y1=10;#defattr(y1,int,"左上角y1坐标");
int x2=110;#defattr(x2,int,"右下角X2坐标");
int y2=50;#defattr(y2,int,"右下角y2坐标");
int status=0x8080;#defattr(status,status,"状态寄存器");
int status2=0x00;#defattr(status2,status2,"状态寄存器");

str text="按钮";#defattr(text,str,"显示字符串");
int dotm=16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int cc=15;#defattr(cc,color,"显示汉字的颜色");
int bc=63;#defattr(bc,color,"背景色");
int ali=1;#defattr(ali,select,"显示位置","0:居左;1:居中;2:居右");
int btype=0;#defattr(btype,int,"边框类型");
int cbc=8;#defattr(cbc,int,"按下时的背景色");



void create(){
	//在此书写当前页的初始化
}
void onclick(){
  #defattr(onclick,function,"在此书写按钮按下后的代码");
}
void draw(){//绘制背景
	//box(x1,y1,x2,y2,cc);
	
}

void show(){	//刷新数据
	automode(bc);
	restcolor();
	showbutton(2,255);
}

void onmouse(int t,int rn){
	//触摸时间
	automode(bc);
	restcolor();
	showbutton(t,rn);
	if (t==2)
	{ onclick();
	}
}

void ontimer()
{
}
