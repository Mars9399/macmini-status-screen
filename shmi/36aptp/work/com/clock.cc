
//-------声明控件的基础属性，基础属性不可以修改，也不可以调整顺序
int x1=0;#defattr(x1,int,"左上角X1坐标");
int y1 = 0;#defattr(y1,int,"左上角y1坐标");
int x2 = 240;#defattr(x2,int,"右下角X2坐标");
int y2 = 240;#defattr(y2,int,"右下角y2坐标");
int status=1966080;#defattr(status,status,"状态寄存器");
int status2 = 0x0000;
//--------开始在此定义控件的用户属性,比如以下常用属性：----------
//str text="演示系统";#defattr(text,str,"显示字符串");
//int dotm = 16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int hc = 22;#defattr(hc,color,"时针颜色");
int mc = 11;#defattr(mc,color,"分针颜色");
int sc = 1;#defattr(sc,color,"秒针颜色");
int hr = 60;#defattr(hr,int,"时针长度");
int mr = 80;#defattr(mr,int,"分针长度");
int sr = 110;#defattr(sr,int,"秒针长度");
int picn = 0;#defattr(picn,pic,"表盘图片，必须是方的");
//--------开始定义内部属性,不加#defattr,即控件内部变量，在上位机属性列表中不出现
//比如： 
//int a=0;
int h=0;
int m=0;
int s=0;
//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create()
{	//在此书写当前页的初始化,比如根据图片的大小，重新计算x2,y2
	if (picn==0) return;
	x2=x1+getpicwidth(picn);
	y2=y1+getpicheigth(picn);
	h=rtc_getval(8);
	m=rtc_getval(4);
	s=rtc_getval(5);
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
	int pw;
	int xx;
	int yy;
	pw=(x2-x1)/2;
	xx=x1+pw;
	yy=y1+pw;
	makelayer();
	if (picn>0)pic(x1,y1,picn);
	drawmeter(xx,yy,hr,90+h*30,hc,5);
	drawmeter(xx,yy,mr,90+m*6,mc,3);
	drawmeter(xx,yy,sr,90+s*6,sc,1);
}

//----onmouse方法，用户点击触摸屏上的热区，会调用此方法，其中：
//t:触摸模式： t=0 按下鼠标按钮，相当于触摸屏点击 ;t=1 鼠标移动 ；t=2鼠标抬起
//rn:热区编号，允许一个控件对应多个热区，多个热区靠rn变量识别，对于按钮等整个控件一个热区，可以忽视rn
void onmouse(int t,int rn)
{   //在此书写有关热区处理方法的代码
}

//----ontimer方法：status中设置的定时器会调用此方法
//当本控件有属性数值发生变化后，系统会自动调用show方法显示，定时器代码中无需操作界面
void ontimer()
{   //在此书写有关定期器对数据的修改代码
	h=rtc_getval(8);
	m=rtc_getval(4);
	s=rtc_getval(5);
}

//----在此书写其他的控件方法
//某个方法加： #defattr(方法名,function,"方法说明");语句后，在界面编辑时双击控件，可以在页面程序中立即继承此方法


