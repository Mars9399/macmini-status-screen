
//-------声明控件的基础属性，基础属性不可以修改，也不可以调整顺序
int x1=10;#defattr(x1,int,"左上角X1坐标");
int y1 = 10;#defattr(y1,int,"左上角y1坐标");
int x2 = 110;#defattr(x2,int,"右下角X2坐标");
int y2 = 50;#defattr(y2,int,"右下角y2坐标");
int status=0x00000000;#defattr(status,status,"状态寄存器");
int status2 = 0x0000;
//--------开始在此定义控件的用户属性,比如以下常用属性：----------
str tcol="40|60|80";#defattr(tcol,str,"列宽设置");
str trow="20|40|40";#defattr(trow,str,"行宽设置");
str cell="标题1|标题2|标题2\r\na|b|c\r\n1|2|@";#defattr(cell,text,"表格内容");
int dotm = 16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int cc = 15;#defattr(cc,color,"显示汉字的颜色");
int bc = 63;#defattr(bc,color,"背景颜色");
int gc = 2;#defattr(gc,color,"表格颜色");
int xn=3;#defattr(xn,int,"x方向格子数量");
int yn=3;#defattr(yn,int,"y方向格子数量");

//int pic = 0;#defattr(pic,pic,"选择图片");
//--------开始定义内部属性,不加#defattr,即控件内部变量，在上位机属性列表中不出现
//比如： 
//int a=0;
void setcell(int m,int n,str cellstr)
{	//设置某个cell的值，m列n行
	int sp;
	int count;
	str ss;
	str ns;
	sp=strlist_creat(cell);
	count=strlist_count(sp);
	if (n>=count) return;
	ss=strlist_get(sp,n);
	ns=explode_set(ss,"|",m,cellstr);
	if (ns==ss) return;
	strlist_set(sp,n,ns);
	cell=cell;//由于strlist是直接修改存储区的内容，因此需要自己赋值一下完成数据变化以触发自动刷新
}
//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create()
{	//在此书写当前页的初始化,比如根据图片的大小，重新计算x2,y2
	int i;
	int j;
	int sp;
	x2=x1;
	for (i=0;i<xn;i++)
	{	x2=x2+explode_num(tcol,"|",i);
	}
	y2=y1;
	for (i=0;i<yn;i++)
	{	y2=y2+explode_num(trow,"|",i);
	}
	
}

//---draw():绘制背景，所有不变的东西，不随数据变化的东西都称之为背景界面
void draw()
{    //在此书写绘制背景的语句
	//automode(bc); or tranmode(n);//选择显示模式，具体讲解请参见语句说明书
	int i;
	int j;
	int sp;
	int x;
	automode(bc);
	//绘制竖线
	pl(x1,y1,x1,y2,gc);
	x=x1;
	for (i=0;i<xn;i++)
	{	x=x+explode_num(tcol,"|",i);
		pl(x,y1,x,y2,gc);
	}
	//绘制横线
	pl(x1,y1,x2,y1,gc);
	x=y1;
	for (i=0;i<yn;i++)
	{	x=x+explode_num(trow,"|",i);
		pl(x1,x,x2,x,gc);
	}
}

//---show():刷新前景数据，也就是自定义属性发生变化时，界面跟着变得部分
void show()
{    //在此书写刷新前景的语句
	//automode(bc); or tranmode(n); //选择显示模式，具体讲解请参见语句说明书
	int i;
	int j;
	int sp;
	int ax;
	int ay;
	int bx;
	int by;
	str ss;
	str s;
	sp=strlist_creat(cell);
	automode(bc);
	ay=y1;
	for (j=0;j<yn;j++){
		ax=x1;	
		by=ay+explode_num(trow,"|",j);
		ss=strlist_get(sp,j);
		for (i=0;i<xn;i++){
			bx=ax+explode_num(tcol,"|",i);
			s=explode_str(ss,"|",i);
			if (s!="@"){
				label(dotm,ax+1,ay+1,bx-1,by-1,s,cc,bc,1);
			}
			ax=bx;
		}
		ay=by;
	}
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
}

//----在此书写其他的控件方法
//某个方法加： #defattr(方法名,function,"方法说明");语句后，在界面编辑时双击控件，可以在页面程序中立即继承此方法


