int x1=0;#defattr(x1,int,"左上角X1坐标");
int y1=0;#defattr(y1,int,"左上角y1坐标");
int x2=0;#defattr(x2,int,"右下角X2坐标");
int y2=0;#defattr(y2,int,"右下角y2坐标");
int status=0x80;#defattr(status,status,"状态寄存器");
int status2=0x00;#defattr(status2,status2,"状态寄存器");
int year=2018;#defattr(year,int,"年");
int mon=1;#defattr(mon,int,"月");
int dotm = 16;#defattr(dotm,select,"显示汉字的点阵大小","16:16点阵;24:24点阵;32:32点阵;48:48点阵;64:64点阵");
int cew=30;	#defattr(cew,int,"每格宽度");
int ceh=24;	#defattr(ceh,int,"每格高度");
int fntc=1;	#defattr(fntc,color,"字体颜色");
int cec=2;	#defattr(cec,color,"格子颜色");
int bc=63;	#defattr(bc,color,"背景色");
int dayc=2;	#defattr(dayc,color,"当前日颜色");
int day=1;#defattr(day,int,"当前日");

void create(){
	x2=x1+cew*7;
	y2=y1+ceh*7;
}

void draw(){//绘制背景
	int i;
	int j; 
	automode(bc);
	sxy(x1,y1);
	for (i=0;i<=7;i++)
	{	pl(0,i*ceh,x2-x1,i*ceh,cec);
	}
	for (i=0;i<=7;i++)
	{	pl(i*cew,0,i*cew,y2-y1,cec);
	}
	sbc(bc);
	ds(dotm,3,1,"Mon",fntc);
	ds(dotm,cew+3,1,"Tue",fntc);
	ds(dotm,cew*2+3,1,"Wed",fntc);
	ds(dotm,cew*3+3,1,"Thu",fntc);
	ds(dotm,cew*4+3,1,"Fri",fntc);
	ds(dotm,cew*5+3,1,"Sat",fntc);
	ds(dotm,cew*6+3,1,"Sun",fntc); 
	sxy(0,0);
}

void show(){	//刷新数据
	int ea;
	int eb;
	int ec;
	int ed;
	int ee;
	int x;
	int y;
	str md="303232332323";
	automode(bc);
	sxy(x1,y1);
	ea=mon;
	eb=year;
	day=99;
	if ((rtc_getval(0)==year)&(rtc_getval(1)==mon)){
		day=rtc_getval(2);
	}
	if(ea<3) {ea=ea+12;eb--;};
	ec=(2*ea+3*(ea+1)/5+eb+eb/4-14)%7;
	if((mon==2) & (year%4==0)) {ee=29;} 
	else {
		ee=idxof(md,mon-1)-20;//-48+28;		
	};
	sbc(bc);	
	for(eb=0;eb<=5;eb++){
		for(ea=0;ea<7;ea++){
			ed=eb*7+ea+1;
			x=cew*ea+1;
			y=eb*ceh+ceh+1;
			if(ed<=ec){
				label(dotm,x,y,x+cew-2,y+ceh-2," ",fntc,bc,1);	
			}
			else{
				ed=ed-ec;
				if(ed<=ee){
					if(ed==day)
					{	
						label(dotm,x,y,x+cew-2,y+ceh-2,itos(ed,1,0),dayc,bc,1);	
					}
					else
					{	
						label(dotm,x,y,x+cew-2,y+ceh-2,itos(ed,1,0),fntc,bc,1);	
					};
				}
				else{
					label(dotm,x,y,x+cew-2,y+ceh-2," ",fntc,bc,1);	
				};
			};

		};
	};
	sxy(0,0);	
}

