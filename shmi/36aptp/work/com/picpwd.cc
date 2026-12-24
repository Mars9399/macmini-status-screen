
//-------声明控件的基础属性，基础属性不可以修改，也不可以调整顺序
int x1=10;#defattr(x1,int,"左上角X1坐标");
int y1 = 10;#defattr(y1,int,"左上角y1坐标");
int x2 = 110;#defattr(x2,int,"右下角X2坐标");
int y2 = 50;#defattr(y2,int,"右下角y2坐标");
int status=33554432;#defattr(status,status,"状态寄存器");
int status2 = 0x0000;
//--------开始在此定义控件的用户属性,比如以下常用属性：----------
int color=2047;#defattr(color,rgbval,"控件的颜色基色");
int bmode=0;#defattr(bmode,select,"背景色调","0:深色背景;1:浅色背景");
int r = 20;#defattr(r,int,"圆圈半径");
int cc = 16;#defattr(cc,color,"画线的颜色");
str text="";#defattr(text,str,"显示字符串");
int bc = 63;#defattr(bc,color,"背景颜色");
int debug=0;#defattr(debug,select,"是否调试显示明码","0:不显示;1:显示");
int setpwd=0;#defattr(setpwd,select,"是否是设置密码","0:0-输入密码;1:1-设置密码");
str s_key="图形密码";#defattr(s_key,str,"存储密码的key");
int ok_page=0;#defattr(ok_page,page,"密码输入正确后跳转的页面");


//int dotm = 16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
//int cc = 15;#defattr(cc,color,"显示汉字的颜色");
//int bc = 63;#defattr(bc,color,"背景颜色");
//int pic = 0;#defattr(pic,pic,"选择图片");
//--------开始定义内部属性,不加#defattr,即控件内部变量，在上位机属性列表中不出现
//比如： 
//int a=0;
int ycbz=0;	//移出热区标志  =1表示空余
void showpwd()
{	int i;
	int j;
	int x;
	int y;
	int c;
	str s;
	int xx;
	int yy;
	int z;
	int size;
	gradbasecolor(color,bmode);
	for (j=0;j<3;j++){
		for (i=0;i<3;i++){
			x=x1+i*r*4+r;
			y=y1+j*r*4+r;
			c=j*3+i;	//0~8;
			s=chr(0x30+c);
			if (strpos(text,s)>=0){
				circle(x,y,r,16);	//已经使用
				circlefill(x,y,r/2,16);
			}
			else{	//未使用
				circle(x,y,r,20);	
				circlefill(x,y,r/2,20);
			}
			if (debug==1) ds(16,x-4,y-8,s,0);
		}
	}
	//开始绘制线
	size=strlen(text);
	if (size<2) return;
	c=stoi(substr(text,0,1),1);
	j=c/3;i=c%3;
	x=x1+i*r*4+r;
	y=y1+j*r*4+r;
	for (z=1;z<size;z++){
		c=stoi(substr(text,z,1),1);
		j=c/3;i=c%3;
		xx=x1+i*r*4+r;
		yy=y1+j*r*4+r;
		pl(x,y,xx,yy,cc);
		x=xx;
		y=yy;
	}
}

void makehotarea(){
	int i;
	int j;
	int x;
	int y;
	for (j=0;j<3;j++){
		for (i=0;i<3;i++){
			x=x1+i*r*4;
			y=y1+j*r*4;
			addhotarea(x,y,x+r*2,y+r*2,j*3+i,32);
		}
	}
}
void pwdsetok(){
	//密码设置完成
}
void pwderror(){
	 #defattr(pwderror,function,"密码错误事件，可以在此输入错误处理");
}
void chkpwd(){
	if (text==bind_get(s_key))	{gopage(ok_page);}
	else{
		pwderror();
	}
}

//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create()
{	//在此书写当前页的初始化,比如根据图片的大小，重新计算x2,y2
	x2=x1+r*10;
	y2=y1+r*10;
	makehotarea();
}

//---draw():绘制背景，所有不变的东西，不随数据变化的东西都称之为背景界面
void draw()
{    //在此书写绘制背景的语句
	//automode(bc); or tranmode(n);//选择显示模式，具体讲解请参见语句说明书
}

//---show():刷新前景数据，也就是自定义属性发生变化时，界面跟着变得部分
void show()
{    //在此书写刷新前景的语句
	makelayer();
	showpwd();	//显示状态
	if (debug==1) ds(16,x1,y1,text,1);
}

//----onmouse方法，用户点击触摸屏上的热区，会调用此方法，其中：
//t:触摸模式： t=0 按下鼠标按钮，相当于触摸屏点击 ;t=1 鼠标移动 ；t=2鼠标抬起
//rn:热区编号，允许一个控件对应多个热区，多个热区靠rn变量识别，对于按钮等整个控件一个热区，可以忽视rn
void onmouse(int t,int rn)
{   //在此书写有关热区处理方法的代码
	if (t==0){
		//按下;
		text=chr(rn+0x30);
	}
	if (t==2){
		if (strlen(text)==1) {text="";return;}
		if (setpwd==1){
			bind_set(s_key,text);
			memaddkey(s_key);
			memsave();
			setpwd=0;
			pwdsetok();
		}
		else{
			chkpwd();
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


void onmove(int x,int y,int dx,int dy){
	//x,y 当前鼠标位置  dx,dy是触摸落笔位置
	int i;
	int j;
	int sx;
	int sy;
	str c;
	for (j=0;j<3;j++){
		for (i=0;i<3;i++){
			sx=x1+i*r*4;
			sy=y1+j*r*4;
			if ((x>=sx)&&(x<sx+r*2)&&(y>=sy)&&(y<sy+r*2)&&(ycbz==1)){
				ycbz=0;
				c=chr(j*3+i+0x30);			
				if (substr(text,-1,1)==c){
					//还没有移出最后这个区
					return;
				}
				if (substr(text,-2,1)==c){
					//删除一位
					text=substr(text,0,-1);
					return;
				}
				text=text+c;
				return;
			}
		}
	}
	ycbz=1;	//表示在空区
}

