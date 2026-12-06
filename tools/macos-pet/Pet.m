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

static NSImage *ReadSprite(NSURL *url) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    NSDictionary *opts = @{(__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef bitmap = source ? CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)opts) : NULL;
    if (source) CFRelease(source);
    if (!bitmap) return nil;
    NSSize size = NSMakeSize(CGImageGetWidth(bitmap), CGImageGetHeight(bitmap));
    NSImage *image = [[NSImage alloc] initWithCGImage:bitmap size:size];
    CGImageRelease(bitmap);
    return image;
}

static NSURL *FramesDirectory(NSURL *outfit) {
    return [outfit.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"Naiwa-Laugh" isDirectory:YES];
}

static NSArray<NSURL *> *FrameFiles(NSURL *outfit) {
    NSArray<NSURL *> *paths = [NSFileManager.defaultManager contentsOfDirectoryAtURL:FramesDirectory(outfit)
        includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    NSPredicate *nameMatches = [NSPredicate predicateWithFormat:@"lastPathComponent MATCHES %@", @"laugh-[0-9]{2,3}[.]png"];
    return [[paths filteredArrayUsingPredicate:nameMatches] sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b){
        return [a.lastPathComponent compare:b.lastPathComponent options:NSNumericSearch];
    }];
}

@interface PetDelegate : NSObject <NSApplicationDelegate>
@property (strong) NSPanel *panel;
@property (strong) PetImageView *petView;
@property (copy) NSString *proofPath;
@property BOOL quitAfterProof;
@property NSSize pixelSize;
@property (strong) NSImage *idle;
@property (copy) NSArray<NSImage *> *frames;
@property BOOL laughing;
@property BOOL reduceMotion;
@property (strong) NSMenuItem *fullLaughItem;
@property CFTimeInterval enteredAt;
@property NSInteger frameIndex;
@property NSUInteger entries;
@property NSInteger firstIndex;
@property BOOL hoverProof;
@property BOOL probing;
@property BOOL pointerSaved;
@property NSPoint savedPointer;
@property NSPoint probePointer;
@property NSUInteger priorEntries;
@property (strong) NSMutableSet<NSData *> *probeImages;
@end

@implementation PetDelegate

- (void)fail:(NSString *)message {
    [self restorePointer];
    fprintf(stderr, "%s\n", message.UTF8String);
    if (self.proofPath) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"status":@"failed", @"reason":message} options:0 error:nil];
        [json writeToFile:self.proofPath atomically:YES];
    }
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
    if (self.proofPath) return nil;
    NSURL *last = [NSUserDefaults.standardUserDefaults URLForKey:@"SelectedHoverOutfitV3"];
    if (last.isFileURL && [files isReadableFileAtPath:last.path] && FrameFiles(last).count >= 2) return last;

    NSOpenPanel *open = NSOpenPanel.openPanel;
    open.title = @"选择奶蛙穿搭图片";
    open.message = @"请选择解压文件夹中的 Naiwa-Outfit.png，并将 Naiwa-Laugh 动画文件夹放在这张图旁边。";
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
    NSImage *art = ReadSprite(url);
    if (!art) {
        [self fail:@"桌宠图片缺失或无法读取，请重新解压。"];
        return;
    }
    self.idle = art;
    self.pixelSize = art.size;
    self.frameIndex = -1;
    NSMutableArray<NSImage *> *frames = [NSMutableArray array];
    for (NSURL *frameURL in FrameFiles(url)) {
        NSImage *frame = ReadSprite(frameURL);
        if (!frame || !NSEqualSizes(frame.size, art.size)) {
            [self fail:@"动画帧不完整或尺寸不匹配，请重新解压整个文件夹。"];
            return;
        }
        [frames addObject:frame];
    }
    NSURL *embedded = [NSBundle.mainBundle URLForResource:@"pet" withExtension:@"png"];
    BOOL staticEmbedded = !self.hoverProof && [url isEqual:embedded] && frames.count == 0;
    if (frames.count < 2 && !staticEmbedded) {
        [self fail:@"请把解压得到的 Naiwa-Laugh 动画文件夹放在 Naiwa-Outfit.png 旁边，再打开桌宠。"];
        return;
    }
    self.frames = frames;
    if (!self.proofPath && ![url isEqual:[NSBundle.mainBundle URLForResource:@"pet" withExtension:@"png"]]) {
        [NSUserDefaults.standardUserDefaults setURL:url forKey:@"SelectedHoverOutfitV3"];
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
    view.toolTip = @"移到奶蛙身上看它大笑，拖动移动，右键退出";
    [view setAccessibilityLabel:@"奶蛙桌宠"];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"奶蛙桌宠"];
    if (self.frames.count >= 2) {
        self.fullLaughItem = [menu addItemWithTitle:@"始终播放完整大笑" action:@selector(toggleFullLaugh:) keyEquivalent:@""];
        self.fullLaughItem.target = self;
        [menu addItem:NSMenuItem.separatorItem];
    }
    NSMenuItem *quit = [menu addItemWithTitle:@"退出桌宠" action:@selector(terminate:) keyEquivalent:@""];
    quit.target = NSApp;
    view.menu = menu;
    [container addSubview:view];
    self.petView = view;

    [panel orderFrontRegardless];
    [self updateMotion:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(updateMotion:)
                                                         name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    if (self.frames.count >= 2) {
        NSTimer *hoverTimer = [NSTimer timerWithTimeInterval:1.0/30.0 target:self selector:@selector(checkHover:)
                                                    userInfo:nil repeats:YES];
        hoverTimer.tolerance = 0.006;
        [NSRunLoop.mainRunLoop addTimer:hoverTimer forMode:NSRunLoopCommonModes];
    } else {
        view.toolTip = @"拖动移动，右键退出";
    }
    if (self.proofPath) [self checkWindow:0];
}

- (BOOL)idleCoversLocalPoint:(NSPoint)point {
    NSRect bounds = self.petView.bounds;
    if (!NSPointInRect(point, bounds)) return NO;
    CGFloat scale = MIN(bounds.size.width / self.pixelSize.width, bounds.size.height / self.pixelSize.height);
    NSSize drawSize = NSMakeSize(self.pixelSize.width * scale, self.pixelSize.height * scale);
    NSRect drawn = NSMakeRect(NSMidX(bounds) - drawSize.width/2, NSMidY(bounds) - drawSize.height/2,
                              drawSize.width, drawSize.height);
    // Always use the unanimated base sprite, even if a laughing arm or a breathing
    // transform has moved a few display pixels since the last poll.
    NSRect sample = NSMakeRect(point.x - 0.25, point.y - 0.25, 0.5, 0.5);
    return [self.idle hitTestRect:sample withImageDestinationRect:drawn context:nil hints:nil
                         flipped:self.petView.isFlipped];
}

- (void)checkHover:(NSTimer *)timer {
    NSPoint point = [self.petView convertPoint:[self.panel convertPointFromScreen:NSEvent.mouseLocation] fromView:nil];
    BOOL over = self.panel.isVisible && [self idleCoversLocalPoint:point];
    CFTimeInterval now = CACurrentMediaTime();
    BOOL entering = over && !self.laughing;
    if (entering) {
        self.laughing = YES;
        self.enteredAt = now;
        self.entries++;
        [self updateMotion:nil];
    } else if (!over && self.laughing) {
        self.laughing = NO;
        self.petView.image = self.idle;
        self.frameIndex = -1;
        [self updateMotion:nil];
    }
    if (!self.laughing) return;
    NSInteger index = self.reduceMotion ? (NSInteger)(self.frames.count/3)
                                        : (NSInteger)(floor((now - self.enteredAt) / 0.080)) % (NSInteger)self.frames.count;
    if (index == self.frameIndex) return;
    self.frameIndex = index;
    self.petView.image = self.frames[(NSUInteger)index];
    if (entering) self.firstIndex = index;
    if (self.probing) {
        [self.petView displayIfNeeded];
        [CATransaction flush];
        NSData *pixels = self.petView.image.TIFFRepresentation;
        if (pixels) [self.probeImages addObject:pixels];
    }
}

// Pointer positioning is exclusively for the explicit native smoke-test flag.
// Normal use only reads AppKit's cursor position and never posts events.
- (BOOL)warpTo:(NSPoint)appkitPosition {
    self.probePointer = appkitPosition;
    CGFloat primaryTop = NSMaxY(NSScreen.screens.firstObject.frame);
    return CGWarpMouseCursorPosition(CGPointMake(appkitPosition.x, primaryTop - appkitPosition.y)) == kCGErrorSuccess;
}

- (NSPoint)screenPointAtX:(CGFloat)x y:(CGFloat)y {
    NSRect bounds = self.petView.bounds;
    NSPoint local = NSMakePoint(NSMinX(bounds) + x * bounds.size.width,
                                NSMinY(bounds) + (self.petView.isFlipped ? y : 1-y) * bounds.size.height);
    return [self.panel convertPointToScreen:[self.petView convertPoint:local toView:nil]];
}

- (void)restorePointer {
    if (!self.pointerSaved) return;
    self.pointerSaved = NO;
    [self warpTo:self.savedPointer];
}

- (void)smokeHoverStage:(NSUInteger)stage proof:(NSMutableDictionary *)proof {
    NSPoint target = NSZeroPoint;
    NSTimeInterval delay = 0.30;
    if (stage > 0) {
        NSPoint pos = NSEvent.mouseLocation;
        if (hypot(pos.x - self.probePointer.x, pos.y - self.probePointer.y) > 3) {
            [self fail:@"Actual system cursor did not reach its expected location."];
            return;
        }
    }
    switch (stage) {
        case 0:
            self.savedPointer = NSEvent.mouseLocation;
            self.pointerSaved = YES;
            target = [self screenPointAtX:.04 y:.04];
            break;
        case 1:
            if (self.laughing || self.petView.image != self.idle) {
                [self fail:@"Transparent area activated the laugh animation."];
                return;
            }
            proof[@"transparent_idle"] = @YES;
            self.priorEntries = self.entries;
            self.probing = YES;
            self.probeImages = [NSMutableSet set];
            target = [self screenPointAtX:.50 y:.50];
            delay = 1.05;
            break;
        case 2: {
            NSUInteger needed = self.reduceMotion ? 1 : 2;
            if (!self.laughing || self.entries != self.priorEntries + 1 ||
                self.probeImages.count < needed || self.petView.image == self.idle) {
                [self fail:[NSString stringWithFormat:@"Opaque center did not play the expected frames (entries %lu, frame %ld, distinct %lu).",
                            (unsigned long)(self.entries - self.priorEntries), (long)self.frameIndex, (unsigned long)self.probeImages.count]];
                return;
            }
            proof[@"distinct_frames"] = @(self.probeImages.count);
            proof[@"frame_count"] = @(self.frames.count);
            proof[@"reduced_motion"] = @(self.reduceMotion);
            proof[@"laugh_over_opaque"] = @YES;
            self.probing = NO;
            target = NSMakePoint(NSMinX(self.panel.frame)-12, NSMidY(self.panel.frame));
            break;
        }
        case 3:
            if (self.laughing || self.petView.image != self.idle || self.frameIndex != -1) {
                [self fail:@"Leaving the pet did not restore the exact idle image."];
                return;
            }
            proof[@"reset_on_exit"] = @YES;
            target = [self screenPointAtX:.50 y:.50];
            break;
        case 4: {
            NSInteger first = self.reduceMotion ? (NSInteger)(self.frames.count/3) : 0;
            if (!self.laughing || self.entries != self.priorEntries + 2 || self.firstIndex != first) {
                [self fail:@"Re-entering the pet did not restart the animation."];
                return;
            }
            proof[@"reentry_restart"] = @YES;
            proof[@"cursor_verified"] = @YES;
            proof[@"status"] = @"hover_verified";
            [self restorePointer];
            NSError *err = nil;
            NSData *bytes = [NSJSONSerialization dataWithJSONObject:proof options:0 error:&err];
            if (!bytes || ![bytes writeToFile:self.proofPath options:NSDataWritingAtomic error:&err]) {
                [self fail:err.localizedDescription ?: @"Could not save hover proof."];
                return;
            }
            if (self.quitAfterProof) [NSApp terminate:nil];
            return;
        }
        default:
            return;
    }
    if (![self warpTo:target]) {
        [self fail:@"CoreGraphics declined the test-only cursor move."];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self smokeHoverStage:stage+1 proof:proof];
    });
}

- (void)toggleFullLaugh:(NSMenuItem *)item {
    NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
    [settings setBool:![settings boolForKey:@"AlwaysPlayBellyLaugh"] forKey:@"AlwaysPlayBellyLaugh"];
    [self updateMotion:nil];
}

- (void)updateMotion:(NSNotification *)notification {
    CALayer *layer = self.petView.layer;
    [layer removeAnimationForKey:@"pet.idle"];
    NSUserDefaults *settings = NSUserDefaults.standardUserDefaults;
    BOOL systemReduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (self.hoverProof && [settings objectForKey:@"TestSystemReducedMotion"] != nil) {
        systemReduce = [settings boolForKey:@"TestSystemReducedMotion"];
    }
    BOOL fullLaugh = [settings boolForKey:@"AlwaysPlayBellyLaugh"];
    self.fullLaughItem.state = fullLaugh ? NSControlStateValueOn : NSControlStateValueOff;
    self.reduceMotion = systemReduce && !fullLaugh;
    if (systemReduce || self.laughing) return;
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
        NSMutableDictionary *proof = [@{@"status": @"visible", @"window_number": @(wid), @"pid": @(getpid()),
                                @"pixel_width": @(self.pixelSize.width), @"pixel_height": @(self.pixelSize.height),
                                @"windowserver_onscreen": @YES, @"floating_level": @(self.panel.level),
                                @"window_opaque": @(self.panel.isOpaque),
                                @"background_alpha": @(self.panel.backgroundColor.alphaComponent)} mutableCopy];
        if (self.hoverProof) {
            [self smokeHoverStage:0 proof:proof];
            return;
        }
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
        if (i == NSNotFound) {
            i = [args indexOfObject:@"--smoke-hover"];
            delegate.hoverProof = i != NSNotFound;
        }
        if (i != NSNotFound) {
            if (i + 1 >= args.count || ![args[i + 1] isAbsolutePath]) {
                fprintf(stderr, "Smoke testing requires an absolute output path\n");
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
