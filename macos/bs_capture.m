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
// Window Background Compositing (Backed by Pure Blood Wallpaper Cache & Engine!)
// ============================================================================

static uint64_t bs_wp_cache_handle(void) {
    static uint64_t gHandle = 0;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gHandle = bs_core_wp_cache_init();
    });
    return gHandle;
}

static void bs_ensure_wallpaper_cached(NSScreen *screen) {
    uint64_t handle = bs_wp_cache_handle();
    if (handle == 0) return;

    NSScreen *scr = screen ?: ([NSScreen mainScreen] ?: [NSScreen screens].firstObject);
    NSURL *url = [[NSWorkspace sharedWorkspace] desktopImageURLForScreen:scr];
    if (!url || !url.path) return;

    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:url.path error:nil];
    NSDate *mtime = attrs[NSFileModificationDate];
    NSString *cacheKey = [NSString stringWithFormat:@"%@:%.0f", url.path, mtime ? [mtime timeIntervalSince1970] : 0.0];
    NSData *keyData = [cacheKey dataUsingEncoding:NSUTF8StringEncoding];
    if (bs_core_wp_cache_matches(handle, (const uint8_t *)keyData.bytes, (size_t)keyData.length) != 0) {
        return; // Cache hit in pure Blood memory! Zero disk I/O!
    }

    // Decode wallpaper ONCE capped to display pixel resolution via ImageIO
    CGFloat sc = scr ? fmax(1.0, scr.backingScaleFactor) : 2.0;
    CGFloat maxDim = scr ? fmax(scr.frame.size.width * sc, scr.frame.size.height * sc) : 3024.0;
    CGImageRef wpCG = NULL;
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (src) {
        NSDictionary *opts = @{
            (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @((NSInteger)ceil(maxDim)),
            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
        };
        wpCG = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
        CFRelease(src);
    }
    if (!wpCG) return;

    uint32_t w = (uint32_t)CGImageGetWidth(wpCG);
    uint32_t h = (uint32_t)CGImageGetHeight(wpCG);
    if (w > 0 && h > 0) {
        size_t len = (size_t)w * (size_t)h * 4;
        uint8_t *rgba = (uint8_t *)malloc(len);
        if (rgba) {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(rgba, w, h, 8, (size_t)w * 4, cs,
                                                     kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
            if (ctx) {
                CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), wpCG);
                bs_core_wp_cache_set(handle, (const uint8_t *)keyData.bytes, (size_t)keyData.length, w, h, rgba, len);
                CGContextRelease(ctx);
            }
            CGColorSpaceRelease(cs);
            free(rgba);
        }
    }
    CGImageRelease(wpCG);
}

static NSImage *bs_compose_window_image(CGImageRef winCG, CGFloat scale, NSScreen *screen) {
    if (!winCG) return nil;
    BSAppSettings *cfg = [BSAppSettings shared];
    NSString *mode = cfg.windowBg ?: @"wallpaper";

    CGFloat s = fmax(1.0, scale);
    uint32_t winPxW = (uint32_t)CGImageGetWidth(winCG);
    uint32_t winPxH = (uint32_t)CGImageGetHeight(winCG);
    if (winPxW == 0 || winPxH == 0) return nil;

    if ([mode isEqualToString:@"trim"] || [mode isEqualToString:@"transparent"]) {
        return bs_nsimage_from_cgimage(winCG, s);
    }

    CGFloat winW = winPxW / s;
    CGFloat winH = winPxH / s;
    CGFloat padXPt = fmax(42.0, fmin(76.0, winW * 0.048));
    CGFloat padYPt = fmax(38.0, fmin(68.0, winH * 0.052));
    uint32_t padX = (uint32_t)llround(padXPt * s);
    uint32_t padY = (uint32_t)llround(padYPt * s);
    uint32_t radiusPx = (uint32_t)llround(12.0 * s);
    uint32_t outPxW = winPxW + padX * 2;
    uint32_t outPxH = winPxH + padY * 2;
    CGSize canvasSize = CGSizeMake(outPxW / s, outPxH / s);

    // Extract premultiplied RGBA pixels of the captured window
    size_t winLen = (size_t)winPxW * (size_t)winPxH * 4;
    uint8_t *winRGBA = (uint8_t *)malloc(winLen);
    if (!winRGBA) return bs_nsimage_from_cgimage(winCG, s);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef wctx = CGBitmapContextCreate(winRGBA, winPxW, winPxH, 8, (size_t)winPxW * 4, cs,
                                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    if (wctx) {
        CGContextDrawImage(wctx, CGRectMake(0, 0, winPxW, winPxH), winCG);
        CGContextRelease(wctx);
    }
    CGColorSpaceRelease(cs);

    BOOL useSolid = [mode isEqualToString:@"solid"];
    uint8_t sr = 45, sg = 49, sb = 56;
    if (useSolid) {
        NSColor *scol = [[cfg solidBgColor] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
        if (scol) {
            sr = (uint8_t)lrint(fmax(0.0, fmin(1.0, scol.redComponent)) * 255.0);
            sg = (uint8_t)lrint(fmax(0.0, fmin(1.0, scol.greenComponent)) * 255.0);
            sb = (uint8_t)lrint(fmax(0.0, fmin(1.0, scol.blueComponent)) * 255.0);
        }
    } else {
        bs_ensure_wallpaper_cached(screen);
    }

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:(NSInteger)outPxW
                      pixelsHigh:(NSInteger)outPxH
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:(NSInteger)outPxW * 4
                    bitsPerPixel:32];
    rep.size = canvasSize;

    size_t outLen = (size_t)outPxW * (size_t)outPxH * 4;
    int32_t ok = bs_core_wp_compose(
        bs_wp_cache_handle(),
        useSolid ? 1 : 0, sr, sg, sb,
        winRGBA, winLen, winPxW, winPxH,
        padX, padY, radiusPx,
        rep.bitmapData, outLen);
    free(winRGBA);

    if (!ok) return bs_nsimage_from_cgimage(winCG, s);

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
