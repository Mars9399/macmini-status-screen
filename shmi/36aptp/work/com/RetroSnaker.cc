
//-------声明控件的基础属性，基础属性不可以修改，也不可以调整顺序
int x1=10;#defattr(x1,int,"左上角X1坐标");
int y1 = 10;#defattr(y1,int,"左上角y1坐标");
int x2 = 110;#defattr(x2,int,"右下角X2坐标");
int y2 = 50;#defattr(y2,int,"右下角y2坐标");
int status=1343488;#defattr(status,status,"状态寄存器");
int status2 = 0x0000;
//--------开始在此定义控件的用户属性,比如以下常用属性：----------
int sc = 2;#defattr(sc,color,"蛇身子的颜色");
int dc = 1;#defattr(dc,color,"豆子的颜色");
int gbc = 21;#defattr(gbc,color,"格子背景颜色");
int bc = 63;#defattr(bc,color,"背景颜色");
int gsize=15;#defattr(gsize,int,"每个格子的尺寸");
int gn=20;#defattr(gn,int,"格子矩阵点数，受字符串长度限制，最大32x32");


//str text="演示系统";#defattr(text,str,"显示字符串");
//int dotm = 16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
//int pic = 0;#defattr(pic,pic,"选择图片");
//--------开始定义内部属性,不加#defattr,即控件内部变量，在上位机属性列表中不出现
//比如： 
//int a=0;
int x=0;	//蛇头x坐标
int y=0;	//蛇头y坐标
int fx=0;	//当前蛇头方向
str ss="000";	//蛇身子字符串
int dx=0;	//豆子坐标x
int dy=0;	//豆子坐标y
int isgameover=0;	//=1 表示GAMEOVER;
int dbz=0;	//=1 表示豆子已经吃了，需要再放一个

void oneat(){}	//吃豆子事件
 #defattr(oneat,function,"吃豆事件");
void drawbox(int xx,int yy,int cc)
{	//按格子坐标绘制一个点
	boxf(x1+xx*gsize,y1+yy*gsize,x1+xx*gsize+gsize-2,y1+yy*gsize+gsize-2,cc);
}


void drawsnaker(int mode)	//画蛇
{	//mode=0 初始画蛇  =1move中画蛇 =2检测是否在豆坐标 =3（=1时吃了豆子）
	int i;
	int ln;	//字符串长度 蛇身子长度
	int sx;	//循环中蛇身子的坐标
	int sy;
	int c;	//字符串asc码
	ln=strlen(ss);
	sx=x;
	sy=y;
	for (i=0;i<ln;i++)
	{	if ((sx<0)||(sy<0)||(sx>=gn)||(sy>=gn)) {
			isgameover=1;
			return;
		}
		if (i>0){
			if ((sx==x)&&(sy==y)){
				isgameover=1;
				return;
			}
		}
		if (mode==2){	//检测豆子坐标
			if ((dx==sx)&&(dy==sy)){isgameover=1;return;}
		}
		else{
			if ((dx==sx)&&(dy==sy))	//吃到豆子
			{	mode=3;	//不删除蛇尾
				oneat();
				dbz=0;
			}
		}
		if ((i==0) ||(mode==0))drawbox(sx,sy,sc);
		c=idxof(ss,i);
		if (c==0x30) { sy--;}
		else {
			if (c==0x31) {sx++;} 
			else{
				if (c==0x32){sy++;}
				else {sx--;}
			}
		}

		if (mode==1){
			//move 画蛇，需要删除最后一点
			if (i==ln-1){
				drawbox(sx,sy,gbc);
				ss=substr(ss,0,-1);
			}
		}
		
	}
	
}
void placebean()
{	//放置一个豆子
	int bz=1;
	while (bz==1)
	{	dx=rand(gn-2);
		dy=rand(gn-2);
		isgameover=0;
		drawsnaker(2);	//检测豆坐标
		if (isgameover==0){
			//表示坐标没问题
			drawbox(dx,dy,dc);
			bz=0;
			dbz=1;
		}
	}
}


//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create()
{	//在此书写当前页的初始化,比如根据图片的大小，重新计算x2,y2
	x2=x1+gn*gsize+1;
	y2=y1+gn*gsize+1;
	x=gn/2;
	y=x;
	
}
//---draw():绘制背景，所有不变的东西，不随数据变化的东西都称之为背景界面
void draw()
{    //在此书写绘制背景的语句
	//automode(bc); or tranmode(n);//选择显示模式，具体讲解请参见语句说明书
	int i;
	int j;
	automode(bc);
	for (i=0;i<gn;i++)
	{	echo(i);
		for (j=0;j<gn;j++)
		{	boxf(x1+j*gsize,y1+i*gsize,x1+j*gsize+gsize-2,y1+i*gsize+gsize-2,gbc);
		}
	}
	placebean();
}

//---show():刷新前景数据，也就是自定义属性发生变化时，界面跟着变得部分
void show()
{    //在此书写刷新前景的语句
	//automode(bc); or tranmode(n); //选择显示模式，具体讲解请参见语句说明书
	automode(bc);
	if (isgameover==1){
		label(32,x1,y1,x2,y1+(y2-y1)/2,"GAME OVER",1,bc,1);
		label(16,x1,y1+(y2-y1)/2-1,x2,y2,"Touch to start!",1,bc,1);
		return;
	}
	drawsnaker(0);
	//placebean();
}

void snakermove()	//蛇前进一步，方向在fx属性中 0下 2上
{	
	if (fx==0)
	{	//0 下
		y++;
		ss="0"+ss;
	}
	else
	{	if (fx==1){x--;ss="1"+ss;}
		else
		{	if (fx==2) {y--;ss="2"+ss;}
			else
			{	x++;ss="3"+ss;
			}
		}
	}
	drawsnaker(1);
	
}

//----onmouse方法，用户点击触摸屏上的热区，会调用此方法，其中：
//t:触摸模式： t=0 按下鼠标按钮，相当于触摸屏点击 ;t=1 鼠标移动 ；t=2鼠标抬起
//rn:热区编号，允许一个控件对应多个热区，多个热区靠rn变量识别，对于按钮等整个控件一个热区，可以忽视rn
void onmouse(int t,int rn)
{   //在此书写有关热区处理方法的代码
	if (t==0)
	{	fx=0; ss="000";
		create();
		isgameover=0;
		dbz=0;
		automode(bc);
		boxf(x1,y1,x2,y2,bc);
		draw();
	}
}

//----ontimer方法：status中设置的定时器会调用此方法
//当本控件有属性数值发生变化后，系统会自动调用show方法显示，定时器代码中无需操作界面
void ontimer()
{   //在此书写有关定期器对数据的修改代码
	if (isgameover==1) return;
	automode(bc);
	if (dbz==0) placebean();
	snakermove();
}

//----在此书写其他的控件方法
//某个方法加： #defattr(方法名,function,"方法说明");语句后，在界面编辑时双击控件，可以在页面程序中立即继承此方法


