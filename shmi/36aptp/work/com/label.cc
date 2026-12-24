//label控件
int x1=120;#defattr(x1,int,"左上角X1坐标");
int y1=6;#defattr(y1,int,"左上角y1坐标");
int x2=220;#defattr(x2,int,"右下角X2坐标");
int y2=42;#defattr(y2,int,"右下角y2坐标");
int status=0;#defattr(status,status,"状态寄存器");
int status2=0;#defattr(status2,status2,"状态寄存器");

str text="标签";#defattr(text,str,"显示字符串");
int num=0;#defattr(num,int,"显示数值");
int dotm=16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int mode=0;#defattr(mode,select,"显示模式","0:字符串（显示text属性值）;1:数字（显示num属性值）");
int cc=15;#defattr(cc,color,"显示汉字的颜色");
int bc=63;#defattr(bc,color,"背景色");
int ali=1;#defattr(ali,select,"显示位置","0:居左;1:居中;2:居右");

void create(){
	//在此书写当前页的初始化
}

void draw(){//绘制背景
	//box(x1,y1,x2,y2,cc);
	
}

void show(){	//刷新数据
	automode(bc);
	if (mode==0){
		//字符串模式
		label(dotm,x1,y1,x2,y2,text,cc,bc,ali);
	}
	else{
		//数值类型
		label(dotm,x1,y1,x2,y2,num,cc,bc,ali);
	}
}


