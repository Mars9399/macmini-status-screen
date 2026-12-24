
//-------声明控件的基础属性，基础属性不可以修改，也不可以调整顺序
int x1=10;#defattr(x1,int,"左上角X1坐标");
int y1 = 10;#defattr(y1,int,"左上角y1坐标");
int x2 = 110;#defattr(x2,int,"右下角X2坐标");
int y2 = 50;#defattr(y2,int,"右下角y2坐标");
int status=0x00008080;#defattr(status,status,"状态寄存器");
int status2 = 0x0000;
//--------开始在此定义控件的用户属性,比如以下常用属性：----------
//str text="演示系统";#defattr(text,str,"显示字符串");
int dotm = 16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int val = 0;#defattr(val,int,"开关变量 0-关  1-开");
int color=2047;#defattr(color,rgbval,"控件的颜色基色");
int bmode=0;#defattr(bmode,select,"背景色调","0:深色背景;1:浅色背景");
//int cc = 15;#defattr(cc,color,"显示汉字的颜色");
int bc = 63;#defattr(bc,color,"背景颜色");
//int pic = 0;#defattr(pic,pic,"选择图片");
//--------开始定义内部属性,不加#defattr,即控件内部变量，在上位机属性列表中不出现
int w=0; 
int h=0;

void onchange(){}; #defattr(onchange,function,"开关变化事件");

//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create()
{	//在此书写当前页的初始化,比如根据图片的大小，重新计算x2,y2
	h=dotm*14/10;
	w=h*3;
	x2=x1+w;
	y2=y1+h;
}

//---draw():绘制背景，所有不变的东西，不随数据变化的东西都称之为背景界面
void draw()
{    //在此书写绘制背景的语句
	//automode(bc); or tranmode(n);//选择显示模式，具体讲解请参见语句说明书
	
}

//---show():刷新前景数据，也就是自定义属性发生变化时，界面跟着变得部分
void show()
{    //在此书写刷新前景的语句
	//automode(bc); or tranmode(n); //选择显示模式，具体讲解请参见语句说明书
	int r;
	r=h/2;
	makelayer();
	gradbasecolor(color,bmode);
	boxf(x1,y1,x2,y2,bc);
	if (val==0)
	{	//关模式
		cirbox(x1,y1,x2,y2,r,20);
		circlefill(x1+h*2+r,y1+r,h*2/5,20);
		label(dotm,x1+r,y1+1,x1+r*3,y2-1,"关",16,bc,1);
	}
	else{
		//开模式
		cirbox(x1,y1,x2,y2,r,16);
		circlefill(x1+r,y1+r,h*2/5,16);
		label(dotm,x1+h,y1+1,x1+r*5,y2-1,"开",16,bc,1);
	}
}

//----onmouse方法，用户点击触摸屏上的热区，会调用此方法，其中：
//t:触摸模式： t=0 按下鼠标按钮，相当于触摸屏点击 ;t=1 鼠标移动 ；t=2鼠标抬起
//rn:热区编号，允许一个控件对应多个热区，多个热区靠rn变量识别，对于按钮等整个控件一个热区，可以忽视rn
void onmouse(int t,int rn)
{   //在此书写有关热区处理方法的代码
	int r;
	r=h/2;
	if(t==0){
		cirboxfill(x1,y1,x2,y2,r,20);	
	}
	if (t==2){
		if (val==0) {val=1;}else{val=0;}
		onchange();
	}
}

//----ontimer方法：status中设置的定时器会调用此方法
//当本控件有属性数值发生变化后，系统会自动调用show方法显示，定时器代码中无需操作界面
void ontimer()
{   //在此书写有关定期器对数据的修改代码
}

//----在此书写其他的控件方法
//某个方法加： #defattr(方法名,function,"方法说明");语句后，在界面编辑时双击控件，可以在页面程序中立即继承此方法


