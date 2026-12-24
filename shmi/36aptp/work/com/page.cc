//page控件
int x1=0;
int y1=0;
int x2=0;
int y2=0;
int status=0;
int status2=0;
int mode = 1;#defattr(mode,select,"背景模式","0:纯色背景;1:图片背景;2:上下过度色背景;");
int bc=0;#defattr(bc,color,"mode0:纯色背景的背景色");
int pn=2;#defattr(pn,pic,"mode1:图片背景的背景图");
int color1=0x001f;#defattr(color1,rgbval,"mode2:上下过渡色背景的上颜色值");
int color2=0x0000;#defattr(color2,rgbval,"mode2:上下过渡色背景的下颜色值");
str pagename="";#defattr(pagename,str,"当前页面的程序名称");
void create(){
	#defattr(create,function,"在此书写当前页的初始化代码");
	//在此书写当前页的初始化
}

void draw(){//绘制背景
	if (mode==0){
		bcls(bc);
	}else if (mode==1){
		bpic(pn);
	}else if (mode==2){
		bgrad(color1,color2);
	}
	
}

void show(){	//刷新数据
	
}

void init(){
	//page0 中的此函数书写整个app的IO初始化
}

