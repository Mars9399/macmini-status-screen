
//-------声明控件的基础属性，基础属性不可以修改，也不可以调整顺序
int x1=10;#defattr(x1,int,"左上角X1坐标");
int y1 = 10;#defattr(y1,int,"左上角y1坐标");
int x2 = 110;#defattr(x2,int,"右下角X2坐标");
int y2 = 50;#defattr(y2,int,"右下角y2坐标");
int status=0x0000;#defattr(status,status,"状态寄存器");
int status2 = 0x0000;
//--------开始在此定义控件的用户属性,比如以下常用属性：----------
str listtext="选项一\r\n选项二";#defattr(listtext,text,"选项字符串，换行分隔");
str seltext="";#defattr(seltext,str,"被选择的选项字符串");
int dotm = 16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int color=2047;#defattr(color,rgbval,"控件的颜色基色");
int bmode=0;#defattr(bmode,select,"背景色调","0:深色背景;1:浅色背景");
int cc = 15;#defattr(cc,color,"显示汉字的颜色");
int bc = 63;#defattr(bc,color,"背景颜色");
int line = 8;#defattr(line,int,"选项显示的行数");
//--------开始定义内部属性,不加#defattr,即控件内部变量，在上位机属性列表中不出现
//比如： 
int h=0;	//每行高度
int vstart=0;	//第一行针对的选项位置
//int seln=0;	//当前选中，注意这个是0~line，显示位置，不是选项位置
int tn=0;	//总共有几个选项
int strn=0;	//选项字符串句柄

void reloadtext(){	//变更完seltext，必须要重新调用一下reloadtext();
	strn=strlist_creat(listtext);
	tn=strlist_count(strn);
}
//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create()
{	//在此书写当前页的初始化,比如根据图片的大小，重新计算x2,y2
	int i;
	int ys;
	h=dotm*12/10+4;	//4点行间距
	y2=y1+(line+2)*h+4;	//最后一行没有间距，正好4点，上下边框各2点
	reloadtext();
	addhotarea(x1+2,y1+2,x2-2,y1+h-2,60,40);
	addhotarea(x1+2,y2-h+2,x2-2,y2-2,61,40);
	for (i=0;i<line;i++)
	{	ys=y1+2+h+i*h;
		addhotarea(x1+2,ys,x2-2,ys+h-4,i,40);
	}
}

//---draw():绘制背景，所有不变的东西，不随数据变化的东西都称之为背景界面
void draw()
{    //在此书写绘制背景的语句
	//automode(bc); or tranmode(n);//选择显示模式，具体讲解请参见语句说明书
	automode(bc)
	gradbasecolor(color,bmode);
	box(x1,y1,x2,y2,16);
	box(x1+1,y1+1,x2-1,y2-1,0);
	//boxf(x1+2,y1+2,x2-2,y1+h-2,20);
	label(dotm,x1+2,y1+2,x2-2,y1+h-2,"",cc,20,1);
	
	//boxf(x1+2,y2-h+2,x2-2,y2-2,20);
	label(dotm,x1+2,y2-h+2,x2-2,y2-2,"",cc,20,1);
}

//---show():刷新前景数据，也就是自定义属性发生变化时，界面跟着变得部分
void show()
{    //在此书写刷新前景的语句
	//automode(bc); or tranmode(n); //选择显示模式，具体讲解请参见语句说明书
	int i;
	int ys;
	str vs;
	automode(bc)
	gradbasecolor(color,bmode);
	for (i=0;i<line;i++)
	{	ys=y1+2+h+i*h;
		vs=strlist_get(strn,i+vstart);
		if((vs==seltext)&&(vs!="")){
			//选中
			label(dotm,x1+3,ys+1,x2-3,ys+h-5,vs,bc,16,0);
		}
		else{
			//未选中
			label(dotm,x1+3,ys+1,x2-3,ys+h-5,vs,cc,bc,0);
		}
		box(x1+2,ys,x2-2,ys+h-4,20);
	}
	//上
	if (vstart>0)
	{//显示 
	   	label(16,x1+2,y1+2,x2-2,y1+h-2,"",cc,20,1);
	}
	else{
		label(16,x1+2,y1+2,x2-2,y1+h-2,"",23,23,1);
	}
	if ((tn-vstart)>line)
	{	//显示
		label(16,x1+2,y2-h+2,x2-2,y2-2,"",cc,20,1);
	}
	else{
		label(16,x1+2,y2-h+2,x2-2,y2-2,"",23,23,1);
	}
	
}

void onselect(){
	 #defattr(onselect,function,"选择后执行的事件");
}
//----onmouse方法，用户点击触摸屏上的热区，会调用此方法，其中：
//t:触摸模式： t=0 按下鼠标按钮，相当于触摸屏点击 ;t=1 鼠标移动 ；t=2鼠标抬起
//rn:热区编号，允许一个控件对应多个热区，多个热区靠rn变量识别，对于按钮等整个控件一个热区，可以忽视rn
void onmouse(int t,int rn)
{   //在此书写有关热区处理方法的代码
    str vs;
    int ys;
//    echo("[");echo(t);echo("-");echo(rn);echo("]");
    automode(bc)
   gradbasecolor(color,bmode);
    if (rn<line){
    	//选项点击
    	vs=strlist_get(strn,rn+vstart);
    	ys=y1+2+h+rn*h;
    	if (t==0){
    		label(dotm,x1+3,ys+1,x2-3,ys+h-5,vs,cc,20,0);
    	}
    	if (t==2){
    		label(dotm,x1+3,ys+1,x2-3,ys+h-5,vs,cc,16,0);
    		//选中
    		seltext=vs;
    		onselect();
    	}
    }
    if ((rn==60)&&(vstart>0)){ //上
    	if (t==0){label(16,x1+2,y1+2,x2-2,y1+h-2,"",cc,16,1);}
	if (t==2){
		label(16,x1+2,y1+2,x2-2,y1+h-2,"",cc,20,1);
		vstart=vstart-line;
		if (vstart<0) vstart=0;
	}
    }
    if (((tn-vstart)>line)&&(rn==61)){
    	if (t==0) {label(16,x1+2,y2-h+2,x2-2,y2-2,"",cc,16,1);}
    	if (t==2){
    		label(16,x1+2,y2-h+2,x2-2,y2-2,"",cc,20,1);
    		vstart=vstart+line;
    		
    	}
    }
}

//----ontimer方法：status中设置的定时器会调用此方法
//当本控件有属性数值发生变化后，系统会自动调用show方法显示，定时器代码中无需操作界面
void ontimer()
{   //在此书写有关定期器对数据的修改代码
}

//----在此书写其他的控件方法
//某个方法加： #defattr(方法名,function,"方法说明");语句后，在界面编辑时双击控件，可以在页面程序中立即继承此方法


