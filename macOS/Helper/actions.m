#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
id attr(id a,NSString*k){CFTypeRef b=NULL;if(a)AXUIElementCopyAttributeValue((__bridge AXUIElementRef)a,(__bridge CFStringRef)k,&b);return CFBridgingRelease(b);}
#import <Carbon/Carbon.h>
#import <unistd.h>
static pid_t pid;
static id app;
BOOL front(void){return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==pid;}
id findItem(id a, NSArray*names,int depth){
 if(!a||depth>35)return nil;
 NSString*r=attr(a,@"AXRole");
 if([r isEqual:@"AXButton"]||[r isEqual:@"AXPopUpButton"]){
 for(NSString*k in @[@"AXTitle",@"AXDescription",@"AXHelp",@"AXLabel"]){
 id v=attr(a,k);if(![v isKindOfClass:NSString.class])continue;
 for(NSString*s in names)if([v isEqual:s]||([s isEqual:@"打开聊天和旁聊"]&&[v containsString:s]))return a;
 }}
 if([r isEqual:@"AXStaticText"]||[r isEqual:@"AXTextArea"])return nil;
 for(id c in attr(a,@"AXChildren")){id x=findItem(c,names,depth+1);if(x)return x;}return nil;
}
BOOL clickName(NSArray*names){
 id a=findItem(attr(app,@"AXFocusedWindow"),names,0);
 return a&&front()&&AXUIElementPerformAction((__bridge AXUIElementRef)a,kAXPressAction)==0;
}
void key(int k,int flags){
 if(!front())return;
 for(int j=0;j<2;j++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,k,!j);CGEventSetFlags(e,flags);CGEventPost(kCGHIDEventTap,e);CFRelease(e);}
}
int run(int n){
 NSRunningApplication*a=NSWorkspace.sharedWorkspace.frontmostApplication;
 NSString*path=a.bundleURL.path;
 BOOL muse=[path isEqual:@"/Applications/Muse.app"];
 if(!muse&&![@[@"/Applications/ChatGPT.app",@"/Applications/Doubao.app",@"/Applications/WorkBuddy.app",@"/Applications/Codex.app"] containsObject:path])return 2;
 if(!AXIsProcessTrusted())return 1;
 pid=a.processIdentifier;app=CFBridgingRelease(AXUIElementCreateApplication(pid));
 if(n==1){
 id x=attr(app,@"AXFocusedUIElement");
 if(![@[@"AXTextField",@"AXTextArea",@"AXComboBox"] containsObject:attr(x,@"AXRole")?:@""])return 3;
 key(0,kCGEventFlagMaskCommand);usleep(120000);
 if(![x isEqual:attr(app,@"AXFocusedUIElement")])return 4;
 NSString*sel=attr(x,@"AXSelectedText");
 if(!sel.length)return 5;
 key(51,0);return 0;
 }
 if(n==2){
 if(!clickName(@[@"停止",@"停止生成",@"停止回复",@"停止响应",@"停止任务",@"停止回答",@"停止生成回复",@"停止当前任务",@"停止运行",@"Stop",@"Stop generating",@"Stop response"]))key(53,0);
 return 0;}
 if(!muse){key(45,kCGEventFlagMaskCommand);return 0;}
 if(clickName(@[@"新旁聊",@"新建旁聊"]))return 0;
 if(clickName(@[@"返回主要聊天",@"返回主聊天"]))usleep(400000);
 if(!clickName(@[@"打开聊天和旁聊",@"聊天和旁聊"]))return 6;
 for(int i=0;i<6;i++){usleep(160000);if(clickName(@[@"新旁聊",@"新建旁聊"]))return 0;}
 return 7;
}
static OSStatus handle(EventHandlerCallRef r,EventRef e,void*x){
 EventHotKeyID h={0};GetEventParameter(e,kEventParamDirectObject,typeEventHotKeyID,NULL,sizeof(h),NULL,&h);
 usleep(90000);int code=run(h.id);fprintf(stderr,"action=%u status=%d\n",(unsigned)h.id,code);fflush(stderr);return noErr;}
int main(){@autoreleasepool{
 NSApplication*a=[NSApplication sharedApplication];[a setActivationPolicy:NSApplicationActivationPolicyAccessory];
 EventTypeSpec t={kEventClassKeyboard,kEventHotKeyPressed};InstallApplicationEventHandler(handle,1,&t,NULL,NULL);
 int keys[]={kVK_ANSI_D,kVK_ANSI_S,kVK_ANSI_N};
 EventHotKeyRef refs[3];
 for(int i=0;i<3;i++)if(RegisterEventHotKey(keys[i],cmdKey|controlKey|optionKey,(EventHotKeyID){'VbAx',i+1},GetApplicationEventTarget(),0,refs+i))return 10+i;
 fprintf(stderr,"ready AX=%d\n",AXIsProcessTrusted());fflush(stderr);[a run];}}
