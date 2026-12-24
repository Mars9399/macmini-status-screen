//apic 控件
int x1=10;#defattr(x1,int,"左上角X1坐标");
int y1=110;#defattr(y1,int,"左上角y1坐标");
int x2=110;#defattr(x2,int,"右下角X2坐标");
int y2=150;#defattr(y2,int,"右下角y2坐标");
int status=0x00020080;#defattr(status,status,"控件属性值，可以在此调节动态图片的播放速度");
int status2=0x00;#defattr(status2,status2,"状态寄存器");

int pic=28;#defattr(pic,pic,"图片");
int xn=4;#defattr(xn,int,"帧数");
int n=1;#defattr(n,int,"当前帧数");
void create(){
	//在此书写当前页的初始化
	x2=x1+getpicwidth(pic)/xn;
	y2=y1+getpicheigth(pic);
}
void onclick(){}
void draw(){//绘制背景
	//box(x1,y1,x2,y2,cc);
	//icon(x1,y1,pic,xn,1,n);	
}

void show(){	//刷新数据
	icon(x1,y1,pic,xn,1,n);	
}

void ontimer(){
	n++;
	if (n>=xn)
	{	n=0;
	}
}

void stop(){
	settimer(0);
}
void start(){
	settimer(2);
}


