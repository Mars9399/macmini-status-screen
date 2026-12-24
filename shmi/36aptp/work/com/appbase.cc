/*APP 基础属性控件，请不要随意修改

	que_set(0号寄存器)状态
	b7      =1表示进入了透传状态
	b2,1,0  0~7 个状态 	=0 启动  
						=1 已经收取http 200OK
						=2 已经收取长度
						=3 无Content-Length模式，未收取长度
						=4 无Content-Length，已收取长度
						
	1号寄存器  http数据下载长度
	2号寄存器  图标状态
	//3号寄存器 心跳状态  0.5秒一次，5分钟心跳一次，因此

*/
//-------声明控件的基础属性，基础属性不可以调整顺序
int x1=0;#defattr(x1,int,"左上角X1坐标");
int y1=0;#defattr(y1,int,"左上角y1坐标");
int x2=399;#defattr(x2,int,"右下角X2坐标");
int y2=239;#defattr(y2,int,"右下角y2坐标");
int status=3276800;#defattr(status,status,"状态寄存器");//半秒一次
int status2=0x0000;#defattr(status2,int,"状态寄存器");

//--------开始在此定义控件的用户属性----------
int cc=15;#defattr(cc,color,"显示汉字的颜色");
int bc=63;#defattr(bc,color,"背景色");
//--------开始定义内部属性
str aplist="";	//用于存放ap列表内容
int ap=0;	//ap列表的句柄
str ssid="";	//AP接入点的ssid
str pwd="";	//AP接入点的密码
str emsg="";//出错信息
str url="";	//下载url
str host="";	//域名
str path="";	//html路径
int port=90;	//端口
str pa1="";	//参数字符串1
str pa2="";	//参数字符串2
str vs="";	//状态栏图标显示
int p1=0;	//参数1
str id="";	//设备号

void ontimer()
{   //在此书写有关定期器对数据的修改代码
	vs="";
	int iconstat;
	iconstat=que_get(1,2);
	if (rtc_getstamp()<0) vs=rtc_getstr("%H:%M:%S ");
	if ((iconstat&1)>0) vs=vs+" ");
	if ((iconstat&2)>0) vs=vs+" ");
	
}

//---create():控件的初始化，可以在此书写有关默认参数的初始化
void create(){
	//在此书写当前页的初始化
	x2=399;
	id=getsn(4);	//获取设备号
	ap=strlist_creat(aplist);
	ontimer();
}

void draw(){//绘制背景

}
void abc(){
	str s;
	s=bind_get("COMID")  + "&omkey=" +bind_get("COMKEY") ;
	echo(s);
}

void onrecv(){	//串口1 str模式接收事件
	str s;
	s=urecv(0);
	if (s=="exit str mode") setrecvmode(0);
	echo(s);
}
void geturl(str url1){
	url=url1;
	host=explode_str(url,"/",2);
	path=substr(url,strlen(host)+7,strlen(url)-7-strlen(host));
}
void show(){//刷新数据
	if (vs=="") return;
	automode(bc);
	label(16,x2-120,2,x2,20,vs,cc,bc,2);
}



void onwifi(int evn,int p1){
	//wifi事件
	//1-已经获取了ap列表，列表存放在app.aplist属性中
	//2-已经获取了ap连接状态，1~5，存放在p1中
	//3-wifi 连接时，发现已经连接，需要出错提示，连接状态放在p1中
	//4-需要出错处理，错误信息在app.emsg中
	//5-msg信息，信息在app.emsg中
	//6-wifi连接成功
	//7-wifi下载成功
	//8-tcp收到api消息
	//9-tcp收到tcp服务器消息
}

void tcprecv(str s){
	//TCP 接收
	int l1;
	if (substr(s,0,5)!="+IPD,")return ;
	s=substr(s,5,strlen(s)-5);
	//+IPD,26:P:abcde2388adhajkhdka000
	//26:P:abcde2388adhajkhdka000
	l1=strpos(s,":");if (l1<0) return;
	if (substr(s,l1+1,1)=="P"){
		//设备传回
		s=substr(s,l1+3,strlen(s)-l1-3);
		pa1=s;
		onwifi(8,0);
	}
	else{
		//服务器传回:+IPD,9:S:00:OK
		s=substr(s,l1+3,strlen(s)-l1-3);
		pa1=s;
		onwifi(9,0);
	}
	
}

void workstatus(str s){
	//处理wifi的状态
	int iconstat;
	 	if (s=="STATUS:5"){
            		//未连接AP
            		p1=5;
            		iconstat=iconstat&0xfffc;
            		que_set(1,2,iconstat);
            	}
            	if (s=="STATUS:4"){
            		//断开网络连接
            		p1=4;
            		iconstat=iconstat&0xfffd;
            		iconstat=iconstat|1;
            		que_set(1,2,iconstat);
            	}
            	if (s=="STATUS:3"){
            		//已经连接TCP协议
            		p1=3;
            		iconstat=iconstat|3;
            		que_set(1,2,iconstat);
            	}
            	if (s=="STATUS:2"){
            		//已连接AP
            		p1=2;
            		iconstat=iconstat&0xfffc;
            		iconstat=iconstat|1;
            		que_set(1,2,iconstat);
            	}
            	
       
}

void que_step(){
	str s;
	str ss;
    	que_do(1,10,2){usend(1,"ATE0\r\n");}//设置关闭回显
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
       }
       else que_go(1,570);
     	que_do(1,20,0){usend(1,"AT+CWMODE=1\r\n");}//挂接外部AP
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
        }
       que_do(1,30,0){usend(1,"AT+CIPSTATUS\r\n");}//获取状态
       then{
       	s=trim(urecv(1),1);
           	workstatus(s);
            	if (s=="OK"){
            		onwifi(2,p1);
            		que_close(1);
            	}
        }
        //----100:断开连接------
        que_do(1,100,0){usend(1,"AT+CWQAP\r\n");}
        then{
        	s=trim(urecv(1),1);
        	if (s=="OK"){
        		que_close(1);
        		emsg="AP连接已断开";
        		onwifi(5,0);
        	}
        }
        //----200: 手工搜索wifi AP------
       que_do(1,200,10){
       	usend(1,"AT+CWLAP=\r\n");
       	aplist="";
       	ap=strlist_creat(aplist);
       }//搜索AP
       then{
       	s=trim(urecv(1),1);
            	//+CWLAP:(4,"Care-WIFI-2",-78,"f4:83:cd:ca:24:f9",1,-4,0)
            	if (substr(s,0,7)=="+CWLAP:"){
       		ss=explode_str(s,"\"",1);     	
       		strlist_add(ap,ss);
       	}
            	if (s=="OK"){
            		onwifi(1,0);
            		que_close(1);
            	}
       }
       else{	//超时
       	emsg="连接超时......";
       	onwifi(4,0);	//
       	que_close(1);
       }
       //---------300: wifi 连接
       que_do(1,300,2){usend(1,"AT+CIPSTATUS\r\n");}//获取状态
       then{
       	s=trim(urecv(1),1);
            	workstatus(s);
            	if (s=="OK"){
            		if (p1==5) {que_go(1,320);}
            		else {
            			que_next(1);
            		}
            	}
        }
        else que_go(1,570);
       que_do(1,310,0){
       	usend(1,"AT+CWQAP\r\n");
       }then{
       	s=trim(urecv(1),1);
       	if (s=="OK") que_next(1);
       }
       
       que_do(1,320,10){
       	usend(1,"AT+CWJAP=\""+ssid+"\",\""+pwd+"\"\r\n");
       }
       then{
       	s=trim(urecv(1),1);
       	if (s=="WIFI CONNECTED") {emsg=s;onwifi(5,0);}
       	if (s=="FAIL"){
       		emsg="连接失败";
       		onwifi(5,0);
       		que_close(1);
       	}
       	if (s=="OK") {que_next(1);}
       }
       else{
       	emsg="连接超时......";
       	onwifi(4,0);	//
       	que_close(1);
       }
       que_do(1,330,0){usend(1,"AT+CIFSR\r\n");}//获取状态
       then{
       	s=trim(urecv(1),1);
       	if (substr(s,0,12)=="+CIFSR:STAIP")
       	{	//+CIFSR:STAIP,"192.168.1.16"
       		emsg="连接成功，获取IP:"+explode_str(s,"\"",1);
       		onwifi(5,0);
       	}
       	if (s=="OK"){
       		que_close(1);
       		onwifi(6,0);
       	}
        }    
	
	//----------------500 http 下载------------------------------
	que_do(1,500,5){
		usend(1,"AT+CIPSTATUS\r\n");//获取状态
		emsg="检测连接状态...";onwifi(4,0);
	}
       then{
       	s=trim(urecv(1),1);workstatus(s);
            	if (s=="OK"){
            		if ((p1==2)||(p1==4)) {que_go(1,520);}	//状态正常
            		if (p1==3){que_next(1);}	//需要tcp
			if ((p1<2)||(p1>4)){            		
            			emsg="wifi没有连接网络，重新连接后再试";
            			onwifi(5,p1);	//wifi已经连接出错
            			que_close(1);
            		}
            	}
            	
        }else{
        	//超时的原因可能是 进入透传模式需要退出
        	que_go(1,570);
        }
	que_do(1,510,0){usend(1,"AT+CIPCLOSE\r\n");}//断开TCPIP
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
	}
	que_do(1,520,0){usend(1,"AT+CIPMODE=1\r\n");}//设置透传模式
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
	}
        
	que_do(1,530,10){
		usend(1,"AT+CIPSTART=\"TCP\",\""+host+"\",80\r\n");
		emsg="连接服务器...";onwifi(4,0);
	}//下载
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
            	if (s=="ERROR"){
            		emsg="无法连接服务器:"+url;
            		onwifi(5,0);	
            		que_close(1);
            	}
	}else{
       	emsg="无法连接服务器(超时):"+url;
            	onwifi(5,0);	
            	que_close(1);
	}
	que_do(1,540,0){usend(1,"AT+CIPSEND\r\n");}//进入协议
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
	}
	que_do(1,550,10){
		usend(1,"GET "+path+" HTTP/1.1\r\nHost:"+host+"\r\n\r\n");
		que_set(1,0,0x80);	//已经成功的进入透传模式
		p1=0;	//防止意外数据的无效处理
		emsg="开始下载...";onwifi(4,0);
	}
       then{
       	s=trim(urecv(1),1);
       	if (substr(s,0,6)==">HTTP/"){
            		if (s==">HTTP/1.1 200 OK") {
            			que_set(1,0,0x81);	//已经获取文件头成功
            			emsg="获取协议头...";onwifi(4,0);
            		}
            		else{
            			emsg="下载错误:"+s;
            			onwifi(4,0);	
            			que_close(1);
            		}
            	}
            	//Content-Length: 38
            	if (substr(s,0,15)=="Content-Length:"){
            		s=trim(substr(s,15,8),1);
            		que_set(1,0,0x82);
            		que_set(1,1,stoi(s,1));
            	}
            	if (que_get(1,0)==0x83){
            		//无Content-Length模式下的长度
            		que_set(1,0,0x84);
            		que_set(1,1,hex2dec(s));
            		que_next(1);
            	}
            	if (s==""){
            		if (que_get(1,0)==0x81){
            			//没有Content-Length语句，在0d0a之后的第一行是长度
            			que_set(1,0,0x83);//未收取长度
            		}
            		else{
            			if (que_get(1,0)==0x82){
            				que_next(1);
            			}
            		}
            	}
            	
            	p1++;
            	if (p1>20){
            		que_go(1,570);
            	}
	}else{
		//超时处理	
		emsg="下载错误:"+s;
            	onwifi(4,0);	
            	que_go(1,570);
	}
	que_do(1,560,10){
		que_set(1,0,0x80);
		urecvbin(1,que_get(1,1));
		//echo("\r\n开始接收下载内容,长度:");echo(que_get(1,1));echo("\r\n");
		emsg="开始接收下载内容";onwifi(4,0);
	}then{
		pa1=trim(urecv(1),1);
		onwifi(7,0);
		que_next(1);
	}else{
		que_next(1); //???????!!!!!!!!!!
	}
	que_do(1,570,1){
		usend(1,"+++");
		emsg="接收完成...";onwifi(4,0);
		}//退出协议
       then{
	}
	else{
		que_next(1);
		que_set(1,0,0);
		emsg="接收完成，关闭链接...";onwifi(4,0);
	}
	que_do(1,580,3){usend(1,"AT+CIPCLOSE\r\n");}//关闭链接
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_close(1);}
	}
	else{
		que_close(1);
	}
	
	//----------------600 tcp 长连接------------------------------
	que_do(1,600,5){
		usend(1,"AT+CIPSTATUS\r\n");//获取状态
		emsg="检测连接状态...";onwifi(4,0);
	}
       then{
       	s=trim(urecv(1),1);
       	workstatus(s);
            	if (s=="OK"){
            		if ((p1==2)||(p1==4)) {que_go(1,620);}	//状态正常
            		if (p1==3){que_next(1);}	//需要tcp
			if ((p1<2)||(p1>4)){            		
            			emsg="wifi没有连接网络，重新连接后再试";
            			onwifi(5,p1);	//wifi已经连接出错
            			que_close(1);
            		}
            	}
            	
        }else{
        	//超时的原因可能是 进入透传模式需要退出
        	que_go(1,660);
        }
	que_do(1,610,0){usend(1,"AT+CIPCLOSE\r\n");}//断开TCPIP
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
            	if (s=="ERROR") {que_next(1);}
	}
	que_do(1,620,10){
		usend(1,"AT+CIPSTART=\"TCP\",\""+host+"\","+port+"\r\n");
		emsg="连接服务器...";onwifi(4,0);
	}//下载
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {
            		workstatus("STATUS:3");
            		que_next(1);
            	}
            	if (s=="ERROR"){
            		emsg="无法连接服务器:"+url;
            		onwifi(5,0);	
            		workstatus("STATUS:4");
            		//que_close(1);
            		que_go(1,660);
            	}
	}else{
       	emsg="无法连接服务器(超时):"+url;
            	onwifi(5,0);	
            	//que_close(1);
            	que_go(1,660);
	}
	que_do(1,625,0){usend(1,"AT+CIPMODE=0\r\n");}//设置透传模式
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
	}
        
	que_do(1,630,0){
		usend(1,"AT+CIPSEND=23\r\n");
		usend(1,"#>LG:"+id+"\r\n");
		}//进入协议
       then{
       	s=trim(urecv(1),1);
       	if (s=="S:00:OK"){que_next(1);};
            	if (s=="SEND OK") {que_next(1);}
            	if (substr(s,0,5)=="+IPD,"){
            		tcprecv(s);
            	}
	}
	que_do(1,640,200){}
	then{
		s=trim(urecv(1),1);
       	if (substr(s,0,5)=="+IPD,"){
            		tcprecv(s);
            	}
	}
	else{
		que_next(1);
	}
	que_do(1,650,10){
		usend(1,"AT+CIPSEND=7\r\n");
		usend(1,"#>AT:\r\n");
	}
	then{
		s=trim(urecv(1),1);
		if (s=="S:00:OK"){que_go(1,640);};
		if (s=="SEND OK") {que_go(1,640);};
		if (substr(s,0,5)=="+IPD,"){
            		tcprecv(s);
            	}
       }else{
       	//表示已经断线，需要重连
       	que_go(1,660);
       }
       que_do(1,660,5){}
       then{
       	s=trim(urecv(1),1);
       	if (substr(s,0,5)=="+IPD,"){
            		tcprecv(s);
            	}
       }
       else{
       	que_go(1,600);
       }
       
	
	//---------700  TCP 连接断开--------------
	que_do(1,700,0){usend(1,"AT+CIPCLOSE\r\n");}//断开TCPIP
       then{
       	s=trim(urecv(1),1);
            	if (s=="OK") {que_next(1);}
	}
	que_do(1,710,0){
		usend(1,"AT+CIPSTATUS\r\n");//获取状态
		emsg="检测连接状态...";onwifi(4,0);
	}
       then{
       	s=trim(urecv(1),1);
       	workstatus(s);
            	if (s=="OK"){
            		que_close(1);
            	}
            	
        }
        //----end----
 }

