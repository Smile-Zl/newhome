// 试 Mac 上的岛用：一个小窗口，按住拖走就是一份真文件，跟从访达里拖一样。用法：拖源 文件 左 下
// 文件写「答应」：跟照片、邮件附件一样，放手以后才把文件写出来。拖源 输入法 编号：换成那个输入法
// 拖源 底：给桌面垫一块颜色（借来的机器桌面是纯黑的，看不清岛的边）
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>
@interface Box : NSView <NSDraggingSource, NSFilePromiseProviderDelegate> @property NSURL *file; @end
@implementation Box
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)drawRect:(NSRect)r { [NSColor.systemTealColor set]; NSRectFill(self.bounds); }
- (void)mouseDragged:(NSEvent *)e {
  NSDraggingItem *i = [[NSDraggingItem alloc] initWithPasteboardWriter:self.file ?: [[NSFilePromiseProvider alloc] initWithFileType:@"public.plain-text" delegate:self]];
  [i setDraggingFrame:self.bounds contents:[NSWorkspace.sharedWorkspace iconForFile:self.file.path ?: @"/etc/hosts"]];
  [self beginDraggingSessionWithItems:@[i] event:e source:self];
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)s sourceOperationMaskForDraggingContext:(NSDraggingContext)c { return NSDragOperationCopy; }
- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)p fileNameForType:(NSString *)t { return @"附件.txt"; }
- (void)filePromiseProvider:(NSFilePromiseProvider *)p writePromiseToURL:(NSURL *)u completionHandler:(void (^)(NSError *))done { NSError *e; [@"附件里的字" writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:&e]; done(e); }
@end
int main(int n, char **a) { @autoreleasepool {
  if (n == 3) {
    for (NSString *one in @[@(a[2]).stringByDeletingPathExtension, @(a[2])]) {
      NSArray *all = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)@{(__bridge id)kTISPropertyInputSourceID: one}, true));
      for (id s in all) { TISEnableInputSource((__bridge TISInputSourceRef)s); if ([one isEqual:@(a[2])]) printf("%d\n", (int)TISSelectInputSource((__bridge TISInputSourceRef)s)); }
    }
    return 0;
  }
  [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
  if (n < 4) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSScreen.screens.firstObject.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    w.backgroundColor = [NSColor colorWithSRGBRed:.59 green:.69 blue:.65 alpha:1]; w.level = CGWindowLevelForKey(kCGDesktopWindowLevelKey) + 1; w.ignoresMouseEvents = YES; [w orderFrontRegardless]; [NSApp run];
  }
  NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(atoi(a[2]), atoi(a[3]), 90, 90) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  Box *b = [Box new]; b.file = [@(a[1]) isEqual:@"答应"] ? nil : [NSURL fileURLWithPath:@(a[1])]; w.contentView = b; w.level = NSFloatingWindowLevel; [w orderFrontRegardless]; [NSApp run];
} }
