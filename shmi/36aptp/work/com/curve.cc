//label控件
int x1=0;#defattr(x1,int,"左上角X1坐标");
int y1=0;#defattr(y1,int,"左上角y1坐标");
int x2=200;#defattr(x2,int,"右下角X2坐标");
int y2=160;#defattr(y2,int,"右下角y2坐标");
int status=0x00000080;#defattr(status,status,"状态寄存器");
int status2=0x00;#defattr(status2,status2,"状态寄存器");
int c1=1;#defattr(c1,color,"1号曲线颜色值");
int c2=2;#defattr(c2,color,"2号曲线颜色值");
int c3=3;#defattr(c3,color,"3号曲线颜色值");
int c4=4;#defattr(c4,color,"4号曲线颜色值");
int cb=21;#defattr(cb,color,"格子颜色值");
int bc=63;#defattr(bc,color,"背景色");
int xn=20;#defattr(xn,int,"x方向格子数量");
int yn=10;#defattr(yn,int,"y方向格子数量");
//-----内部属性----------------
int t1=65535;
int t2=65535;
int t3=65535;
int t4=65535;

int pst=0;
int pen=0;;
int max=0;//#defattr(max,int,"曲线最大buf长度");
int width=0;//#defattr(width,int,"每格宽度");
int height=0;//#defattr(height,int,"每格高度");
int da1=0;
int da2=0;
int da3=0;
int da4=0;
void set(int d1,int d2,int d3,int d4){
//void set(int d1){
	
	if (t1!=65535) setbin(t1,pen,d1);	
	if (t2!=65535) setbin(t2,pen,d2);
	if (t3!=65535) setbin(t3,pen,d3);
	if (t4!=65535) setbin(t4,pen,d4);
	pst++;if (pst>=max) pst=0;
	pen++;if (pen>=max) pen=0;
	da1=d1;da2=d2;da3=d3;da4=d4;
}

void create(){
	//在此书写当前页的初始化
	#defattr(create,function,"曲线的初始化设置");
	int i;
	int j;
	width=(x2-x1)/xn;
	height=(y2-y1)/yn;
	x2=x1+width*xn;
	y2=y1+height*yn;
	max=x2-x1;
	pen=max-1;
	
}

void show(){	//刷新数据
	makelayer();

	drawgrid(x1,y1,xn,yn,width,height,cb,bc);
	if (t1!=65535)  drawcurve(x1,y1,y2-y1,t1,pst,max,c1);//绘制曲线
	if (t2!=65535)  drawcurve(x1,y1,y2-y1,t2,pst,max,c2);//绘制曲线
	if (t3!=65535)  drawcurve(x1,y1,y2-y1,t3,pst,max,c3);//绘制曲线
	if (t4!=65535)  drawcurve(x1,y1,y2-y1,t4,pst,max,c4);//绘制曲线
	
}

void draw(){//绘制背景
	//makelayer();
	automode(bc);

	drawgrid(x1,y1,xn,yn,width,height,cb,bc);
}

void ontimer(){
	
	if (t1!=65535) {da1=da1+rand(4)-2;setbin(t1,pen,da1);}	
	if (t2!=65535) {da2=da2+rand(4)-2;setbin(t2,pen,da2);}	
	if (t3!=65535) {da3=da3+rand(4)-2;setbin(t3,pen,da3);}	
	if (t4!=65535) {da4=da4+rand(4)-2;setbin(t4,pen,da4);}	
	pst++;if (pst>=max) pst=0;
	pen++;if (pen>=max) pen=0;
}



