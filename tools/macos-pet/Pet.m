#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <unistd.h>
#import <fcntl.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <errno.h>
#import <string.h>
#import "NaiwaRelay-Swift.h"

@interface PetImageView : NSImageView
@property (copy) BOOL (^importDocument)(NSURL *);
@end

@implementation PetImageView
- (NSURL *)droppedFile:(id<NSDraggingInfo>)drag {
    NSArray *items = [drag.draggingPasteboard readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    NSURL *file = items.count == 1 ? items.firstObject : nil;
    return [@[@"naiwa", @"png", @"naiwapair"] containsObject:file.pathExtension.lowercaseString ?: @""] ? file : nil;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)drag {
    return [self droppedFile:drag] ? NSDragOperationCopy : NSDragOperationNone;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)drag {
    NSURL *file = [self droppedFile:drag];
    return file && self.importDocument && self.importDocument(file);
}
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

@interface NaiwaOutfit : NSObject
@property (copy) NSString *revision;
@property (copy) NSString *name;
@property (strong) NSImage *idle;
@property (strong) NSData *portraitPNG;
@property (copy) NSArray<NSImage *> *frames;
@end
@implementation NaiwaOutfit
@end

static NSString *FileStamp(NSURL *url) {
    struct stat st;
    if (stat(url.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode)) return nil;
    return [NSString stringWithFormat:@"%llu:%llu:%lld:%ld:%lld",
            (unsigned long long)st.st_dev, (unsigned long long)st.st_ino,
            (long long)st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec, (long long)st.st_size];
}

static NSError *PackError(NSString *message) {
    return [NSError errorWithDomain:@"app.naiwawardrobe.live" code:1
                           userInfo:@{NSLocalizedDescriptionKey:message}];
}

static NSData *ReadOutfitBytes(NSURL *url, NSError **error) {
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        return nil;
    }
    NSFileHandle *file = [[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES];
    struct stat st;
    const NSUInteger cap = 64 * 1024 * 1024;
    if (fstat(file.fileDescriptor, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 1 || st.st_size > cap) {
        if (error) *error = PackError(@"请选择不超过 64 MiB 的 .naiwa 文件。");
        [file closeFile]; return nil;
    }
    // Bound the actual read as well, even if a third party edits a non-atomic
    // input file after it is opened. Publishers normally replace immutable files.
    NSData *bytes = [file readDataUpToLength:cap + 1 error:error];
    [file closeFile];
    if (!bytes || bytes.length != (NSUInteger)st.st_size) {
        if (error && !*error) *error = PackError(@"穿搭文件正在更改或未完整读取。");
        return nil;
    }
    return bytes;
}

static NSString *OutfitBasename(NSString *name) {
    NSMutableCharacterSet *unsafe = [[NSCharacterSet characterSetWithRange:NSMakeRange(0, 32)] mutableCopy];
    [unsafe addCharactersInString:@"/:\\\x7f"];
    NSString *clean = [[name componentsSeparatedByCharactersInSet:unsafe] componentsJoinedByString:@"_"];
    NSCharacterSet *ends = [NSCharacterSet characterSetWithCharactersInString:@" ."];
    clean = [clean stringByTrimmingCharactersInSet:ends];
    NSData *utf8 = [clean dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8.length > 120) {
        NSUInteger n = 120;
        do { clean = [[NSString alloc] initWithBytes:utf8.bytes length:n-- encoding:NSUTF8StringEncoding]; } while (!clean);
        clean = [clean stringByTrimmingCharactersInSet:ends];
    }
    return clean.length ? clean : @"奶蛙";
}

typedef NS_ENUM(NSInteger, FilePlacement) { FilePlaced, NameOccupied, WriteFailed };

static BOOL RegularEntry(NSURL *url) {
    struct stat st;
    return lstat(url.fileSystemRepresentation, &st) == 0 && S_ISREG(st.st_mode);
}

// Atomic no-replace publication is shared by documents and their PNG sidecars.
static FilePlacement StoreFile(NSURL *dest, NSData *data, NSError **error) {
    struct stat st;
    if (lstat(dest.fileSystemRepresentation, &st) != 0) {
        if (errno != ENOENT) {
            if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
            return WriteFailed;
        }
        NSURL *stage = [dest.URLByDeletingLastPathComponent
            URLByAppendingPathComponent:[@".outfit-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        if (![data writeToURL:stage options:NSDataWritingWithoutOverwriting error:error]) return WriteFailed;
        int result = link(stage.fileSystemRepresentation, dest.fileSystemRepresentation);
        int code = errno;
        unlink(stage.fileSystemRepresentation);
        if (result == 0) return FilePlaced;
        if (code != EEXIST) {
            if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil];
            return WriteFailed;
        }
        if (lstat(dest.fileSystemRepresentation, &st) != 0) return NameOccupied;
    }
    if (!S_ISREG(st.st_mode) || (unsigned long long)st.st_size != data.length) return NameOccupied;
    NSData *prior = ReadOutfitBytes(dest, error);
    if (!prior) return WriteFailed;
    return [prior isEqualToData:data] ? FilePlaced : NameOccupied;
}

static BOOL SavePortrait(NSURL *document, NSData *portrait, NSError **error) {
    NSURL *name = document.URLByDeletingPathExtension;
    for (NSUInteger i = 0; ; i++) {
        if (i == 1) name = document;
        if (i > 1) name = [document URLByAppendingPathExtension:[@(i-1) stringValue]];
        FilePlacement saved = StoreFile([name URLByAppendingPathExtension:@"png"], portrait, error);
        if (saved != NameOccupied) return saved == FilePlaced;
    }
}

static BOOL SaveToCollection(NSURL *folder, NaiwaOutfit *outfit, NSData *bytes, NSError **error) {
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSString *base = OutfitBasename(outfit.name);
    NSArray *names = @[base, [NSString stringWithFormat:@"%@-%@", base, outfit.revision]];
    for (NSString *name in names) {
        NSURL *dest = [folder URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"naiwa"]];
        FilePlacement saved = StoreFile(dest, bytes, error);
        if (saved == FilePlaced) return SavePortrait(dest, outfit.portraitPNG, error);
        if (saved == WriteFailed) return NO;
    }
    if (error) *error = PackError(@"衣橱中已有同名同版本、内容不同的穿搭。");
    return NO;
}

static NSArray<NSURL *> *GalleryDocuments(NSURL *preview, NSURL *folder) {
    if (![preview.pathExtension.lowercaseString isEqual:@"png"] || !RegularEntry(preview) ||
        ![preview.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath.path
          isEqual:folder.URLByResolvingSymlinksInPath.path]) return @[];
    NSURL *stem = preview.URLByDeletingPathExtension;
    NSMutableArray *matches = [NSMutableArray array];
    NSURL *plain = [stem URLByAppendingPathExtension:@"naiwa"];
    if (RegularEntry(plain)) [matches addObject:plain];
    // On a collision, SavePortrait appends .png or .<number>.png to the full outfit filename.
    NSString *suffix = stem.pathExtension;
    if (suffix.length && [suffix rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location == NSNotFound) {
        stem = stem.URLByDeletingPathExtension;
    }
    if ([stem.pathExtension.lowercaseString isEqual:@"naiwa"] && RegularEntry(stem)) [matches addObject:stem];
    return matches;
}

static NSImage *DocumentSprite(NSData *data) {
    if (![data isKindOfClass:NSData.class] || data.length < 8 ||
        memcmp(data.bytes, "\x89PNG\r\n\x1a\n", 8) != 0) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!src) return nil;
    NSDictionary *meta = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
    NSUInteger width = [meta[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger height = [meta[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    if (!width || !height || width > 2048 || height > 2048 || CGImageSourceGetCount(src) != 1) {
        CFRelease(src);
        return nil;
    }
    NSDictionary *opts = @{(__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef pixels = CGImageSourceCreateImageAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    BOOL complete = CGImageSourceGetStatusAtIndex(src, 0) == kCGImageStatusComplete;
    CFRelease(src);
    if (!pixels) return nil;
    if (!complete) { CGImageRelease(pixels); return nil; }
    NSImage *sprite = [[NSImage alloc] initWithCGImage:pixels size:NSMakeSize(CGImageGetWidth(pixels), CGImageGetHeight(pixels))];
    CGImageRelease(pixels);
    return sprite;
}

static NaiwaOutfit *DecodeOutfit(NSData *bytes, NSError **error) {
    if (!bytes || bytes.length > 64 * 1024 * 1024) {
        if (error) *error = PackError(@"穿搭文件缺失或超过 64 MiB。");
        return nil;
    }
    NSPropertyListFormat fmt;
    id obj = [NSPropertyListSerialization propertyListWithData:bytes options:NSPropertyListImmutable format:&fmt error:error];
    if (!obj) return nil;
    if (![obj isKindOfClass:NSDictionary.class] || fmt != NSPropertyListBinaryFormat_v1_0 ||
        ![obj[@"format"] isEqual:@"naiwa.outfit.v1"] ||
        ![obj[@"name"] isKindOfClass:NSString.class] || ![obj[@"revision"] isKindOfClass:NSString.class] ||
        [obj[@"revision"] length] != 32 ||
        [obj[@"revision"] rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location != NSNotFound ||
        ![obj[@"frames"] isKindOfClass:NSArray.class] || [obj[@"frames"] count] == 1 || [obj[@"frames"] count] > 32) {
        if (error) *error = PackError(@"无法识别穿搭文件的格式或版本。");
        return nil;
    }
    NaiwaOutfit *outfit = [NaiwaOutfit new];
    outfit.revision = obj[@"revision"];
    outfit.name = obj[@"name"];
    outfit.portraitPNG = obj[@"idle"];
    outfit.idle = DocumentSprite(outfit.portraitPNG);
    if (!outfit.idle) {
        if (error) *error = PackError(@"穿搭主图不是可读取的 PNG。");
        return nil;
    }
    NSMutableArray *frames = [NSMutableArray array];
    for (NSData *data in obj[@"frames"]) {
        @autoreleasepool {
            NSImage *frame = DocumentSprite(data);
            if (!frame || !NSEqualSizes(frame.size, outfit.idle.size)) {
                if (error) *error = PackError(@"动画帧损坏或大小与主图不一致。");
                return nil;
            }
            [frames addObject:frame];
        }
    }
    outfit.frames = frames;
    return outfit;
}

@interface PetDelegate : NSObject <NSApplicationDelegate, NSOpenSavePanelDelegate>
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
@property (strong) NSURL *wardrobe;
@property (strong) NaiwaRelay *relay;
@property (strong) NSURL *fixtureRoot;
@property (strong) NSURL *smokePair;
@property (strong) NSStatusItem *waitingItem;
@property (weak) NSOpenPanel *startupPicker;
@property BOOL didStart;
@property (strong) NSURL *outfitsDirectory;
@property (strong) NSURL *currentFile;
@property (copy) NSString *activeRevision;
@property (copy) NSString *activeStamp;
@property (copy) NSString *checkedStamp;
@property (copy) NSString *ackStamp;
@property BOOL loading;
@property int lockFD;
@property BOOL secondary;
@property BOOL wardrobeProof;
@property BOOL provingSwitch;
@property (copy) NSString *probedPickerDirectory;
@property (strong) NSDictionary *readyProof;
@property (strong) NSData *priorIdle;
@property (strong) NSSet<NSData *> *priorSprites;
@property NSRect priorFrame;
@property (copy) NSString *priorRevision;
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

- (BOOL)prepareWardrobe:(NSError **)error {
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files createDirectoryAtURL:self.wardrobe withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    self.currentFile = [self.wardrobe URLByAppendingPathComponent:@"current.naiwa"];
    self.outfitsDirectory = [self.wardrobe URLByAppendingPathComponent:@"Outfits" isDirectory:YES];
    NSURL *lock = [self.wardrobe URLByAppendingPathComponent:@"viewer.lock"];
    self.lockFD = open(lock.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (self.lockFD >= 0) {
        if (flock(self.lockFD, LOCK_EX | LOCK_NB) == 0) return YES;
        if (errno == EWOULDBLOCK) {
            close(self.lockFD); self.lockFD = -1; self.secondary = YES;
            return YES;
        }
    }
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
    return NO;
}

- (BOOL)importOutfitBytes:(NSData *)bytes revision:(NSString *)revision seed:(BOOL)seed error:(NSError **)error {
    NaiwaOutfit *incoming = bytes ? DecodeOutfit(bytes, error) : nil;
    if (!incoming) return NO;
    if (revision && ![revision isEqual:incoming.revision]) {
        if (error) *error = PackError(@"穿搭的版本与收件清单不符。");
        return NO;
    }
    if (!SaveToCollection(self.outfitsDirectory, incoming, bytes, error)) return NO;
    if (!seed) {
        // A Finder document can arrive before startWindow has migrated a v4 current outfit.
        NSData *prior = ReadOutfitBytes(self.currentFile, nil);
        if ([bytes isEqualToData:prior]) return YES;
        NaiwaOutfit *previous = prior ? DecodeOutfit(prior, nil) : nil;
        if (previous && !SaveToCollection(self.outfitsDirectory, previous, prior, error)) return NO;
        return [bytes writeToURL:self.currentFile options:NSDataWritingAtomic error:error];
    }
    if (FileStamp(self.currentFile)) return YES;
    // Install the initial example only if no other publisher has won first use.
    NSURL *temp = [self.wardrobe URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![bytes writeToURL:temp options:NSDataWritingWithoutOverwriting error:error]) return NO;
    int result = link(temp.fileSystemRepresentation, self.currentFile.fileSystemRepresentation);
    int linkError = errno;
    unlink(temp.fileSystemRepresentation);
    if (result == 0 || linkError == EEXIST) return YES;
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:linkError userInfo:nil];
    return NO;
}

- (BOOL)importOutfitBytes:(NSData *)bytes seed:(BOOL)seed error:(NSError **)error {
    return [self importOutfitBytes:bytes revision:nil seed:seed error:error];
}

- (BOOL)importOutfit:(NSURL *)url seed:(BOOL)seed error:(NSError **)error {
    NSData *bytes = ReadOutfitBytes(url, error);
    return bytes && [self importOutfitBytes:bytes seed:seed error:error];
}

- (NSData *)outfitForPreview:(NSURL *)preview {
    NSArray *documents = GalleryDocuments(preview, self.outfitsDirectory);
    NSData *png = documents.count ? ReadOutfitBytes(preview, nil) : nil;
    for (NSURL *doc in documents) {
        NSData *bytes = ReadOutfitBytes(doc, nil);
        id info = bytes ? [NSPropertyListSerialization propertyListWithData:bytes options:0 format:nil error:nil] : nil;
        if ([info isKindOfClass:NSDictionary.class] && [png isEqual:info[@"idle"]]) return bytes;
    }
    return nil;
}

- (void)refreshAfterImport {
    if (self.panel && !self.secondary) [self checkWardrobe:nil];
    else if (self.waitingItem) [self startWindow];
}

- (void)setupRelay {
    if (self.secondary) return;
    __weak PetDelegate *owner = self;
    self.relay = [[NaiwaRelay alloc] initWithRoot:self.wardrobe fixtureRoot:self.fixtureRoot receive:^BOOL(NSData *bytes, NSString *revision) {
        PetDelegate *pet = owner;
        NSError *error = nil;
        if (![pet importOutfitBytes:bytes revision:revision seed:NO error:&error]) {
            NSLog(@"无法接收新穿搭：%@", error.localizedDescription);
            return NO;
        }
        [pet refreshAfterImport];
        return YES;
    }];
}

- (void)choosePair:(id)sender {
    NSOpenPanel *picker = NSOpenPanel.openPanel;
    picker.title = @"连接对话衣橱";
    picker.message = @"选择这次对话提供的 .naiwapair 私人配对文件。连接后，奶蛙打开时会自动收取穿搭。";
    picker.prompt = @"连接";
    picker.allowedFileTypes = @[@"naiwapair"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([picker runModal] == NSModalResponseOK) [self openOutfitFile:picker.URL];
}

- (void)disconnectRelay:(id)sender {
    NSError *error = nil;
    if (![self.relay disconnectWithError:&error]) [[NSAlert alertWithError:error] runModal];
}

- (void)pollRelay:(id)sender { [self.relay poll]; }

- (void)addRelayActions:(NSMenu *)menu {
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"同步状态" action:@selector(relayStatus:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"连接对话衣橱…" action:@selector(choosePair:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"立即收取穿搭" action:@selector(pollRelay:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"断开衣橱同步" action:@selector(disconnectRelay:) keyEquivalent:@""].target = self;
}

- (void)relayStatus:(id)sender {}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(relayStatus:)) {
        item.title = self.relay.status ?: @"尚未配对";
        return NO;
    }
    if (item.action == @selector(disconnectRelay:) || item.action == @selector(pollRelay:)) return self.relay.connected;
    return YES;
}

- (void)waitForFirstOutfit {
    if (self.waitingItem) return;
    self.waitingItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.waitingItem.button.title = @"奶蛙";
    self.waitingItem.button.toolTip = @"奶蛙衣橱 · 等候第一套穿搭";
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"奶蛙衣橱"];
    [menu addItemWithTitle:@"打开穿搭…" action:@selector(chooseOutfit:) keyEquivalent:@""].target = self;
    [self addRelayActions:menu];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"退出桌宠" action:@selector(terminate:) keyEquivalent:@""].target = NSApp;
    self.waitingItem.menu = menu;
}

- (BOOL)openOutfitFile:(NSURL *)url {
    if ([url.pathExtension.lowercaseString isEqual:@"naiwapair"]) {
        NSError *error = nil;
        if (self.relay && [self.relay openPair:url error:&error]) {
            if (self.startupPicker.isVisible) [self.startupPicker cancel:nil];
            return YES;
        }
        error = error ?: PackError(@"请先退出另一个正在运行的奶蛙，再用新版奶蛙打开配对文件。");
        if (self.fixtureRoot || self.proofPath) NSLog(@"衣橱配对失败：%@", error.localizedDescription);
        else [[NSAlert alertWithError:error] runModal];
        return NO;
    }
    NSError *error = nil;
    BOOL isPNG = [url.pathExtension.lowercaseString isEqual:@"png"];
    NSData *bytes = isPNG ? [self outfitForPreview:url] : ReadOutfitBytes(url, &error);
    if (isPNG && !bytes) error = PackError(@"请在衣橱中选择与穿搭配套的形象图，或打开 .naiwa 穿搭文件。");
    if (bytes && [self importOutfitBytes:bytes seed:NO error:&error]) {
        [self refreshAfterImport];
        return YES;
    }
    if (self.proofPath) {
        NSLog(@"穿搭读取失败：%@", error.localizedDescription);
    } else {
        NSAlert *alert = [NSAlert alertWithError:error ?: PackError(@"无法打开穿搭文件。")];
        [alert runModal];
    }
    return NO;
}

- (void)application:(NSApplication *)app openFiles:(NSArray<NSString *> *)names {
    BOOL ok = YES;
    for (NSString *path in names) {
        // AppKit may report shell arguments or NSUserDefaults values as files.
        // Only registered outfit documents can trigger an import or a modal alert.
        if ([@[@"naiwa", @"naiwapair"] containsObject:path.pathExtension.lowercaseString] ||
            ([path.pathExtension.lowercaseString isEqual:@"png"] && GalleryDocuments([NSURL fileURLWithPath:path], self.outfitsDirectory).count)) {
            ok = [self openOutfitFile:[NSURL fileURLWithPath:path]] && ok;
        }
    }
    [app replyToOpenOrPrint:ok ? NSApplicationDelegateReplySuccess : NSApplicationDelegateReplyFailure];
}
- (BOOL)panel:(id)sender shouldEnableURL:(NSURL *)url {
    if (![url.pathExtension.lowercaseString isEqual:@"png"] || url.hasDirectoryPath) return YES;
    return GalleryDocuments(url, self.outfitsDirectory).count != 0;
}

- (void)chooseOutfit:(id)sender {
    NSOpenPanel *picker = NSOpenPanel.openPanel;
    BOOL firstUse = !self.panel && !self.waitingItem;
    if (firstUse) self.startupPicker = picker;
    picker.title = firstUse ? @"打开奶蛙穿搭或连接衣橱" : @"打开奶蛙穿搭";
    picker.message = firstUse ? @"选择 .naiwapair 配对文件以自动收取穿搭，也可以选择 .naiwa 穿搭。" :
        @"选择奶蛙的形象图即可换装，也可以打开新的 .naiwa 文件。";
    picker.prompt = @"穿上";
    picker.canChooseDirectories = NO;
    picker.allowsMultipleSelection = NO;
    picker.allowedFileTypes = firstUse ? @[@"png", @"naiwa", @"naiwapair"] : @[@"png", @"naiwa"];
    picker.delegate = self;
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:self.outfitsDirectory withIntermediateDirectories:YES attributes:nil error:&error]) {
        [[NSAlert alertWithError:error] runModal]; return;
    }
    picker.directoryURL = self.outfitsDirectory;
    [NSApp activateIgnoringOtherApps:YES];
    NSTimer *probe = nil;
    if (self.wardrobeProof && self.provingSwitch) {
        CFTimeInterval deadline = CACurrentMediaTime() + 5.0;
        probe = [NSTimer timerWithTimeInterval:.15 repeats:YES block:^(NSTimer *timer) {
            if (picker.isVisible && picker.directoryURL &&
                [picker.directoryURL.URLByResolvingSymlinksInPath.path isEqual:self.outfitsDirectory.URLByResolvingSymlinksInPath.path]) {
                NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:picker.directoryURL
                    includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
                for (NSURL *file in files) {
                    if ([file.pathExtension.lowercaseString isEqual:@"png"] &&
                        [self panel:picker shouldEnableURL:file] && [self outfitForPreview:file]) {
                        self.probedPickerDirectory = picker.directoryURL.path;
                        break;
                    }
                }
            }
            if (self.probedPickerDirectory || CACurrentMediaTime() > deadline) {
                [timer invalidate]; [picker cancel:nil];
            }
        }];
        [NSRunLoop.mainRunLoop addTimer:probe forMode:NSModalPanelRunLoopMode];
    }
    if ([picker runModal] == NSModalResponseOK) [self openOutfitFile:picker.URL];
    [probe invalidate];
}

- (void)acknowledgeIfCurrent {
    if (!self.activeRevision || [self.activeStamp isEqual:self.ackStamp] ||
        !self.panel.isVisible || self.panel.windowNumber <= 0 || self.petView.window != self.panel ||
        ![FileStamp(self.currentFile) isEqual:self.activeStamp]) return;
    [self.petView displayIfNeeded]; [self.panel displayIfNeeded]; [CATransaction flush];
    NSPoint origin = self.panel.frame.origin;
    NSDictionary *ack = @{@"revision":self.activeRevision, @"pid":@(getpid()), @"window_number":@(self.panel.windowNumber),
                          @"player_version":@7,
                          @"x":@(origin.x), @"y":@(origin.y), @"frame_count":@(self.frames.count)};
    NSData *data = [NSJSONSerialization dataWithJSONObject:ack options:0 error:nil];
    NSURL *shown = [self.wardrobe URLByAppendingPathComponent:@"shown.json"];
    if ([FileStamp(self.currentFile) isEqual:self.activeStamp] &&
        [data writeToURL:shown options:NSDataWritingAtomic error:nil]) self.ackStamp = self.activeStamp;
}

- (void)applySnapshot:(NaiwaOutfit *)outfit stamp:(NSString *)stamp {
    // A single main-thread update keeps the current panel, location and hover phase.
    self.idle = outfit.idle;
    self.frames = outfit.frames;
    self.pixelSize = outfit.idle.size;
    self.activeRevision = outfit.revision;
    self.activeStamp = stamp;
    self.frameIndex = -1;
    if (!self.frames.count) self.laughing = NO;
    self.petView.image = self.idle;
    self.fullLaughItem.hidden = self.frames.count < 2;
    self.petView.toolTip = self.frames.count ? @"移到奶蛙身上看它大笑，拖动移动，右键退出" : @"拖动移动，右键打开穿搭";
    [self checkHover:nil];
    [self updateMotion:nil];
    [self acknowledgeIfCurrent];
    if (self.wardrobeProof && self.readyProof && !self.provingSwitch && ![self.priorRevision isEqual:self.activeRevision]) {
        self.provingSwitch = YES;
        [self checkWindow:0];
    }
}

- (void)checkWardrobe:(NSTimer *)timer {
    if (self.secondary || self.loading) return;
    NSString *stamp = FileStamp(self.currentFile);
    if (!stamp || [stamp isEqual:self.checkedStamp]) {
        [self acknowledgeIfCurrent];
        return;
    }
    self.loading = YES;
    NSURL *url = self.currentFile;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSError *err = nil;
            NSData *bytes = ReadOutfitBytes(url, &err);
            NaiwaOutfit *outfit = bytes ? DecodeOutfit(bytes, &err) : nil;
            if (outfit && !SaveToCollection(self.outfitsDirectory, outfit, bytes, &err)) {
                NSLog(@"无法将当前穿搭存入衣橱：%@", err.localizedDescription);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.loading = NO;
                if (![stamp isEqual:FileStamp(url)]) { [self checkWardrobe:nil]; return; }
                if (!outfit) {
                    // An unreadable file can recover without a change of inode or size.
                    if (bytes) self.checkedStamp = stamp;
                    NSLog(@"Keeping the previous outfit: %@", err.localizedDescription);
                    return;
                }
                self.checkedStamp = stamp;
                [self applySnapshot:outfit stamp:stamp];
            });
        }
    });
}

- (void)applicationWillTerminate:(NSNotification *)note {
    if (self.secondary || self.lockFD < 0) return;
    NSURL *shown = [self.wardrobe URLByAppendingPathComponent:@"shown.json"];
    NSData *saved = [NSData dataWithContentsOfURL:shown];
    NSDictionary *ack = saved ? [NSJSONSerialization JSONObjectWithData:saved options:0 error:nil] : nil;
    if ([ack isKindOfClass:NSDictionary.class] && [ack[@"pid"] intValue] == getpid()) {
        [NSFileManager.defaultManager removeItemAtURL:shown error:nil];
    }
    close(self.lockFD); self.lockFD = -1;
}

- (NSURL *)outfitURL {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *parent = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
    NSURL *companion = [parent URLByAppendingPathComponent:@"Naiwa-Outfit.png"];
    if ([files isReadableFileAtPath:companion.path]) return companion;

    NSURL *embedded = [NSBundle.mainBundle URLForResource:@"pet" withExtension:@"png"];
    if (embedded) return embedded;
    if (self.proofPath) return nil;
    NSURL *last = [NSUserDefaults.standardUserDefaults URLForKey:@"SelectedHoverOutfitV4"];
    if (last.isFileURL && [files isReadableFileAtPath:last.path] && FrameFiles(last).count >= 2) return last;

    return nil;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    if (self.secondary) {
        // LaunchServices can open a second copy from another location. Accept
        // its incoming document events, then let the original process display them.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [NSApp terminate:nil];
        });
        return;
    }
    if (self.smokePair) [self openOutfitFile:self.smokePair];
    [NSTimer scheduledTimerWithTimeInterval:self.fixtureRoot ? 0.5 : 60 target:self
                                   selector:@selector(pollRelay:) userInfo:nil repeats:YES];
    [self.relay poll];
    dispatch_async(dispatch_get_main_queue(), ^{ [self startWindow]; });
}

- (void)loadStarterOutfits {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *parent = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
    NSURL *embedded = [NSBundle.mainBundle URLForResource:@"Outfits" withExtension:nil];
    // Embedded presets travel with a translocated app. Older portable packages
    // kept their one initial document beside the app.
    NSURL *companion = [parent URLByAppendingPathComponent:@"Outfits" isDirectory:YES];
    NSMutableArray<NSURL *> *sources = [NSMutableArray array];
    for (NSURL *folder in embedded ? @[embedded, companion] : @[companion]) {
        NSArray *items = [files contentsOfDirectoryAtURL:folder includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey]
                             options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
        if (items) [sources addObjectsFromArray:items];
    }
    NSURL *legacy = [parent URLByAppendingPathComponent:@"Naiwa-Initial.naiwa"];
    if (FileStamp(legacy)) [sources addObject:legacy];
    for (NSURL *file in sources) {
        @autoreleasepool {
            if (![file.pathExtension.lowercaseString isEqual:@"naiwa"]) continue;
            NSDictionary *flags = [file resourceValuesForKeys:@[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey] error:nil];
            if (![flags[NSURLIsRegularFileKey] boolValue] || [flags[NSURLIsSymbolicLinkKey] boolValue]) continue;
            NSError *error = nil;
            if ([file.lastPathComponent isEqual:@"Naiwa-Initial.naiwa"]) {
                if ([self importOutfit:file seed:YES error:&error]) continue;
            } else {
                NSData *bytes = ReadOutfitBytes(file, &error);
                NaiwaOutfit *doc = bytes ? DecodeOutfit(bytes, &error) : nil;
                if (doc && SaveToCollection(self.outfitsDirectory, doc, bytes, &error)) continue;
            }
            NSLog(@"无法读取初始穿搭 %@：%@", file.lastPathComponent, error.localizedDescription);
        }
    }
}

- (void)backfillPortraits {
    NSFileManager *fs = NSFileManager.defaultManager;
    NSURL *marker = [self.wardrobe URLByAppendingPathComponent:@".portraits-v6"];
    if (RegularEntry(marker)) return;
    NSError *error = nil;
    NSArray *files = [fs contentsOfDirectoryAtURL:self.outfitsDirectory includingPropertiesForKeys:nil
                                          options:NSDirectoryEnumerationSkipsHiddenFiles error:&error];
    if (!files && error.code != NSFileReadNoSuchFileError) return;
    BOOL complete = YES;
    for (NSURL *file in files) {
        @autoreleasepool {
            if (![file.pathExtension.lowercaseString isEqual:@"naiwa"] || !RegularEntry(file)) continue;
            NSData *bytes = ReadOutfitBytes(file, nil);
            NaiwaOutfit *doc = bytes ? DecodeOutfit(bytes, nil) : nil;
            if (doc && !SavePortrait(file, doc.portraitPNG, &error)) {
                NSLog(@"无法保存衣橱形象图：%@", error.localizedDescription);
                complete = NO;
            }
        }
    }
    if (complete) [[NSData data] writeToURL:marker atomically:YES];
}

- (void)startWindow {
    if (self.panel) return;
    if (!self.didStart) {
        self.didStart = YES;
        [self backfillPortraits];
        [self loadStarterOutfits];
    }
    NSString *startStamp = FileStamp(self.currentFile);
    NSData *data = startStamp ? ReadOutfitBytes(self.currentFile, nil) : nil;
    NaiwaOutfit *now = data ? DecodeOutfit(data, nil) : nil;
    if (now) {
        NSError *error = nil;
        if (!SaveToCollection(self.outfitsDirectory, now, data, &error))
            NSLog(@"无法将上次穿搭存入衣橱：%@", error.localizedDescription);
    }
    if (!now) {
        NSURL *url = [self outfitURL];
        if (url) {
            NSImage *art = ReadSprite(url);
            if (!art) { [self fail:@"桌宠图片缺失或无法读取，请重新解压。"]; return; }
            NSMutableArray *frames = [NSMutableArray array];
            for (NSURL *frameURL in FrameFiles(url)) {
                NSImage *frame = ReadSprite(frameURL);
                if (!frame || !NSEqualSizes(frame.size, art.size)) { [self fail:@"动画帧损坏或尺寸不匹配。"]; return; }
                [frames addObject:frame];
            }
            BOOL embedded = [url isEqual:[NSBundle.mainBundle URLForResource:@"pet" withExtension:@"png"]];
            if (frames.count < 2 && !(embedded && !self.hoverProof && !frames.count)) {
                [self fail:@"请把 Naiwa-Laugh 动画文件夹放在 Naiwa-Outfit.png 旁边。"]; return;
            }
            now = [NaiwaOutfit new]; now.idle = art; now.frames = frames;
        } else {
            if (!self.proofPath && !self.relay.connected && !self.fixtureRoot) [self chooseOutfit:nil];
            startStamp = FileStamp(self.currentFile);
            now = startStamp ? DecodeOutfit(ReadOutfitBytes(self.currentFile, nil), nil) : nil;
            if (!now) {
                if (self.relay.connected || self.fixtureRoot) [self waitForFirstOutfit];
                else if (self.proofPath) [self fail:@"No complete outfit was available for the smoke test."];
                else [NSApp terminate:nil];
                return;
            }
        }
    }
    if (self.waitingItem) {
        [NSStatusBar.systemStatusBar removeStatusItem:self.waitingItem];
        self.waitingItem = nil;
    }
    self.idle = now.idle;
    self.frames = now.frames;
    self.pixelSize = now.idle.size;
    self.frameIndex = -1;
    if (now.revision) { self.activeRevision = now.revision; self.activeStamp = startStamp; self.checkedStamp = startStamp; }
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
    view.image = self.idle;
    __weak PetDelegate *owner = self;
    view.importDocument = ^BOOL(NSURL *file) { return [owner openOutfitFile:file]; };
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    view.imageFrameStyle = NSImageFrameNone;
    view.editable = NO;
    [view registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    view.wantsLayer = YES;
    view.toolTip = @"移到奶蛙身上看它大笑，拖动移动，右键退出";
    [view setAccessibilityLabel:@"奶蛙桌宠"];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"奶蛙桌宠"];
    [menu addItemWithTitle:@"打开穿搭…" action:@selector(chooseOutfit:) keyEquivalent:@""].target = self;
    self.fullLaughItem = [menu addItemWithTitle:@"始终播放完整大笑" action:@selector(toggleFullLaugh:) keyEquivalent:@""];
    self.fullLaughItem.target = self;
    self.fullLaughItem.hidden = self.frames.count < 2;
    [self addRelayActions:menu];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit = [menu addItemWithTitle:@"退出桌宠" action:@selector(terminate:) keyEquivalent:@""];
    quit.target = NSApp;
    view.menu = menu;
    [container addSubview:view];
    self.petView = view;

    [panel orderFrontRegardless];
    [self updateMotion:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(updateMotion:)
                                                         name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    NSTimer *hoverTimer = [NSTimer timerWithTimeInterval:1.0/30.0 target:self selector:@selector(checkHover:)
                                                userInfo:nil repeats:YES];
    hoverTimer.tolerance = 0.006;
    [NSRunLoop.mainRunLoop addTimer:hoverTimer forMode:NSRunLoopCommonModes];
    NSTimer *changes = [NSTimer timerWithTimeInterval:0.40 target:self selector:@selector(checkWardrobe:)
                                             userInfo:nil repeats:YES];
    changes.tolerance = 0.05;
    [NSRunLoop.mainRunLoop addTimer:changes forMode:NSRunLoopCommonModes];
    [self acknowledgeIfCurrent];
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
    if (!self.frames.count) return;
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
            if (self.wardrobeProof) {
                BOOL samePID = [self.readyProof[@"pid"] intValue] == getpid();
                BOOL sameWindow = [self.readyProof[@"window_number"] integerValue] == self.panel.windowNumber;
                BOOL sameFrame = NSEqualRects(self.priorFrame, self.panel.frame);
                BOOL newIdle = ![self.priorIdle isEqual:self.idle.TIFFRepresentation];
                NSMutableSet *freshFrames = [self.probeImages mutableCopy];
                [freshFrames minusSet:self.priorSprites];
                if (!samePID || !sameWindow || !sameFrame || !newIdle || !freshFrames.count) {
                    [self fail:@"Live replacement did not preserve the window and replace both idle and displayed animation pixels."]; return;
                }
                proof[@"same_pid"] = samePID ? @YES : @NO; proof[@"same_window"] = sameWindow ? @YES : @NO;
                proof[@"same_position"] = sameFrame ? @YES : @NO; proof[@"idle_changed"] = newIdle ? @YES : @NO;
                proof[@"hover_changed"] = freshFrames.count ? @YES : @NO;
                proof[@"picker_visible"] = @YES;
                proof[@"picker_can_wear_png"] = @YES;
                proof[@"picker_directory"] = self.probedPickerDirectory;
                proof[@"previous_revision"] = self.priorRevision; proof[@"revision"] = self.activeRevision;
                proof[@"x"] = @(self.panel.frame.origin.x); proof[@"y"] = @(self.panel.frame.origin.y);
                proof[@"status"] = @"wardrobe_verified";
            }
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
        if (self.wardrobeProof && !self.readyProof) {
            if (!self.activeRevision) { [self fail:@"The wardrobe test requires an initial current.naiwa."]; return; }
            NSPoint origin = self.panel.frame.origin;
            [self.panel setFrameOrigin:NSMakePoint(origin.x - 42, origin.y + 25)];
            [self.panel displayIfNeeded]; [CATransaction flush];
            self.priorFrame = self.panel.frame;
            self.priorRevision = self.activeRevision;
            self.priorIdle = self.idle.TIFFRepresentation;
            NSMutableSet *oldFrames = [NSMutableSet set];
            for (NSImage *sprite in self.frames) {
                NSData *data = sprite.TIFFRepresentation;
                if (data) [oldFrames addObject:data];
            }
            self.priorSprites = oldFrames;
            proof[@"status"] = @"wardrobe_ready";
            proof[@"revision"] = self.priorRevision;
            proof[@"x"] = @(self.priorFrame.origin.x);
            proof[@"y"] = @(self.priorFrame.origin.y);
            proof[@"frame_count"] = @(self.frames.count);
            self.readyProof = [proof copy];
            self.ackStamp = nil;
            [self acknowledgeIfCurrent];
            NSString *readyPath = [self.proofPath stringByAppendingString:@".ready"];
            NSData *ready = [NSJSONSerialization dataWithJSONObject:proof options:0 error:nil];
            if (![ready writeToFile:readyPath atomically:YES]) [self fail:@"Could not write wardrobe test ready marker."];
            return;
        }
        if (self.hoverProof) {
            if (self.wardrobeProof) {
                NSMenu *menu = self.petView.menu;
                NSInteger action = [menu indexOfItemWithTarget:self andAction:@selector(chooseOutfit:)];
                if (action >= 0) [menu performActionForItemAtIndex:action];
                if (!self.probedPickerDirectory) {
                    [self fail:@"The outfit menu did not present the collection directory."]; return;
                }
            }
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
        delegate.lockFD = -1;
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        NSUInteger rootIndex = [args indexOfObject:@"--wardrobe-root"];
        if (rootIndex != NSNotFound) {
            if (rootIndex + 1 >= args.count || ![args[rootIndex+1] isAbsolutePath]) {
                fprintf(stderr, "--wardrobe-root requires an absolute directory path\n"); return 2;
            }
            delegate.wardrobe = [NSURL fileURLWithPath:args[rootIndex+1] isDirectory:YES];
        } else {
            NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
            delegate.wardrobe = [support URLByAppendingPathComponent:@"NaiwaWardrobe/Live" isDirectory:YES];
        }
        NSUInteger inboxIndex = [args indexOfObject:@"--smoke-inbox-root"];
        NSUInteger pairIndex = [args indexOfObject:@"--smoke-pair"];
        if (inboxIndex != NSNotFound) {
            if (rootIndex == NSNotFound || inboxIndex + 1 >= args.count || ![args[inboxIndex+1] isAbsolutePath]) {
                fprintf(stderr, "--smoke-inbox-root needs an isolated --wardrobe-root and an absolute inbox path\n"); return 2;
            }
            delegate.fixtureRoot = [NSURL fileURLWithPath:args[inboxIndex+1] isDirectory:YES];
        }
        if (pairIndex != NSNotFound) {
            if (!delegate.fixtureRoot || pairIndex + 1 >= args.count || ![args[pairIndex+1] isAbsolutePath]) {
                fprintf(stderr, "--smoke-pair needs --smoke-inbox-root and an absolute pairing path\n"); return 2;
            }
            delegate.smokePair = [NSURL fileURLWithPath:args[pairIndex+1]];
        }
        NSUInteger i = [args indexOfObject:@"--smoke-proof"];
        if (i == NSNotFound) {
            i = [args indexOfObject:@"--smoke-hover"];
            delegate.hoverProof = i != NSNotFound;
        }
        if (i == NSNotFound) {
            i = [args indexOfObject:@"--smoke-wardrobe"];
            delegate.wardrobeProof = i != NSNotFound;
            delegate.hoverProof = delegate.wardrobeProof;
        }
        if (i != NSNotFound) {
            if (i + 1 >= args.count || ![args[i + 1] isAbsolutePath]) {
                fprintf(stderr, "Smoke testing requires an absolute output path\n");
                return 2;
            }
            delegate.proofPath = args[i + 1];
            delegate.quitAfterProof = [args containsObject:@"--quit-after-proof"];
        }
        NSError *error = nil;
        if (![delegate prepareWardrobe:&error]) {
            fprintf(stderr, "Cannot open wardrobe: %s\n", error.localizedDescription.UTF8String); return 1;
        }
        [delegate setupRelay];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
