// Launch with /usr/bin/osascript -l JavaScript macos-pet.js /absolute/path/to/pet.png
ObjC.import("Cocoa");
ObjC.import("QuartzCore");
ObjC.import("CoreGraphics");

var live = null;

function readBitmap(path) {
    var bytes = $.NSData.dataWithContentsOfFile(path);
    if (bytes.isNil()) return null;
    var image = $.NSImage.alloc.initWithData(bytes);
    if (image.isNil() || !image.isValid || image.size.width <= 0 || image.size.height <= 0) return null;
    return image;
}

function readRevision(path) {
    var string = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
    return string.isNil() ? "" : ObjC.unwrap(string);
}

function refreshAppearance() {
    var rev = readRevision(live.revisionPath);
    if (!rev || rev === live.applied || !live.panel.isVisible) return;
    var image = readBitmap(live.imagePath);
    if (!image || rev !== readRevision(live.revisionPath)) return;
    live.view.image = image;
    live.view.needsDisplay = true;
    live.view.displayIfNeeded;
    live.panel.displayIfNeeded;
    $.CATransaction.flush;
    if (live.panel.isVisible && rev === readRevision(live.revisionPath) &&
            $(rev).writeToFileAtomicallyEncodingError(live.shownPath, true, $.NSUTF8StringEncoding, null)) {
        live.applied = rev;
    }
}

ObjC.registerSubclass({
    name: "NaiwaAppearanceMonitor",
    superclass: "NSObject",
    methods: {
        "refresh:": {types: ["void", ["id"]], implementation: refreshAppearance}
    }
});

function openLiveSession(imagePath) {
    if (!imagePath.endsWith("/pet.png") || imagePath.endsWith(".app/Contents/Resources/pet.png")) return null;
    var folder = imagePath.slice(0, imagePath.lastIndexOf("/"));
    var revisionPath = folder + "/revision.txt";
    if (!$.NSFileManager.defaultManager.fileExistsAtPath(revisionPath)) return null;

    // A stable inode serializes viewers across repeated launches. An empty file
    // remains on disk; the OS releases its advisory lock even after a crash.
    var lockPath = folder + "/viewer.lock";
    if (!$.NSFileManager.defaultManager.fileExistsAtPath(lockPath)) {
        $.NSData.data.writeToFileOptionsError(lockPath, $.NSDataWritingWithoutOverwriting, null);
    }
    var handle = $.NSFileHandle.fileHandleForWritingAtPath(lockPath);
    if (handle.isNil()) throw new Error("Cannot open the pet's local viewer lock.");
    ObjC.bindFunction("flock", ["int", ["int", "int"]]);
    if ($.flock(handle.fileDescriptor, 2 | 4) !== 0) {
        handle.closeFile;
        return {alreadyRunning: true};
    }
    return {imagePath: imagePath, revisionPath: revisionPath, shownPath: folder + "/shown.txt",
            handle: handle, applied: null};
}

function showPetMenu(view, event) {
    $.NSMenu.popUpContextMenuWithEventForView(view.menu, event, view);
}

ObjC.registerSubclass({
    name: "NaiwaDesktopImageView",
    superclass: "NSImageView",
    methods: {
        "acceptsFirstMouse:": function () {
            return true;
        },
        "mouseDown:": function (event) {
            if (event.modifierFlags & $.NSEventModifierFlagControl) {
                showPetMenu(this, event);
                return;
            }
            this.window.performWindowDragWithEvent(event);
        },
        "rightMouseDown:": function (event) {
            showPetMenu(this, event);
        }
    }
});

function startIdleMotion(view) {
    if ($.NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        return;
    }
    // Core Animation handles the idle movement without a JavaScript polling loop.
    var floating = $.CABasicAnimation.animationWithKeyPath("transform.translation.y");
    floating.fromValue = $.NSNumber.numberWithDouble(-1.5);
    floating.toValue = $.NSNumber.numberWithDouble(1.5);
    floating.duration = 1.15;
    floating.autoreverses = true;
    floating.repeatCount = 1e9;
    floating.timingFunction = $.CAMediaTimingFunction.functionWithName("easeInEaseOut");
    view.layer.addAnimationForKey(floating, "naiwa.idle");
}

function run(argv) {
    if (argv.length !== 1 || !$.NSFileManager.defaultManager.fileExistsAtPath(argv[0])) {
        throw new Error("Pass the path to one existing dressed-pet PNG.");
    }
    live = openLiveSession(argv[0]);
    if (live && live.alreadyRunning) return;
    var app = $.NSApplication.sharedApplication;
    app.setActivationPolicy($.NSApplicationActivationPolicyAccessory);
    var screen = $.NSScreen.mainScreen;
    if (screen.isNil()) {
        throw new Error("Open the pet from a logged-in macOS desktop session.");
    }
    var image = readBitmap(argv[0]);
    if (!image) {
        throw new Error("The pet image could not be opened.");
    }

    var visible = screen.visibleFrame;
    var scale = Math.min(240 / image.size.height, 240 / image.size.width,
                         visible.size.height * 0.55 / image.size.height,
                         visible.size.width * 0.55 / image.size.width);
    var width = Math.max(1, Math.round(image.size.width * scale));
    var height = Math.max(1, Math.round(image.size.height * scale));
    var pad = 4;
    var frame = $.NSMakeRect(visible.origin.x + visible.size.width - width - 2 * pad - 20,
                             visible.origin.y + 16, width + 2 * pad, height + 2 * pad);
    var panel = $.NSPanel.alloc.initWithContentRectStyleMaskBackingDefer(
        frame, $.NSWindowStyleMaskNonactivatingPanel, $.NSBackingStoreBuffered, false);
    panel.title = "奶蛙桌宠";
    panel.opaque = false;
    panel.backgroundColor = $.NSColor.clearColor;
    panel.hasShadow = false;
    panel.hidesOnDeactivate = false;
    panel.releasedWhenClosed = false;
    panel.floatingPanel = true;
    panel.level = $.CGWindowLevelForKey($.kCGFloatingWindowLevelKey);
    panel.collectionBehavior = $.NSWindowCollectionBehaviorCanJoinAllSpaces |
                               $.NSWindowCollectionBehaviorFullScreenAuxiliary;

    var view = $.NaiwaDesktopImageView.alloc.initWithFrame($.NSMakeRect(pad, pad, width, height));
    view.image = image;
    view.imageScaling = $.NSImageScaleProportionallyUpOrDown;
    view.imageFrameStyle = $.NSImageFrameNone;
    view.editable = false;
    view.toolTip = "拖动奶蛙移动，右键或按住 Control 点按可退出";
    var menu = $.NSMenu.alloc.initWithTitle("奶蛙桌宠");
    var quitItem = $.NSMenuItem.alloc.initWithTitleActionKeyEquivalent("退出桌宠", "terminate:", "");
    quitItem.target = app;
    menu.addItem(quitItem);
    view.menu = menu;

    panel.contentView.wantsLayer = true;
    view.wantsLayer = true;
    panel.contentView.addSubview(view);
    panel.orderFrontRegardless;
    startIdleMotion(view);
    if (live) {
        live.view = view;
        live.panel = panel;
        live.monitor = $.NaiwaAppearanceMonitor.alloc.init;
        live.timer = $.NSTimer.scheduledTimerWithTimeIntervalTargetSelectorUserInfoRepeats(
            0.65, live.monitor, "refresh:", null, true);
    }
    app.run;
}
