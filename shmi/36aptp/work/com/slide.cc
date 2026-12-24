//button控件
int x1=10;#defattr(x1,int,"左上角X1坐标");
int y1=50;#defattr(y1,int,"左上角y1坐标");
int x2=210;#defattr(x2,int,"右下角X2坐标");
int y2=90;#defattr(y2,int,"右下角y2坐标");
int status=0x02008010;#defattr(status,status,"状态寄存器");
int status2=0x00;#defattr(status2,status2,"状态寄存器");

int cc=1;#defattr(cc,int,"显示汉字的颜色");
int bc=63;#defattr(bc,int,"背景色");
int val=0;#defattr(val,int,"值 0-100");
int hv=0;//#defattr(hv,int,"0-横 1-竖");
int w=0;
int oval=0;  //滑动前的老值
void create(){
	//在此书写当前页的初始化
	if ((x2-x1)>(y2-y1))
	{	//横向
		hv=0;
		w=y2-y1-3;
	}
	else{ //纵向
		hv=1;
		w=x2-x1-3;
	}
}
void onchange(){} ;#defattr(onchange,function,"滑块移动的事件");
void draw(){//绘制背景
	automode(bc);
	boxf(x1,y1,x2,y2,bc);
	box(x1,y1,x2,y2,cc);
}

void show(){	//刷新数据
	int j;
	automode(bc);
	if (hv==0)
	{	j=(x2-x1-4-w)*val/100+x1+2;
		if (j>x1+2)
		{ boxf(x1+2,y1+2,j-1,y2-2,bc);
		}
		boxf(j,y1+2,j+w-1,y2-2,cc);
		if ((j+w)<x2-2)
		{ boxf(j+w+1,y1+2,x2-2,y2-2,bc);
		}
	}
	else{
		j=(y2-y1-4-w)*val/100+y1+2;
		if (j>y1+2)
		{	boxf(x1+2,y1+2,x2-1,j-1,bc);
		}
		boxf(x1+2,j,x2-2,j+w,cc);
		if (j+w<y2-2)
		{ boxf(x1+2,j+w+1,x2-1,y2-2,bc);
		}
	}
}

void onmouse(int t,int rn){
	//触摸时间
	if (t==0)
	{	oval=val;
	}
}
void onmove(int x,int y,int dx,int dy){
	//x,y 当前鼠标位置  dx,dy是触摸落笔位置
	/*echo("\r\nx:");echo(x);
	echo("\r\ny:");echo(y);
	echo("\r\ndx:");echo(dx);
	echo("\r\ndy:");echo(dy);
	echo("\r\nhv:");echo(hv);
	echo("\r\nval:");echo(val);
	echo("\r\noval:");echo(oval);
	*/
	if (hv==0)
	{	val=oval+(x-dx)*100/(x2-x1-w-4);
	}
	else{
		val=oval+(y-dy)*100/(y2-y1-w-4);
	}
	if (val<0) val=0;
	if (val>100) val=100;
	onchange();
}




