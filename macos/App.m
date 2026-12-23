#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <curl/curl.h>
#import <sys/stat.h>
#import "Monitor.h"

@interface FlowApp:NSObject <NSApplicationDelegate,NSWindowDelegate,WKScriptMessageHandlerWithReply,WKNavigationDelegate>
@end
@implementation FlowApp{
    NSWindow *_window;
    WKWebView *_web;
    Monitor *_monitor;
    NSStatusItem *_status;
    NSMenuItem *_pause,*_stats;
    NSTimer *_timer;
    id _activity;
}
-(void)show:(id)sender{
    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}
-(void)pause:(id)sender{
    [_monitor handle:@"pause" body:@{}];
    [self updateStatus];
    [_web evaluateJavaScript:@"api()" completionHandler:nil];
}
-(void)openFolder:(id)sender{
    if([[NSFileManager defaultManager] createDirectoryAtPath:_monitor.folder withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil])
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:_monitor.folder isDirectory:YES]];
    else NSBeep();
}
-(void)updateStatus{
    NSString *state=_monitor.paused?@"已暂停":_monitor.connected?@"监测中":@"等待连接";
    _stats.title=[NSString stringWithFormat:@"%@  ·  代理 %.2f MB",state,_monitor.proxyTotal/1000000.];
    _pause.title=_monitor.paused?@"继续监测":@"暂停监测";
    _status.button.toolTip=[@"FlowLens · " stringByAppendingString:_stats.title];
}
-(NSMenuItem *)insert:(NSMenu *)menu title:(NSString *)title action:(SEL)sel key:(NSString *)key{
    NSMenuItem *item=[menu addItemWithTitle:title action:sel keyEquivalent:key];
    if([self respondsToSelector:sel])item.target=self;
    return item;
}
-(void)createMenus{
    NSMenu *bar=[NSMenu new];NSApp.mainMenu=bar;
    NSMenu *main=[[NSMenu alloc]initWithTitle:@"FlowLens"];
    [bar addItem:[NSMenuItem new]];
    bar.itemArray.lastObject.submenu=main;
    [self insert:main title:@"关于 FlowLens" action:@selector(orderFrontStandardAboutPanel:) key:@""];
    [self insert:main title:@"显示主窗口" action:@selector(show:) key:@"1"];
    [self insert:main title:@"打开报告目录" action:@selector(openFolder:) key:@"r"];
    [main addItem:NSMenuItem.separatorItem];
    [self insert:main title:@"隐藏 FlowLens" action:@selector(hide:) key:@"h"];
    [self insert:main title:@"退出 FlowLens" action:@selector(terminate:) key:@"q"];
    NSMenu *edit=[[NSMenu alloc]initWithTitle:@"编辑"];
    [bar addItem:[NSMenuItem new]];bar.itemArray.lastObject.submenu=edit;
    [self insert:edit title:@"撤销" action:@selector(undo:) key:@"z"];
    [self insert:edit title:@"剪切" action:@selector(cut:) key:@"x"];
    [self insert:edit title:@"复制" action:@selector(copy:) key:@"c"];
    [self insert:edit title:@"粘贴" action:@selector(paste:) key:@"v"];
    [self insert:edit title:@"全选" action:@selector(selectAll:) key:@"a"];
    NSMenu *windows=[[NSMenu alloc]initWithTitle:@"窗口"];
    [bar addItem:[NSMenuItem new]];bar.itemArray.lastObject.submenu=windows;
    [self insert:windows title:@"最小化" action:@selector(performMiniaturize:) key:@"m"];
    [self insert:windows title:@"关闭" action:@selector(performClose:) key:@"w"];
    NSApp.windowsMenu=windows;
    _status=[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _status.button.image=[NSImage imageWithSystemSymbolName:@"waveform.path.ecg" accessibilityDescription:@"FlowLens"];
    NSMenu *tray=[NSMenu new];_status.menu=tray;
    _stats=[tray addItemWithTitle:@"FlowLens" action:nil keyEquivalent:@""];
    [tray addItem:NSMenuItem.separatorItem];
    [self insert:tray title:@"显示 FlowLens" action:@selector(show:) key:@""];
    _pause=[self insert:tray title:@"暂停监测" action:@selector(pause:) key:@""];
    [self insert:tray title:@"打开报告目录" action:@selector(openFolder:) key:@""];
    [tray addItem:NSMenuItem.separatorItem];
    [self insert:tray title:@"退出 FlowLens" action:@selector(terminate:) key:@"q"];
    [self updateStatus];
}
-(void)applicationDidFinishLaunching:(NSNotification *)note{
    _monitor=[Monitor new];
    [self createMenus];
    NSRect visible=NSScreen.mainScreen.visibleFrame;
    NSRect frame=NSMakeRect(0,0,MIN(1260,visible.size.width-46),MIN(860,visible.size.height-75));
    _window=[[NSWindow alloc]initWithContentRect:frame styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    _window.title=@"FlowLens";_window.minSize=NSMakeSize(780,540);_window.releasedWhenClosed=NO;
    _window.delegate=self;[_window center];
#ifndef FLOW_TEST
    [_window setFrameAutosaveName:@"FlowLensDashboard"];
#endif
    WKWebViewConfiguration *config=[WKWebViewConfiguration new];
    config.websiteDataStore=[WKWebsiteDataStore nonPersistentDataStore];
    [config.userContentController addScriptMessageHandlerWithReply:self contentWorld:WKContentWorld.pageWorld name:@"lens"];
    _web=[[WKWebView alloc]initWithFrame:_window.contentView.bounds configuration:config];
    _web.navigationDelegate=self;
    _web.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    _window.contentView=_web;
    NSString *html=[NSString stringWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"index" withExtension:@"html"] encoding:NSUTF8StringEncoding error:nil];
    [_web loadHTMLString:html baseURL:nil];
    [self show:nil];
    _activity=[NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep reason:@"统计本机 Clash 流量"];
#ifdef FLOW_TEST
    if (NSProcessInfo.processInfo.environment[@"FLOW_DEMO"]) {[self demoChecks];return;}
#endif
    _timer=[NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer){
        [self->_monitor tick];[self updateStatus];
    }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    [_monitor tick];
#ifdef FLOW_TEST
    [self runChecks];
#endif
}
-(BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible{
    [self show:nil];return YES;
}
-(BOOL)windowShouldClose:(NSWindow *)sender{
    if(_monitor.stay){[sender orderOut:nil];return NO;}
    return YES;
}
-(BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app{return YES;}
-(void)applicationWillTerminate:(NSNotification *)note{
    [_timer invalidate];[_monitor flush];
    if(_activity)[NSProcessInfo.processInfo endActivity:_activity];
}
-(void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)a decisionHandler:(void (^)(WKNavigationActionPolicy))reply{
    reply([a.request.URL.absoluteString isEqual:@"about:blank"]?WKNavigationActionPolicyAllow:WKNavigationActionPolicyCancel);
}
-(void)webViewWebContentProcessDidTerminate:(WKWebView *)view{
    [view loadHTMLString:[NSString stringWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"index" withExtension:@"html"] encoding:NSUTF8StringEncoding error:nil] baseURL:nil];
}
-(void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message replyHandler:(void (^)(id,NSString *))reply{
    if(!message.frameInfo.isMainFrame||message.webView!=_web||![message.body isKindOfClass:NSDictionary.class]){reply(nil,@"无效请求");return;}
    NSString *action=message.body[@"action"];
    if([action isEqual:@"export"]){
        NSString *csv=message.body[@"csv"];
        if(![csv isKindOfClass:NSString.class]||![csv hasPrefix:@"\uFEFF域名,进程,出口,规则,"]){reply(nil,@"导出内容无效");return;}
#ifdef FLOW_TEST
        if(NSProcessInfo.processInfo.environment[@"FLOW_DEMO"]){
            BOOL ok=[csv writeToFile:@"demo.csv" atomically:YES encoding:NSUTF8StringEncoding error:nil];
            NSLog(@"CSV length %lu saved %d",(unsigned long)csv.length,ok);
            reply(@(ok),nil);return;
        }
#endif
        NSSavePanel *panel=NSSavePanel.savePanel;panel.nameFieldStringValue=@"FlowLens.csv";panel.canCreateDirectories=YES;
        [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response){
            if(response!=NSModalResponseOK){reply(@NO,nil);return;}
            BOOL ok=[csv writeToURL:panel.URL atomically:YES encoding:NSUTF8StringEncoding error:nil];
            reply(@(ok),ok?nil:@"CSV 保存失败");
        }];
        return;
    }
    if([action isEqual:@"folder"]){[self openFolder:nil];reply(@YES,nil);return;}
#ifdef FLOW_TEST
    if(NSProcessInfo.processInfo.environment[@"FLOW_DEMO"]){
        static NSDictionary *demo;
        if(!demo)demo=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@"demo.json"] options:0 error:nil];
        reply(demo,nil);return;
    }
#endif
    NSDictionary *v=[_monitor handle:action body:message.body[@"body"]];reply(v,nil);
    if(![action isEqual:@"state"]){[self updateStatus];[_monitor tick];}
}
#ifdef FLOW_TEST
#include "UITest.inc"
#endif
@end
int main(int argc,const char **argv){
    @autoreleasepool{
        umask(0077);curl_global_init(CURL_GLOBAL_DEFAULT);
        NSApplication *app=NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        FlowApp *delegate=[FlowApp new];app.delegate=delegate;
        [app run];
    }return 0;
}
