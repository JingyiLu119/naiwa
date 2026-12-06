#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <unistd.h>

@interface PetImageView : NSImageView
@end

@implementation PetImageView
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}
- (void)mouseDown:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [self rightMouseDown:event];
    } else {
        [self.window performWindowDragWithEvent:event];
    }
}
- (void)rightMouseDown:(NSEvent *)event {
    if (self.menu) {
        [NSMenu popUpContextMenu:self.menu withEvent:event forView:self];
    }
}
@end

@interface PetDelegate : NSObject <NSApplicationDelegate>
@property (strong) NSPanel *panel;
@property (strong) PetImageView *petView;
@property (copy) NSString *proofPath;
@property BOOL quitAfterProof;
@property NSSize pixelSize;
@end

@implementation PetDelegate

- (void)fail:(NSString *)message {
    fprintf(stderr, "%s\n", message.UTF8String);
    if (!self.proofPath && NSScreen.screens.count) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"奶蛙桌宠无法启动";
        alert.informativeText = message;
        [alert runModal];
    }
    [NSApp terminate:nil];
}

- (NSURL *)outfitURL {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *parent = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
    NSURL *companion = [parent URLByAppendingPathComponent:@"Naiwa-Outfit.png"];
    if ([files isReadableFileAtPath:companion.path]) return companion;

    NSURL *embedded = [NSBundle.mainBundle URLForResource:@"pet" withExtension:@"png"];
    if (embedded) return embedded;
    NSURL *last = [NSUserDefaults.standardUserDefaults URLForKey:@"SelectedOutfit"];
    if (last.isFileURL && [files isReadableFileAtPath:last.path]) return last;
    if (self.proofPath) return nil;

    NSOpenPanel *open = NSOpenPanel.openPanel;
    open.title = @"选择奶蛙穿搭图片";
    open.message = @"请选择解压得到的 Naiwa-Outfit.png。";
    open.prompt = @"显示桌宠";
    open.canChooseFiles = YES;
    open.canChooseDirectories = NO;
    open.allowsMultipleSelection = NO;
    open.allowedFileTypes = @[@"png"];
    [NSApp activateIgnoringOtherApps:YES];
    return [open runModal] == NSModalResponseOK ? open.URL : nil;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    NSURL *url = [self outfitURL];
    if (!url) {
        if (self.proofPath) [self fail:@"No pet image was available for the desktop smoke test."];
        else [NSApp terminate:nil];
        return;
    }
    CGImageSourceRef source = url ? CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL) : NULL;
    NSDictionary *opts = @{(__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef bitmap = source ? CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)opts) : NULL;
    if (source) CFRelease(source);
    if (!bitmap) {
        [self fail:@"桌宠图片缺失或无法读取。请重新解压完整的 Naiwa.app。"];
        return;
    }
    self.pixelSize = NSMakeSize(CGImageGetWidth(bitmap), CGImageGetHeight(bitmap));
    NSImage *art = [[NSImage alloc] initWithCGImage:bitmap size:self.pixelSize];
    CGImageRelease(bitmap);
    if (!self.proofPath && ![url isEqual:[NSBundle.mainBundle URLForResource:@"pet" withExtension:@"png"]]) {
        [NSUserDefaults.standardUserDefaults setURL:url forKey:@"SelectedOutfit"];
    }

    NSScreen *screen = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    if (!screen) {
        [self fail:@"请在已登录的 Mac 桌面中打开应用。"];
        return;
    }
    NSRect usable = screen.visibleFrame;
    CGFloat scale = MIN(MIN(240.0, usable.size.width * .55) / self.pixelSize.width,
                        MIN(240.0, usable.size.height * .55) / self.pixelSize.height);
    NSSize size = NSMakeSize(MAX(1, round(self.pixelSize.width * scale)),
                             MAX(1, round(self.pixelSize.height * scale)));
    const CGFloat pad = 4;
    NSRect bounds = NSMakeRect(NSMaxX(usable) - size.width - 2 * pad - 18, NSMinY(usable) + 14,
                               size.width + 2 * pad, size.height + 2 * pad);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:bounds
                                               styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                 backing:NSBackingStoreBuffered defer:NO];
    panel.title = @"奶蛙桌宠";
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = NO;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    panel.floatingPanel = YES;
    panel.level = NSFloatingWindowLevel;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    self.panel = panel;

    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, bounds.size.width, bounds.size.height)];
    container.wantsLayer = YES;
    container.layer.backgroundColor = NSColor.clearColor.CGColor;
    panel.contentView = container;
    PetImageView *view = [[PetImageView alloc] initWithFrame:NSMakeRect(pad, pad, size.width, size.height)];
    view.image = art;
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    view.imageFrameStyle = NSImageFrameNone;
    view.editable = NO;
    view.wantsLayer = YES;
    view.toolTip = @"拖动移动，右键或按住 Control 点按可退出";
    [view setAccessibilityLabel:@"奶蛙桌宠"];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"奶蛙桌宠"];
    NSMenuItem *quit = [menu addItemWithTitle:@"退出桌宠" action:@selector(terminate:) keyEquivalent:@""];
    quit.target = NSApp;
    view.menu = menu;
    [container addSubview:view];
    self.petView = view;

    [panel orderFrontRegardless];
    [self updateMotion:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(updateMotion:)
                                                         name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    if (self.proofPath) [self checkWindow:0];
}

- (void)updateMotion:(NSNotification *)notification {
    CALayer *layer = self.petView.layer;
    [layer removeAnimationForKey:@"pet.idle"];
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    CABasicAnimation *motion = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
    motion.fromValue = @(-1.5);
    motion.toValue = @(1.5);
    motion.duration = 1.15;
    motion.autoreverses = YES;
    motion.repeatCount = HUGE_VALF;
    motion.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [layer addAnimation:motion forKey:@"pet.idle"];
}

- (void)checkWindow:(NSUInteger)attempt {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self.panel displayIfNeeded];
        [CATransaction flush];
        NSInteger wid = self.panel.windowNumber;
        BOOL listed = NO;
        if (wid > 0) {
            // Inspect this application's own window metadata, without capturing the screen.
            NSArray *entries = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,
                                                                            (CGWindowID)wid));
            for (NSDictionary *entry in entries) {
                if ([entry[(__bridge NSString *)kCGWindowOwnerPID] intValue] == getpid() &&
                    [entry[(__bridge NSString *)kCGWindowIsOnscreen] boolValue]) {
                    listed = YES;
                    break;
                }
            }
        }
        if (!listed || !self.panel.isVisible || self.petView.window != self.panel || ![self.petView.image isValid]) {
            if (attempt < 19) {
                [self checkWindow:attempt + 1];
            } else {
                [self fail:@"未检测到桌宠窗口。"];
            }
            return;
        }
        NSDictionary *proof = @{@"status": @"visible", @"window_number": @(wid), @"pid": @(getpid()),
                                @"pixel_width": @(self.pixelSize.width), @"pixel_height": @(self.pixelSize.height),
                                @"windowserver_onscreen": @YES, @"floating_level": @(self.panel.level),
                                @"window_opaque": @(self.panel.isOpaque),
                                @"background_alpha": @(self.panel.backgroundColor.alphaComponent)};
        NSError *error = nil;
        NSData *json = [NSJSONSerialization dataWithJSONObject:proof options:0 error:&error];
        if (!json || ![json writeToFile:self.proofPath options:NSDataWritingAtomic error:&error]) {
            [self fail:error.localizedDescription ?: @"无法记录窗口检测结果。"];
            return;
        }
        if (self.quitAfterProof) [NSApp terminate:nil];
    });
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    [self.panel orderFrontRegardless];
    return YES;
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) PetDelegate *delegate = [[PetDelegate alloc] init];
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        NSUInteger i = [args indexOfObject:@"--smoke-proof"];
        if (i != NSNotFound) {
            if (i + 1 >= args.count || ![args[i + 1] isAbsolutePath]) {
                fprintf(stderr, "--smoke-proof requires an absolute output path\n");
                return 2;
            }
            delegate.proofPath = args[i + 1];
            delegate.quitAfterProof = [args containsObject:@"--quit-after-proof"];
        }
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
