#import "lancet_bridge.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <Vision/Vision.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>

// ============================================================================
// Remembered Last Capture Area (for Repeat Area Screenshot)
// ============================================================================

static BOOL gHasLastArea = NO;
static CGRect gLastAreaScreenRect = {{0, 0}, {0, 0}}; // AppKit global screen coordinates
static CGDirectDisplayID gLastAreaDisplayID = 0;

BOOL bs_capture_has_last_area(void) {
    return gHasLastArea;
}

static CGDirectDisplayID bs_display_id_for_screen(NSScreen *screen) {
    NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
    return num ? (CGDirectDisplayID)[num unsignedIntValue] : CGMainDisplayID();
}

static NSScreen *bs_screen_for_mouse(void) {
    NSPoint mouse = [NSEvent mouseLocation];
    for (NSScreen *s in [NSScreen screens]) {
        if (NSPointInRect(mouse, s.frame)) return s;
    }
    return [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
}

static NSImage *bs_nsimage_from_cgimage(CGImageRef cgImg, CGFloat scale) {
    if (!cgImg) return nil;
    CGFloat s = fmax(1.0, scale);
    CGSize ptSize = CGSizeMake(CGImageGetWidth(cgImg) / s, CGImageGetHeight(cgImg) / s);
    return [[NSImage alloc] initWithCGImage:cgImg size:ptSize];
}

// ============================================================================
// Window Background Compositing (Wallpaper / Transparent / Solid / Trim)
// ============================================================================

static NSImage *bs_load_wallpaper_for_screen(NSScreen *screen, CGSize targetSize) {
    NSURL *url = [[NSWorkspace sharedWorkspace] desktopImageURLForScreen:screen ?: [NSScreen mainScreen]];
    if (url) {
        NSImage *img = [[NSImage alloc] initWithContentsOfURL:url];
        if (img && img.size.width > 0 && img.size.height > 0) {
            return img;
        }
    }
    // Crisp fallback macOS-inspired gradient wallpaper
    return [NSImage imageWithSize:targetSize flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSGradient *g = [[NSGradient alloc] initWithColors:@[
            [NSColor colorWithSRGBRed:0.13 green:0.09 blue:0.42 alpha:1.0],
            [NSColor colorWithSRGBRed:0.28 green:0.19 blue:0.64 alpha:1.0],
            [NSColor colorWithSRGBRed:0.56 green:0.32 blue:0.78 alpha:1.0],
            [NSColor colorWithSRGBRed:0.86 green:0.52 blue:0.76 alpha:1.0]
        ]];
        [g drawInRect:rect angle:62.0];
        return YES;
    }];
}

static NSImage *bs_compose_window_image(CGImageRef winCG, CGFloat scale, NSScreen *screen) {
    if (!winCG) return nil;
    BSAppSettings *cfg = [BSAppSettings shared];
    NSString *mode = cfg.windowBg ?: @"wallpaper";

    CGFloat s = fmax(1.0, scale);
    CGFloat winW = CGImageGetWidth(winCG) / s;
    CGFloat winH = CGImageGetHeight(winCG) / s;

    if ([mode isEqualToString:@"trim"] || [mode isEqualToString:@"transparent"]) {
        return bs_nsimage_from_cgimage(winCG, s);
    }

    // Pad gracefully around the captured window (just like Screenshot 1!)
    CGFloat padX = fmax(42.0, fmin(76.0, winW * 0.048));
    CGFloat padY = fmax(38.0, fmin(68.0, winH * 0.052));
    CGSize canvasSize = CGSizeMake(round(winW + padX * 2.0), round(winH + padY * 2.0));
    NSInteger pxW = (NSInteger)llround(canvasSize.width * s);
    NSInteger pxH = (NSInteger)llround(canvasSize.height * s);

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:pxW
                      pixelsHigh:pxH
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:pxW * 4
                    bitsPerPixel:32];
    rep.size = canvasSize;

    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [NSGraphicsContext setCurrentContext:ctx];

    NSRect fullRect = NSMakeRect(0, 0, canvasSize.width, canvasSize.height);
    if ([mode isEqualToString:@"solid"]) {
        [[cfg solidBgColor] setFill];
        NSRectFill(fullRect);
    } else {
        // Wallpaper aspect-fill
        NSImage *wp = bs_load_wallpaper_for_screen(screen, canvasSize);
        CGFloat wpW = wp.size.width;
        CGFloat wpH = wp.size.height;
        CGFloat scaleFill = fmax(canvasSize.width / fmax(1.0, wpW), canvasSize.height / fmax(1.0, wpH));
        CGFloat drawW = wpW * scaleFill;
        CGFloat drawH = wpH * scaleFill;
        NSRect drawRect = NSMakeRect((canvasSize.width - drawW) * 0.5, (canvasSize.height - drawH) * 0.5, drawW, drawH);
        [wp drawInRect:drawRect fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
    }

    // Draw window centered with rounded corners & crisp macOS elevation shadow
    NSRect winRect = NSMakeRect(padX, padY, winW, winH);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.42];
    shadow.shadowBlurRadius = 30.0;
    shadow.shadowOffset = NSMakeSize(0, -12.0);
    [shadow set];
    [[NSColor colorWithWhite:0.1 alpha:1.0] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:winRect xRadius:12.0 yRadius:12.0] fill];
    [NSGraphicsContext restoreGraphicsState];

    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:winRect xRadius:12.0 yRadius:12.0] addClip];
    NSImage *winImg = bs_nsimage_from_cgimage(winCG, s);
    [winImg drawInRect:winRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];

    [NSGraphicsContext restoreGraphicsState];

    NSImage *finalImg = [[NSImage alloc] initWithSize:canvasSize];
    [finalImg addRepresentation:rep];
    return finalImg;
}

NSImage *bs_capture_compose_window_cg(CGImageRef winCG, CGFloat scale, NSScreen *screen) {
    return bs_compose_window_image(winCG, scale, screen);
}

// ============================================================================
// ScreenCaptureKit Helpers
// ============================================================================

static void bs_check_capture_error(NSError *error) {
    if (!error) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([error.domain isEqualToString:SCStreamErrorDomain] && error.code == SCStreamErrorUserDeclined) {
            bs_app_show_toast(@"Screen Recording Permission Needed", @"Enable Lancet in System Settings → Privacy");
            [[NSWorkspace sharedWorkspace] openURL:
                [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
        } else {
            bs_app_show_toast(@"Capture Failed", error.localizedDescription ?: @"Check Screen Recording permission");
        }
    });
}

static void bs_sck_capture_display(NSScreen *targetScreen, void (^completion)(CGImageRef _Nullable cgImg, CGFloat scale)) {
    NSScreen *scr = targetScreen ?: bs_screen_for_mouse();
    CGDirectDisplayID targetID = bs_display_id_for_screen(scr);
    CGFloat scale = scr ? scr.backingScaleFactor : 2.0;

    [SCShareableContent getShareableContentExcludingDesktopWindows:NO
                                               onScreenWindowsOnly:YES
                                                 completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
        if (error || !content) {
            bs_check_capture_error(error);
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NULL, scale); });
            return;
        }
        SCDisplay *matched = nil;
        for (SCDisplay *d in content.displays) {
            if (d.displayID == targetID) { matched = d; break; }
        }
        if (!matched) matched = content.displays.firstObject;
        if (!matched) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(NULL, scale); });
            return;
        }

        // Exclude our own Lancet windows so overlays never pollute captures
        pid_t myPID = getpid();
        NSMutableArray<SCWindow *> *excluded = [NSMutableArray array];
        for (SCWindow *w in content.windows) {
            if (w.owningApplication.processID == myPID) {
                [excluded addObject:w];
            }
        }

        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:matched excludingWindows:excluded];
        SCStreamConfiguration *scfg = [[SCStreamConfiguration alloc] init];
        scfg.width = (size_t)llround(matched.width * scale);
        scfg.height = (size_t)llround(matched.height * scale);
        scfg.showsCursor = NO;
        scfg.scalesToFit = NO;

        [SCScreenshotManager captureImageWithFilter:filter
                                      configuration:scfg
                                  completionHandler:^(CGImageRef _Nullable image, NSError * _Nullable capErr) {
            if (capErr || !image) {
                bs_check_capture_error(capErr);
                dispatch_async(dispatch_get_main_queue(), ^{ completion(NULL, scale); });
                return;
            }
            CGImageRetain(image);
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(image, scale);
                CGImageRelease(image);
            });
        }];
    }];
}

static void bs_sck_capture_window(SCWindow *win, NSScreen *screen, void (^completion)(NSImage * _Nullable img, CGFloat scale)) {
    CGFloat scale = screen ? screen.backingScaleFactor : 2.0;
    BSAppSettings *cfg = [BSAppSettings shared];
    BOOL trimOrComposite = ([cfg.windowBg isEqualToString:@"trim"] ||
                            [cfg.windowBg isEqualToString:@"wallpaper"] ||
                            [cfg.windowBg isEqualToString:@"solid"]);

    SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:win];
    SCStreamConfiguration *scfg = [[SCStreamConfiguration alloc] init];
    scfg.width = (size_t)llround(win.frame.size.width * scale);
    scfg.height = (size_t)llround(win.frame.size.height * scale);
    scfg.showsCursor = NO;
    scfg.ignoreShadowsSingleWindow = trimOrComposite;

    [SCScreenshotManager captureImageWithFilter:filter
                                  configuration:scfg
                              completionHandler:^(CGImageRef _Nullable image, NSError * _Nullable err) {
        if (err || !image) {
            bs_check_capture_error(err);
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, scale); });
            return;
        }
        CGImageRetain(image);
        dispatch_async(dispatch_get_main_queue(), ^{
            NSImage *composed = bs_compose_window_image(image, scale, screen);
            CGImageRelease(image);
            completion(composed, scale);
        });
    }];
}

// ============================================================================
// Interactive Full-Screen Area / Window Selection Overlay
// ============================================================================

typedef NS_ENUM(NSInteger, BSOverlayMode) {
    BSOverlayModeArea = 0,
    BSOverlayModeWindow = 1,
};

@class BSSelectionOverlayPanel;
static NSMutableArray<BSSelectionOverlayPanel *> *gActiveOverlays = nil;

@interface BSSelectionOverlayView : NSView
@property (nonatomic, strong) NSImage *frozenImage;
@property (nonatomic, assign) CGImageRef frozenCG;
@property (nonatomic, assign) CGFloat backingScale;
@property (nonatomic, strong) NSScreen *targetScreen;
@property (nonatomic, assign) BSOverlayMode mode;
@property (nonatomic, strong) NSArray<SCWindow *> *pickableWindows;
@property (nonatomic, strong) SCWindow *hoveredWindow;
@property (nonatomic, assign) BOOL isDragging;
@property (nonatomic, assign) NSPoint dragStart;
@property (nonatomic, assign) NSPoint mousePt;
@property (nonatomic, copy) void (^onAreaSelected)(NSRect localRect, NSImage *croppedImage, CGFloat scale);
@property (nonatomic, copy) void (^onWindowSelected)(SCWindow *win, NSScreen *screen);
@property (nonatomic, copy) void (^onCancel)(void);
@end

@interface BSSelectionOverlayPanel : NSPanel
@property (nonatomic, strong) BSSelectionOverlayView *overlayView;
@end

@implementation BSSelectionOverlayPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
@end

static void bs_dismiss_all_overlays(void) {
    for (BSSelectionOverlayPanel *p in gActiveOverlays) {
        [p orderOut:nil];
    }
    [gActiveOverlays removeAllObjects];
    [NSCursor unhide];
}

@implementation BSSelectionOverlayView

- (void)dealloc {
    if (_frozenCG) {
        CGImageRelease(_frozenCG);
        _frozenCG = NULL;
    }
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)isFlipped { return NO; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (NSRect)currentSelectionRect {
    CGFloat x = fmin(self.dragStart.x, self.mousePt.x);
    CGFloat y = fmin(self.dragStart.y, self.mousePt.y);
    CGFloat w = fabs(self.mousePt.x - self.dragStart.x);
    CGFloat h = fabs(self.mousePt.y - self.dragStart.y);
    return NSMakeRect(round(x), round(y), round(w), round(h));
}

- (NSRect)localRectForSCWindow:(SCWindow *)win {
    // SCWindow.frame uses CG global top-left coordinates (y=0 at primary screen top)
    NSScreen *primary = [NSScreen screens].firstObject;
    CGFloat primaryH = primary ? primary.frame.size.height : 900.0;
    CGRect cgF = win.frame;
    // Convert CG global rect to AppKit global rect
    NSRect appkitGlobal = NSMakeRect(cgF.origin.x,
                                     primaryH - (cgF.origin.y + cgF.size.height),
                                     cgF.size.width,
                                     cgF.size.height);
    // Convert to this screen's local view coordinates
    NSRect sf = self.targetScreen.frame;
    return NSMakeRect(appkitGlobal.origin.x - sf.origin.x,
                      appkitGlobal.origin.y - sf.origin.y,
                      appkitGlobal.size.width,
                      appkitGlobal.size.height);
}

- (void)updateHoveredWindowAt:(NSPoint)localPt {
    SCWindow *found = nil;
    for (SCWindow *w in self.pickableWindows) {
        NSRect r = [self localRectForSCWindow:w];
        if (NSPointInRect(localPt, r)) {
            found = w;
            break;
        }
    }
    self.hoveredWindow = found;
}

- (void)mouseMoved:(NSEvent *)event {
    self.mousePt = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.mode == BSOverlayModeWindow) {
        [self updateHoveredWindowAt:self.mousePt];
    }
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    self.mousePt = pt;
    if (self.mode == BSOverlayModeWindow) {
        [self updateHoveredWindowAt:pt];
        if (self.hoveredWindow && self.onWindowSelected) {
            SCWindow *picked = self.hoveredWindow;
            NSScreen *scr = self.targetScreen;
            void (^cb)(SCWindow *, NSScreen *) = [self.onWindowSelected copy];
            bs_dismiss_all_overlays();
            cb(picked, scr);
        }
        return;
    }
    self.isDragging = YES;
    self.dragStart = pt;
    [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.isDragging) return;
    self.mousePt = [self convertPoint:event.locationInWindow fromView:nil];
    [self setNeedsDisplay:YES];
}

- (void)mouseUp:(NSEvent *)event {
    if (!self.isDragging) return;
    self.isDragging = NO;
    self.mousePt = [self convertPoint:event.locationInWindow fromView:nil];
    NSRect sel = [self currentSelectionRect];
    if (sel.size.width < 4 || sel.size.height < 4) {
        [self setNeedsDisplay:YES];
        return;
    }

    // Crop from high-DPI frozen CGImage
    CGFloat s = self.backingScale;
    CGFloat imgH = self.bounds.size.height;
    CGRect cgCrop = CGRectMake(round(sel.origin.x * s),
                               round((imgH - (sel.origin.y + sel.size.height)) * s),
                               round(sel.size.width * s),
                               round(sel.size.height * s));
    CGImageRef croppedCG = CGImageCreateWithImageInRect(self.frozenCG, cgCrop);
    NSImage *cropped = bs_nsimage_from_cgimage(croppedCG, s);
    if (croppedCG) CGImageRelease(croppedCG);

    void (^cb)(NSRect, NSImage *, CGFloat) = [self.onAreaSelected copy];
    NSScreen *scr = self.targetScreen;
    gHasLastArea = YES;
    gLastAreaDisplayID = bs_display_id_for_screen(scr);
    gLastAreaScreenRect = NSMakeRect(scr.frame.origin.x + sel.origin.x,
                                     scr.frame.origin.y + sel.origin.y,
                                     sel.size.width,
                                     sel.size.height);

    bs_dismiss_all_overlays();
    if (cb && cropped) {
        cb(sel, cropped, s);
    }
}

- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == kVK_Escape) {
        void (^cb)(void) = [self.onCancel copy];
        bs_dismiss_all_overlays();
        if (cb) cb();
        return;
    }
    if (event.keyCode == kVK_Space && self.pickableWindows.count > 0 && !self.isDragging) {
        self.mode = (self.mode == BSOverlayModeArea) ? BSOverlayModeWindow : BSOverlayModeArea;
        if (self.mode == BSOverlayModeWindow) {
            [self updateHoveredWindowAt:self.mousePt];
        }
        [self setNeedsDisplay:YES];
        return;
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    void (^cb)(void) = [self.onCancel copy];
    bs_dismiss_all_overlays();
    if (cb) cb();
}

- (void)drawPillText:(NSString *)text atPoint:(NSPoint)pt {
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor whiteColor]
    };
    NSSize ts = [text sizeWithAttributes:attrs];
    NSRect pill = NSMakeRect(pt.x, pt.y, ts.width + 18.0, ts.height + 10.0);
    // Keep inside bounds
    if (NSMaxX(pill) > self.bounds.size.width - 8) pill.origin.x = self.bounds.size.width - pill.size.width - 8;
    if (pill.origin.x < 8) pill.origin.x = 8;
    if (NSMaxY(pill) > self.bounds.size.height - 8) pill.origin.y = self.bounds.size.height - pill.size.height - 8;
    if (pill.origin.y < 8) pill.origin.y = 8;

    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:pill xRadius:7.0 yRadius:7.0];
    [[NSColor colorWithWhite:0.08 alpha:0.84] setFill];
    [bg fill];
    [[NSColor colorWithWhite:1.0 alpha:0.18] setStroke];
    bg.lineWidth = 0.75;
    [bg stroke];

    [text drawAtPoint:NSMakePoint(pill.origin.x + 9.0, pill.origin.y + 5.0) withAttributes:attrs];
}

- (void)drawRect:(NSRect)dirtyRect {
    // 1. Frozen desktop background
    if (self.frozenImage) {
        [self.frozenImage drawInRect:self.bounds fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
    }

    // 2. Dim mask
    [[NSColor colorWithWhite:0.0 alpha:0.32] setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);

    if (self.mode == BSOverlayModeWindow) {
        if (self.hoveredWindow) {
            NSRect r = [self localRectForSCWindow:self.hoveredWindow];
            // Reveal hovered window brightly
            if (self.frozenImage) {
                [self.frozenImage drawInRect:r fromRect:r operation:NSCompositingOperationCopy fraction:1.0];
            }
            NSBezierPath *hl = [NSBezierPath bezierPathWithRoundedRect:r xRadius:10.0 yRadius:10.0];
            [[NSColor colorWithSRGBRed:0.06 green:0.48 blue:0.99 alpha:0.16] setFill];
            [hl fill];
            [[NSColor colorWithSRGBRed:0.16 green:0.58 blue:1.0 alpha:0.95] setStroke];
            hl.lineWidth = 2.5;
            [hl stroke];

            NSString *appName = self.hoveredWindow.owningApplication.applicationName ?: @"Window";
            NSString *label = [NSString stringWithFormat:@"%@  •  %ld×%ld  •  Click to capture",
                               appName, (long)llround(r.size.width), (long)llround(r.size.height)];
            [self drawPillText:label atPoint:NSMakePoint(NSMidX(r) - 110.0, NSMidY(r) - 14.0)];
        } else {
            [self drawPillText:@"Hover a window & click to capture  •  Space: Area  •  Esc: Cancel"
                       atPoint:NSMakePoint(self.mousePt.x + 16, self.mousePt.y - 34)];
        }
        return;
    }

    // Area Mode
    if (self.isDragging) {
        NSRect sel = [self currentSelectionRect];
        if (sel.size.width > 1 && sel.size.height > 1 && self.frozenImage) {
            [self.frozenImage drawInRect:sel fromRect:sel operation:NSCompositingOperationCopy fraction:1.0];
            [[NSColor colorWithWhite:1.0 alpha:0.92] setStroke];
            NSBezierPath *box = [NSBezierPath bezierPathWithRect:NSInsetRect(sel, 0.5, 0.5)];
            box.lineWidth = 1.25;
            [box stroke];

            NSString *dim = [NSString stringWithFormat:@"%ld × %ld", (long)llround(sel.size.width), (long)llround(sel.size.height)];
            [self drawPillText:dim atPoint:NSMakePoint(sel.origin.x, NSMaxY(sel) + 8.0)];
        }
    } else if ([BSAppSettings shared].showCrosshair) {
        // Hairline full-screen crosshair guides
        NSBezierPath *ch = [NSBezierPath bezierPath];
        [ch moveToPoint:NSMakePoint(0, round(self.mousePt.y) + 0.5)];
        [ch lineToPoint:NSMakePoint(self.bounds.size.width, round(self.mousePt.y) + 0.5)];
        [ch moveToPoint:NSMakePoint(round(self.mousePt.x) + 0.5, 0)];
        [ch lineToPoint:NSMakePoint(round(self.mousePt.x) + 0.5, self.bounds.size.height)];
        [[NSColor colorWithWhite:1.0 alpha:0.55] setStroke];
        ch.lineWidth = 1.0;
        [ch stroke];

        NSString *hint = self.pickableWindows.count > 0
            ? [NSString stringWithFormat:@"%ld, %ld  •  Drag to capture  •  Space: Window",
               (long)llround(self.mousePt.x), (long)llround(self.bounds.size.height - self.mousePt.y)]
            : [NSString stringWithFormat:@"%ld, %ld  •  Drag to capture",
               (long)llround(self.mousePt.x), (long)llround(self.bounds.size.height - self.mousePt.y)];
        [self drawPillText:hint atPoint:NSMakePoint(self.mousePt.x + 16, self.mousePt.y - 34)];
    }
}

@end

static void bs_launch_overlay(BSOverlayMode initialMode,
                              void (^onArea)(NSRect screenRect, NSImage *cropped, CGFloat scale),
                              void (^onWindow)(SCWindow *win, NSScreen *screen)) {
    NSScreen *mouseScreen = bs_screen_for_mouse();
    if (!mouseScreen) return;

    [SCShareableContent getShareableContentExcludingDesktopWindows:NO
                                               onScreenWindowsOnly:YES
                                                 completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
        if (error || !content) {
            bs_check_capture_error(error);
            return;
        }
        pid_t myPID = getpid();
        NSMutableArray<SCWindow *> *pickable = [NSMutableArray array];
        for (SCWindow *w in content.windows) {
            if (w.owningApplication.processID == myPID) continue;
            if (w.windowLayer != 0) continue;
            if (w.frame.size.width < 40 || w.frame.size.height < 40) continue;
            if (!w.isOnScreen) continue;
            [pickable addObject:w];
        }

        bs_sck_capture_display(mouseScreen, ^(CGImageRef _Nullable cgImg, CGFloat scale) {
            if (!cgImg) return;
            bs_dismiss_all_overlays();
            if (!gActiveOverlays) gActiveOverlays = [NSMutableArray array];

            BSSelectionOverlayPanel *panel = [[BSSelectionOverlayPanel alloc]
                initWithContentRect:mouseScreen.frame
                          styleMask:NSWindowStyleMaskBorderless
                            backing:NSBackingStoreBuffered
                              defer:NO];
            panel.level = NSScreenSaverWindowLevel;
            panel.opaque = YES;
            panel.hasShadow = NO;
            panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;

            BSSelectionOverlayView *view = [[BSSelectionOverlayView alloc] initWithFrame:NSMakeRect(0, 0, mouseScreen.frame.size.width, mouseScreen.frame.size.height)];
            view.frozenCG = CGImageRetain(cgImg);
            view.frozenImage = bs_nsimage_from_cgimage(cgImg, scale);
            view.backingScale = scale;
            view.targetScreen = mouseScreen;
            view.mode = initialMode;
            view.pickableWindows = pickable;
            NSPoint globalMouse = [NSEvent mouseLocation];
            view.mousePt = NSMakePoint(globalMouse.x - mouseScreen.frame.origin.x,
                                       globalMouse.y - mouseScreen.frame.origin.y);
            if (initialMode == BSOverlayModeWindow) {
                [view updateHoveredWindowAt:view.mousePt];
            }
            view.onAreaSelected = ^(NSRect localRect, NSImage *croppedImage, CGFloat sc) {
                NSRect globalR = NSMakeRect(mouseScreen.frame.origin.x + localRect.origin.x,
                                            mouseScreen.frame.origin.y + localRect.origin.y,
                                            localRect.size.width,
                                            localRect.size.height);
                if (onArea) onArea(globalR, croppedImage, sc);
            };
            view.onWindowSelected = onWindow;
            view.onCancel = ^{};

            panel.contentView = view;
            panel.overlayView = view;
            [gActiveOverlays addObject:panel];

            [NSApp activateIgnoringOtherApps:YES];
            [panel makeKeyAndOrderFront:nil];
            [panel makeFirstResponder:view];
            [[NSCursor crosshairCursor] set];
        });
    }];
}

// ============================================================================
// Public Capture Actions
// ============================================================================

void bs_capture_fullscreen(void) {
    NSScreen *scr = bs_screen_for_mouse();
    bs_sck_capture_display(scr, ^(CGImageRef _Nullable cgImg, CGFloat scale) {
        if (!cgImg) return;
        BSAppSettings *cfg = [BSAppSettings shared];
        NSImage *img = ([cfg.windowBg isEqualToString:@"wallpaper"] || [cfg.windowBg isEqualToString:@"solid"])
            ? bs_compose_window_image(cgImg, scale, scr)
            : bs_nsimage_from_cgimage(cgImg, scale);
        bs_app_handle_captured_image(img, scale, NO);
    });
}

void bs_capture_area(void) {
    bs_launch_overlay(BSOverlayModeArea,
                      ^(NSRect screenRect, NSImage *cropped, CGFloat scale) {
                          bs_app_handle_captured_image(cropped, scale, YES);
                      },
                      ^(SCWindow *win, NSScreen *screen) {
                          bs_sck_capture_window(win, screen, ^(NSImage * _Nullable img, CGFloat scale) {
                              if (img) bs_app_handle_captured_image(img, scale, NO);
                          });
                      });
}

void bs_capture_area_for_callback(void (^completion)(NSImage *image, CGFloat scale)) {
    bs_launch_overlay(BSOverlayModeArea,
                      ^(NSRect screenRect, NSImage *cropped, CGFloat scale) {
                          if (completion) completion(cropped, scale);
                      },
                      ^(SCWindow *win, NSScreen *screen) {
                          bs_sck_capture_window(win, screen, completion);
                      });
}

void bs_capture_repeat_area(void) {
    if (!gHasLastArea) {
        bs_capture_area();
        return;
    }
    NSScreen *target = [NSScreen mainScreen];
    for (NSScreen *s in [NSScreen screens]) {
        if (bs_display_id_for_screen(s) == gLastAreaDisplayID) {
            target = s;
            break;
        }
    }
    bs_sck_capture_display(target, ^(CGImageRef _Nullable cgImg, CGFloat scale) {
        if (!cgImg) return;
        NSRect sf = target.frame;
        NSRect local = NSMakeRect(gLastAreaScreenRect.origin.x - sf.origin.x,
                                  gLastAreaScreenRect.origin.y - sf.origin.y,
                                  gLastAreaScreenRect.size.width,
                                  gLastAreaScreenRect.size.height);
        CGRect cgCrop = CGRectMake(round(local.origin.x * scale),
                                   round((sf.size.height - (local.origin.y + local.size.height)) * scale),
                                   round(local.size.width * scale),
                                   round(local.size.height * scale));
        CGImageRef croppedCG = CGImageCreateWithImageInRect(cgImg, cgCrop);
        NSImage *img = bs_nsimage_from_cgimage(croppedCG, scale);
        if (croppedCG) CGImageRelease(croppedCG);
        if (img) bs_app_handle_captured_image(img, scale, YES);
    });
}

void bs_capture_any_window(void) {
    bs_launch_overlay(BSOverlayModeWindow,
                      ^(NSRect screenRect, NSImage *cropped, CGFloat scale) {
                          bs_app_handle_captured_image(cropped, scale, YES);
                      },
                      ^(SCWindow *win, NSScreen *screen) {
                          bs_sck_capture_window(win, screen, ^(NSImage * _Nullable img, CGFloat scale) {
                              if (img) bs_app_handle_captured_image(img, scale, NO);
                          });
                      });
}

void bs_capture_active_window(void) {
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    pid_t myPID = getpid();
    pid_t targetPID = (front && front.processIdentifier != myPID) ? front.processIdentifier : -1;

    [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                               onScreenWindowsOnly:YES
                                                 completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
        if (error || !content) {
            bs_check_capture_error(error);
            return;
        }
        SCWindow *best = nil;
        for (SCWindow *w in content.windows) {
            if (w.owningApplication.processID == myPID) continue;
            if (w.windowLayer != 0 || !w.isOnScreen) continue;
            if (w.frame.size.width < 60 || w.frame.size.height < 60) continue;
            if (targetPID > 0 && w.owningApplication.processID == targetPID) {
                best = w;
                break;
            }
            if (!best) best = w;
        }
        if (!best) {
            dispatch_async(dispatch_get_main_queue(), ^{
                bs_app_show_toast(@"No Active Window", @"Could not find an on-screen window to capture");
            });
            return;
        }
        NSScreen *scr = bs_screen_for_mouse();
        bs_sck_capture_window(best, scr, ^(NSImage * _Nullable img, CGFloat scale) {
            if (img) bs_app_handle_captured_image(img, scale, NO);
        });
    }];
}

// ============================================================================
// Scrolling Screenshot (with Blood Core Vertical Overlap Stitcher!)
// ============================================================================

@interface BSScrollSession : NSObject
@property (nonatomic, assign) NSRect globalRect;
@property (nonatomic, strong) NSScreen *screen;
@property (nonatomic, assign) CGFloat scale;
@property (nonatomic, strong) NSPanel *framePanel;
@property (nonatomic, strong) NSPanel *hudPanel;
@property (nonatomic, strong) NSTextField *hudLabel;
@property (nonatomic, strong) NSMutableData *stitchedRGBA;
@property (nonatomic, strong) NSData *lastFrameRGBA;
@property (nonatomic, assign) uint32_t widthPx;
@property (nonatomic, assign) uint32_t lastFrameHeightPx;
@property (nonatomic, assign) uint32_t totalHeightPx;
@property (nonatomic, assign) NSInteger stallCount;
@property (nonatomic, assign) BOOL stopped;
@property (nonatomic, strong) id keyMonitor;
@end

static BSScrollSession *gScrollSession = nil;

@implementation BSScrollSession

- (NSData *)rgbaFromCGImage:(CGImageRef)img outW:(uint32_t *)outW outH:(uint32_t *)outH {
    if (!img) return nil;
    uint32_t w = (uint32_t)CGImageGetWidth(img);
    uint32_t h = (uint32_t)CGImageGetHeight(img);
    if (w == 0 || h == 0) return nil;
    NSMutableData *buf = [NSMutableData dataWithLength:(NSUInteger)w * h * 4];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf.mutableBytes, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    *outW = w;
    *outH = h;
    return buf;
}

- (void)finishAndOpen {
    if (self.stopped) return;
    self.stopped = YES;
    if (self.keyMonitor) {
        [NSEvent removeMonitor:self.keyMonitor];
        self.keyMonitor = nil;
    }
    [self.framePanel orderOut:nil];
    [self.hudPanel orderOut:nil];
    self.framePanel = nil;
    self.hudPanel = nil;

    if (self.widthPx > 0 && self.totalHeightPx > 0 && self.stitchedRGBA.length >= (NSUInteger)self.widthPx * self.totalHeightPx * 4) {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)self.stitchedRGBA);
        CGImageRef cg = CGImageCreate(self.widthPx, self.totalHeightPx, 8, 32, self.widthPx * 4, cs,
                                      kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big,
                                      prov, NULL, false, kCGRenderingIntentDefault);
        NSImage *finalImg = bs_nsimage_from_cgimage(cg, self.scale);
        if (cg) CGImageRelease(cg);
        CGDataProviderRelease(prov);
        CGColorSpaceRelease(cs);
        gScrollSession = nil;
        if (finalImg) {
            bs_app_handle_captured_image(finalImg, self.scale, NO);
        }
    } else {
        gScrollSession = nil;
    }
}

- (void)stopClicked:(id)sender {
    [self finishAndOpen];
}

- (void)sendScrollWheelStep {
    // Move virtual scroll wheel event to the center of the selected region
    NSScreen *primary = [NSScreen screens].firstObject;
    CGFloat primaryH = primary ? primary.frame.size.height : 900.0;
    CGFloat cx = NSMidX(self.globalRect);
    CGFloat cy = primaryH - NSMidY(self.globalRect);
    CGPoint cgPt = CGPointMake(cx, cy);

    CGEventRef moveEv = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, cgPt, kCGMouseButtonLeft);
    if (moveEv) {
        CGEventPost(kCGHIDEventTap, moveEv);
        CFRelease(moveEv);
    }

    // Negative wheel delta scrolls down on macOS
    int32_t pixelsPerTick = (int32_t)fmax(120, fmin(420, self.globalRect.size.height * 0.45));
    CGEventRef scrollEv = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, -pixelsPerTick);
    if (scrollEv) {
        CGEventSetLocation(scrollEv, cgPt);
        CGEventPost(kCGHIDEventTap, scrollEv);
        CFRelease(scrollEv);
    }
}

- (void)stepCapture {
    if (self.stopped) return;
    BSAppSettings *cfg = [BSAppSettings shared];
    uint32_t maxH = (uint32_t)(cfg.scrollMaxHeight * self.scale);

    bs_sck_capture_display(self.screen, ^(CGImageRef _Nullable cgImg, CGFloat scale) {
        if (self.stopped || !cgImg) return;
        NSRect sf = self.screen.frame;
        NSRect local = NSMakeRect(self.globalRect.origin.x - sf.origin.x,
                                  self.globalRect.origin.y - sf.origin.y,
                                  self.globalRect.size.width,
                                  self.globalRect.size.height);
        CGRect cgCrop = CGRectMake(round(local.origin.x * scale),
                                   round((sf.size.height - (local.origin.y + local.size.height)) * scale),
                                   round(local.size.width * scale),
                                   round(local.size.height * scale));
        CGImageRef cropped = CGImageCreateWithImageInRect(cgImg, cgCrop);
        uint32_t fw = 0, fh = 0;
        NSData *rgba = [self rgbaFromCGImage:cropped outW:&fw outH:&fh];
        if (cropped) CGImageRelease(cropped);
        if (!rgba || fw == 0 || fh == 0) {
            [self finishAndOpen];
            return;
        }

        if (!self.lastFrameRGBA) {
            self.widthPx = fw;
            self.lastFrameHeightPx = fh;
            self.totalHeightPx = fh;
            self.stitchedRGBA = [NSMutableData dataWithData:rgba];
            self.lastFrameRGBA = rgba;
        } else if (fw == self.widthPx) {
            // Ask Blood core engine for exact vertical overlap in pixels!
            uint32_t overlap = bs_core_find_scroll_overlap(
                (const uint8_t *)self.lastFrameRGBA.bytes, self.lastFrameRGBA.length,
                (const uint8_t *)rgba.bytes, rgba.length,
                fw, self.lastFrameHeightPx, fh);
            if (overlap >= fh - 2) {
                self.stallCount++;
            } else {
                self.stallCount = 0;
                uint32_t newRows = (overlap > 0 && overlap < fh) ? (fh - overlap) : fh;
                if (self.totalHeightPx + newRows > maxH) {
                    newRows = maxH > self.totalHeightPx ? (maxH - self.totalHeightPx) : 0;
                }
                if (newRows > 0) {
                    size_t startOffset = (size_t)(fh - newRows) * fw * 4;
                    size_t appendBytes = (size_t)newRows * fw * 4;
                    [self.stitchedRGBA appendBytes:((const uint8_t *)rgba.bytes) + startOffset length:appendBytes];
                    self.totalHeightPx += newRows;
                }
                self.lastFrameRGBA = rgba;
                self.lastFrameHeightPx = fh;
            }
        }

        self.hudLabel.stringValue = [NSString stringWithFormat:@"Scrolling  •  %u px  •  Esc or Stop to finish",
                                     (unsigned int)(self.totalHeightPx / fmax(1.0, self.scale))];

        if (self.stallCount >= 2 || self.totalHeightPx >= maxH) {
            [self finishAndOpen];
            return;
        }

        [self sendScrollWheelStep];
        double delaySec = 0.55 - ((double)cfg.scrollSpeed / 100.0) * 0.35; // 0.20s .. 0.55s
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySec * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self stepCapture];
        });
    });
}

@end

void bs_capture_scrolling(void) {
    bs_launch_overlay(BSOverlayModeArea,
                      ^(NSRect screenRect, NSImage *cropped, CGFloat scale) {
        NSScreen *scr = bs_screen_for_mouse();
        BSScrollSession *sess = [[BSScrollSession alloc] init];
        sess.globalRect = screenRect;
        sess.screen = scr;
        sess.scale = scale;
        gScrollSession = sess;

        // Floating HUD control bar above region
        NSRect hudFrame = NSMakeRect(NSMidX(screenRect) - 185, NSMaxY(screenRect) + 12, 370, 42);
        if (NSMaxY(hudFrame) > NSMaxY(scr.visibleFrame)) {
            hudFrame.origin.y = NSMaxY(scr.visibleFrame) - 54;
        }
        NSPanel *hud = [[NSPanel alloc] initWithContentRect:hudFrame
                                                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        hud.level = NSStatusWindowLevel + 4;
        hud.opaque = NO;
        hud.backgroundColor = [NSColor clearColor];
        hud.hasShadow = YES;

        NSVisualEffectView *vev = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 370, 42)];
        vev.material = NSVisualEffectMaterialHUDWindow;
        vev.state = NSVisualEffectStateActive;
        vev.wantsLayer = YES;
        vev.layer.cornerRadius = 12.0;
        vev.layer.masksToBounds = YES;
        hud.contentView = vev;

        NSTextField *lbl = [NSTextField labelWithString:@"Scrolling… Esc or Stop to finish"];
        lbl.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
        lbl.frame = NSMakeRect(14, 12, 275, 18);
        [vev addSubview:lbl];
        sess.hudLabel = lbl;

        NSButton *stopBtn = [NSButton buttonWithTitle:@"Stop" target:sess action:@selector(stopClicked:)];
        stopBtn.bezelStyle = NSBezelStyleRounded;
        stopBtn.frame = NSMakeRect(298, 7, 60, 28);
        [vev addSubview:stopBtn];
        sess.hudPanel = hud;
        [hud orderFrontRegardless];

        sess.keyMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^(NSEvent *ev) {
            if (ev.keyCode == kVK_Escape) {
                [sess finishAndOpen];
            }
        }];

        // Kick off scrolling capture after brief settle
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [sess stepCapture];
        });
    }, ^(SCWindow *win, NSScreen *screen) {
        bs_capture_scrolling();
    });
}

// ============================================================================
// Instant Text & QR Code Recognition (Apple Vision Framework)
// ============================================================================

void bs_capture_ocr_qr(void) {
    bs_capture_area_for_callback(^(NSImage * _Nullable image, CGFloat scale) {
        if (!image) return;
        CGImageRef cgImg = [image CGImageForProposedRect:NULL context:nil hints:nil];
        if (!cgImg) return;
        CGImageRetain(cgImg);

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cgImg options:@{}];

            __block NSMutableArray<NSString *> *qrStrings = [NSMutableArray array];
            __block NSMutableArray<NSString *> *textLines = [NSMutableArray array];

            VNDetectBarcodesRequest *qrReq = [[VNDetectBarcodesRequest alloc] initWithCompletionHandler:^(VNRequest *req, NSError *err) {
                for (VNBarcodeObservation *obs in req.results) {
                    if (obs.payloadStringValue.length > 0) {
                        [qrStrings addObject:obs.payloadStringValue];
                    }
                }
            }];

            VNRecognizeTextRequest *textReq = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:^(VNRequest *req, NSError *err) {
                for (VNRecognizedTextObservation *obs in req.results) {
                    VNRecognizedText *top = [obs topCandidates:1].firstObject;
                    if (top.string.length > 0) {
                        [textLines addObject:top.string];
                    }
                }
            }];
            textReq.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
            textReq.usesLanguageCorrection = YES;

            [handler performRequests:@[qrReq, textReq] error:nil];
            CGImageRelease(cgImg);

            NSString *result = nil;
            NSString *title = @"Recognized Text Copied";
            if (qrStrings.count > 0) {
                result = [qrStrings componentsJoinedByString:@"\n"];
                title = @"QR / Barcode Copied";
            } else if (textLines.count > 0) {
                result = [textLines componentsJoinedByString:@"\n"];
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                if (result.length > 0) {
                    NSPasteboard *pb = [NSPasteboard generalPasteboard];
                    [pb clearContents];
                    [pb setString:result forType:NSPasteboardTypeString];
                    NSString *preview = [[result stringByReplacingOccurrencesOfString:@"\n" withString:@" "]
                                         substringToIndex:MIN(result.length, (NSUInteger)64)];
                    bs_app_show_toast(title, preview);
                } else {
                    bs_app_show_toast(@"No Text or QR Found", @"Try selecting a clearer region");
                }
            });
        });
    });
}
