//go:build darwin && cgo

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include "_cgo_export.h"

// 岛的窗口（Mac）。网页那一层一直是 640×700，窗口只开岛现在占的那一小块，把网页挪到对得上的位置：旁边照样点得到后面的程序。

static NSPanel *panel;
static WKWebView *web;
static NSRect want;            // 岛现在占着的那一块（左、上、宽、高，照网页算）
static NSSize full;
static NSEvent *pressed;       // 最近一下按住、拖着的鼠标：拖文件出去要用
static int pagePort;
static NSString *dropBox;

static NSString *text(const char *s) { return s ? [NSString stringWithUTF8String:s] ?: @"" : @""; }
static void later(dispatch_block_t f) { dispatch_async(dispatch_get_main_queue(), f); }

// 主屏幕（有菜单栏的那块）正中、菜单栏下面。有刘海的，菜单栏藏起来时也不钻到刘海后面
static void settle(void) {
  NSScreen *s = NSScreen.screens.firstObject;
  if (!s || want.size.width < 1) return;
  NSRect f = s.frame, v = s.visibleFrame;
  CGFloat top = NSMaxY(v);
  if (s.safeAreaInsets.top > 0) top = MIN(top, NSMaxY(f) - s.safeAreaInsets.top);
  top += 1;      // 系统在菜单栏下面多留了一条线，贴上去
  CGFloat high = MIN(full.height, top - NSMinY(v));
  web.frame = NSMakeRect(-want.origin.x, -want.origin.y, full.width, high);
  [panel setFrame:NSMakeRect(round(NSMidX(f) - full.width / 2 + want.origin.x), top - want.origin.y - want.size.height, want.size.width, want.size.height) display:YES];
}

// 别的程序把主屏幕整个占满了（全屏、游戏、放幻灯片）就躲起来，跟 Windows 上一样。
// 正用着的是全屏程序，系统会说（currentSystemPresentationOptions）；人在副屏上、主屏放着片子的，看菜单栏在不在。
// 菜单栏平时就设成自动隐藏的人，把窗口铺满也是这个样子：只听系统说的，不猜
static void look(void) {
  static BOOL away;
  CGRect all = CGDisplayBounds(CGMainDisplayID());
  BOOL bar = NO, full = NO;
  int me = getpid();
  NSArray *list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
  for (NSDictionary *w in list) {
    CGRect r;
    if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(__bridge id)kCGWindowBounds], &r) || [w[(__bridge id)kCGWindowOwnerPID] intValue] == me) continue;
    int layer = [w[(__bridge id)kCGWindowLayer] intValue];
    if (layer == CGWindowLevelForKey(kCGMainMenuWindowLevelKey) && r.origin.y <= all.origin.y && r.size.height < 60 && CGRectIntersectsRect(r, all)) bar = YES;
    if (layer == 0 && CGRectGetMinX(r) <= CGRectGetMinX(all) && CGRectGetMaxX(r) >= CGRectGetMaxX(all) && CGRectGetMaxY(r) >= CGRectGetMaxY(all) && r.origin.y < all.origin.y + 60) full = YES;
  }
  BOOL said = NSApp.currentSystemPresentationOptions & (NSApplicationPresentationFullScreen | NSApplicationPresentationHideMenuBar) ? YES : NO;
  BOOL hides = [[NSUserDefaults.standardUserDefaults persistentDomainForName:NSGlobalDomain][@"_HIHideMenuBar"] boolValue];
  if ((full && (said || (!bar && !hides))) == away) return;
  away = !away;
  if (away) [panel orderOut:nil]; else { settle(); [panel orderFrontRegardless]; }
  isleEval(away ? "window.yowo&&yowo.away(true)" : "window.yowo&&yowo.away(false)", 0);
}

@interface Isle : NSPanel
@end
@implementation Isle
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
// 点到就拿键盘：程序没被激活，系统不会自己给（2027-01-02 在借来的 Mac 上试出来的）
- (void)sendEvent:(NSEvent *)e {
  if (e.type == NSEventTypeLeftMouseDown && !self.isKeyWindow) [self makeKeyWindow];
  [super sendEvent:e];
}
// 头一回拿到键盘时，网页早就是「要接字的那个」了，不会再被告诉一次，字就进不去：让开再回来
- (void)becomeKeyWindow {
  [super becomeKeyWindow];
  later(^{ [self makeFirstResponder:nil]; [self makeFirstResponder:web]; });
}
- (NSRect)constrainFrameRect:(NSRect)r toScreen:(NSScreen *)s { return r; }
// 没有菜单，拷贝粘贴这几个键要自己接
- (BOOL)performKeyEquivalent:(NSEvent *)e {
  NSEventModifierFlags f = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift);
  NSString *k = e.charactersIgnoringModifiers.lowercaseString;
  SEL s = NULL;
  if (f == NSEventModifierFlagCommand) s = [k isEqual:@"c"] ? @selector(copy:) : [k isEqual:@"v"] ? @selector(paste:) : [k isEqual:@"x"] ? @selector(cut:) : [k isEqual:@"a"] ? @selector(selectAll:) : [k isEqual:@"z"] ? NSSelectorFromString(@"undo:") : NULL;
  if (f == (NSEventModifierFlagCommand | NSEventModifierFlagShift) && [k isEqual:@"z"]) s = NSSelectorFromString(@"redo:");
  return (s && [self.firstResponder tryToPerform:s with:self]) || [super performKeyEquivalent:e];
}
@end

@interface Clip : NSView
@end
@implementation Clip
- (BOOL)isFlipped { return YES; }
@end

@class Ear;
static Ear *ear;
@interface Web : WKWebView
@end
@implementation Web
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
// 拖东西进来：全在这里接（网页只看得到名字；这一页没激活时，它连拖进来了都不知道），再告诉网页张开、收下
- (NSDragOperation)over:(id<NSDraggingInfo>)info {
  static CFAbsoluteTime said;
  if (info.draggingSource == ear || ![info.draggingPasteboard canReadObjectForClasses:@[NSURL.class, NSFilePromiseReceiver.class, NSString.class] options:nil]) return NSDragOperationNone;
  if (CFAbsoluteTimeGetCurrent() - said > .2) { said = CFAbsoluteTimeGetCurrent(); isleEval("window.yowo&&yowo.over()", 0); }
  return NSDragOperationCopy;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return [self over:info]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info { return [self over:info]; }
- (void)draggingExited:(id<NSDraggingInfo>)info { isleEval("window.yowo&&yowo.out()", 0); }
- (void)draggingEnded:(id<NSDraggingInfo>)info { isleEval("window.yowo&&yowo.out()", 0); }      // 没放在这儿、按 Esc 取消了
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)info { return YES; }
- (void)concludeDragOperation:(id<NSDraggingInfo>)info {}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
  [self.window makeKeyWindow];      // 放下就接着打字
  NSPasteboard *b = info.draggingPasteboard;
  NSArray<NSURL *> *urls = [b readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
  NSMutableArray *paths = [NSMutableArray array];
  for (NSURL *u in urls) if (u.filePathURL.path) [paths addObject:u.filePathURL.path];
  if (paths.count) {
    isleGiven((char *)[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:paths options:0 error:nil] encoding:NSUTF8StringEncoding].UTF8String, 0);
    return YES;
  }
  // 照片、邮件附件、浏览器里的图：对方答应放手以后再写出来的文件
  NSArray<NSFilePromiseReceiver *> *all = [b readObjectsForClasses:@[NSFilePromiseReceiver.class] options:nil];
  if (!all.count) {      // 网址、一段文字
    NSString *s = [b stringForType:NSPasteboardTypeURL] ?: [b stringForType:NSPasteboardTypeString];
    if (!s.length) return NO;
    NSData *d = [NSJSONSerialization dataWithJSONObject:@[s] options:0 error:nil];
    isleEval([NSString stringWithFormat:@"yowo.said(...%@)", [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]].UTF8String, 0);
    return YES;
  }
  isleEval([NSString stringWithFormat:@"yowo.coming(%d)", (int)all.count].UTF8String, 0);      // 先摆开来等着：没写完发不出去
  NSURL *dir = [NSURL fileURLWithPath:[dropBox stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
  [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
  static NSOperationQueue *line;
  if (!line) line = [NSOperationQueue new];
  for (NSFilePromiseReceiver *r in all)
    [r receivePromisedFilesAtDestination:dir options:@{} operationQueue:line reader:^(NSURL *u, NSError *e) {
      NSData *d = e || !u.path ? nil : [NSJSONSerialization dataWithJSONObject:@[u.path] options:0 error:nil];
      isleGiven(d ? (char *)[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding].UTF8String : "[]", d ? 0 : 1);
    }];
  return YES;
}
@end

@interface Ear : NSObject <WKScriptMessageHandler, WKNavigationDelegate, NSDraggingSource>
@end
@implementation Ear
// 岛自己那一页说的才听
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m {
  WKSecurityOrigin *o = m.frameInfo.securityOrigin;
  if (m.frameInfo.isMainFrame && [m.webView.URL.path isEqual:@"/isle"] && [o.host isEqual:@"127.0.0.1"] && o.port == pagePort && [m.body isKindOfClass:NSString.class]) isleHeard((char *)[m.body UTF8String]);
}
- (void)webView:(WKWebView *)w decidePolicyForNavigationAction:(WKNavigationAction *)a decisionHandler:(void (^)(WKNavigationActionPolicy))go {
  NSURL *u = a.request.URL;
  go([u.host isEqual:@"127.0.0.1"] && u.port.intValue == pagePort && [u.path isEqual:@"/isle"] ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)w { exit(4); }      // 网页那头倒了：整个重来
// 拖出去：只许拷贝，留在后台的那份不会被挪走；也不许拖回岛上
- (NSDragOperation)draggingSession:(NSDraggingSession *)s sourceOperationMaskForDraggingContext:(NSDraggingContext)c { return c == NSDraggingContextOutsideApplication ? NSDragOperationCopy : NSDragOperationNone; }
- (BOOL)ignoreModifierKeysForDraggingSession:(NSDraggingSession *)s { return YES; }
- (void)draggingSession:(NSDraggingSession *)s endedAtPoint:(NSPoint)p operation:(NSDragOperation)o { isleDragged(o != NSDragOperationNone); }
@end


void isleFrame(int l, int t, int w, int h) { later(^{ want = NSMakeRect(l, t, w, h); settle(); }); }

// 收起来了：打字的地方还给刚才用着的程序。它没被切走过，把面板拿开再放回来，系统自己就还给它了
void isleCalm(void) {
  later(^{
    if (!panel.isKeyWindow || !panel.isVisible) return;
    [panel orderOut:nil];
    [panel orderFrontRegardless];
  });
}

void isleDrag(const char *s) { @autoreleasepool {
  NSArray<NSString *> *paths = [NSJSONSerialization JSONObjectWithData:[text(s) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
  later(^{
    if (![paths isKindOfClass:NSArray.class] || !paths.count || !(NSEvent.pressedMouseButtons & 1) || !pressed) { isleDragged(0); return; }
    NSPoint p = [web convertPoint:pressed.locationInWindow fromView:nil];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *one in paths) {
      NSDraggingItem *i = [[NSDraggingItem alloc] initWithPasteboardWriter:[NSURL fileURLWithPath:one]];
      CGFloat n = 6 * MIN(items.count, 4);
      [i setDraggingFrame:NSMakeRect(p.x - 24 + n, p.y - 24 + n, 48, 48) contents:[NSWorkspace.sharedWorkspace iconForFile:one]];
      [items addObject:i];
    }
    [web beginDraggingSessionWithItems:items event:pressed source:ear];
  });
} }

void isleOpen(const char *s, int plain) { @autoreleasepool {
  NSURL *u = [NSURL fileURLWithPath:text(s)];
  later(^{ if (!plain || ![NSWorkspace.sharedWorkspace openURL:u]) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[u]]; });
} }

void isleEval(const char *s, int back) { @autoreleasepool {
  NSString *js = text(s);
  later(^{
    if (back && [js isEqual:@"?窗口"]) { isleSaid((char *)[NSString stringWithFormat:@"[\"key %d active %d first %@ 网页可见 %d\",null]", panel.isKeyWindow, NSApp.isActive, panel.firstResponder.className, panel.occlusionState & NSWindowOcclusionStateVisible ? 1 : 0].UTF8String); return; }      // 试验时看窗口这头
    [web evaluateJavaScript:js completionHandler:!back ? nil : ^(id r, NSError *e) {
      NSData *d = [NSJSONSerialization dataWithJSONObject:@[r ?: NSNull.null, e.userInfo[@"WKJavaScriptExceptionMessage"] ?: e.localizedDescription ?: NSNull.null] options:0 error:nil];
      isleSaid((char *)[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding].UTF8String);
    }];
  });
} }

void isleQuit(void) { later(^{ exit(0); }); }

void isleRun(const char *page, int port, const char *drops, int w, int h, int test) {
  @autoreleasepool {
    pagePort = port;
    full = NSMakeSize(w, h);
    dropBox = text(drops);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];      // 不进程序坞
    static id awake;      // 系统会让后台的程序打盹，要点头的就出来晚了
    awake = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep reason:@"Yowo"];

    ear = [Ear new];
    WKWebViewConfiguration *c = [WKWebViewConfiguration new];
    [c.userContentController addScriptMessageHandler:ear name:@"yowo"];
    web = [[Web alloc] initWithFrame:NSMakeRect(0, 0, w, h) configuration:c];
    web.navigationDelegate = ear;
    [web setValue:@NO forKey:@"drawsBackground"];
    web.underPageBackgroundColor = NSColor.clearColor;
    if (test) if (@available(macOS 13.3, *)) web.inspectable = YES;

    panel = [[Isle alloc] initWithContentRect:NSMakeRect(0, 0, 120, 14) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    panel.title = @"Yowo";
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = NO;      // 影子在网页里画
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    panel.level = NSStatusWindowLevel;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle;      // 每个桌面都在；别的程序全屏（游戏、看片、放幻灯片）时不跟过去
    Clip *box = [[Clip alloc] initWithFrame:panel.contentView.bounds];
    box.wantsLayer = YES;
    box.layer.masksToBounds = YES;
    panel.contentView = box;
    [box addSubview:web];
    [web registerForDraggedTypes:[@[NSPasteboardTypeFileURL, NSPasteboardTypeURL, NSPasteboardTypeString] arrayByAddingObjectsFromArray:NSFilePromiseReceiver.readableDraggedTypes]];
    want = NSMakeRect(w / 2 - 60, 0, 120, 14);
    settle();
    [panel orderFrontRegardless];
    [panel makeFirstResponder:web];

    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged handler:^NSEvent *(NSEvent *e) { if (e.window == panel) pressed = e; return e; }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { settle(); }];      // 换了屏幕、分辨率
    for (NSNotificationName n in @[NSWorkspaceDidWakeNotification, NSWorkspaceActiveSpaceDidChangeNotification])      // 睡醒、换了桌面：菜单栏可能藏起来、放出来过
      [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *x) { settle(); look(); }];
    [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) { look(); }];
    [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:text(page)]]];
    [NSApp run];
  }
}
