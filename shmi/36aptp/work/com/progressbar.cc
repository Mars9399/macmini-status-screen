int x1=0;#defattr(x1,int,"左上角X1坐标");
int y1=0;#defattr(y1,int,"左上角y1坐标");
int x2=170;#defattr(x2,int,"右下角X2坐标");
int y2=20;#defattr(y2,int,"右下角y2坐标");
int status=0;#defattr(status,status,"状态寄存器");
int status2=0;#defattr(status2,status2,"状态寄存器");
int pos=50;#defattr(pos,int,"进度值 0~100");
int fc=1;	#defattr(fc,color,"滑块颜色");
int cec=2;	#defattr(cec,color,"格子颜色");
int bc=0;	#defattr(bc,color,"背景色");

void create(){
	
}

void draw(){//绘制背景
	automode(bc);
	box(x1,y1,x2,y2,cec);
}

void show(){	//刷新数据
	int a;
	automode(bc);
	a=(x2-x1-4)*pos/100+x1;
	boxf(x1+2,y1+2,a,y2-2,fc);
	boxf(a+1,y1+2,x2-2,y2-2,bc);
}

