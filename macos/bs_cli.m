#import "lancet_bridge.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <Vision/Vision.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdio.h>

// ============================================================================
// RunLoop Pump & Live Window / Full-Desktop Retina Renderer
// ============================================================================

static void bs_cli_pump(NSTimeInterval secs) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:secs];
    [[NSRunLoop currentRunLoop] runUntilDate:until];
}

static NSBitmapImageRep *bs_render_view_retina(NSView *view, CGFloat scale) {
    if (!view || view.bounds.size.width <= 0 || view.bounds.size.height <= 0) return nil;
    [view layoutSubtreeIfNeeded];
    [view displayIfNeeded];
    CGSize pt = view.bounds.size;
    NSInteger pxW = MAX(1, (NSInteger)llround(pt.width * scale));
    NSInteger pxH = MAX(1, (NSInteger)llround(pt.height * scale));
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:pxW pixelsHigh:pxH bitsPerSample:8
                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:pxW * 4 bitsPerPixel:32];
    rep.size = pt;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}

static void bs_draw_window_card(NSWindow *win, NSRect drawRect, CGFloat radius, CGFloat scale, BOOL drawShadow) {
    NSView *frameView = win.contentView.superview ?: win.contentView;
    NSBitmapImageRep *rep = bs_render_view_retina(frameView, scale);
    if (!rep) return;

    if (drawShadow) {
        [NSGraphicsContext saveGraphicsState];
        NSShadow *sh = [[NSShadow alloc] init];
        sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.52];
        sh.shadowBlurRadius = 32.0;
        sh.shadowOffset = NSMakeSize(0, -12.0);
        [sh set];
        [[NSColor colorWithWhite:0.12 alpha:1.0] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:drawRect xRadius:radius yRadius:radius] fill];
        [NSGraphicsContext restoreGraphicsState];
    }
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:drawRect xRadius:radius yRadius:radius] addClip];
    [rep drawInRect:drawRect];
    [NSGraphicsContext restoreGraphicsState];

    [[NSColor colorWithWhite:1.0 alpha:0.14] setStroke];
    NSBezierPath *hair = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(drawRect, 0.5, 0.5) xRadius:radius yRadius:radius];
    hair.lineWidth = 1.0;
    [hair stroke];
}

static NSImage *bs_render_window_only(NSWindow *win, CGFloat scale) {
    if (!win) return nil;
    CGSize sz = win.frame.size;
    NSInteger pxW = MAX(1, (NSInteger)llround(sz.width * scale));
    NSInteger pxH = MAX(1, (NSInteger)llround(sz.height * scale));
    NSBitmapImageRep *canvas = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:pxW pixelsHigh:pxH bitsPerSample:8
                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:pxW * 4 bitsPerPixel:32];
    canvas.size = sz;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:canvas]];
    bs_draw_window_card(win, NSMakeRect(0, 0, sz.width, sz.height), 12.0, scale, NO);
    [NSGraphicsContext restoreGraphicsState];
    NSImage *out = [[NSImage alloc] initWithSize:sz];
    [out addRepresentation:canvas];
    return out;
}

// ============================================================================
// Sync ScreenCaptureKit Helpers (Zero-Poll Dispatch Semaphore Wakeup!)
// ============================================================================

static SCShareableContent *bs_cli_get_shareable(NSError **outErr) {
    __block SCShareableContent *result = nil;
    __block NSError *capErr = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO
                                               onScreenWindowsOnly:YES
                                                 completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
        result = content; capErr = error;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)));
    if (outErr) *outErr = capErr;
    return result;
}

static CGImageRef bs_cli_capture_filter(SCContentFilter *filter, size_t pxW, size_t pxH, BOOL ignoreShadow, NSError **outErr) {
    __block CGImageRef outCG = NULL;
    __block NSError *capErr = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    SCStreamConfiguration *scfg = [[SCStreamConfiguration alloc] init];
    scfg.width = pxW; scfg.height = pxH; scfg.showsCursor = NO;
    scfg.ignoreShadowsSingleWindow = ignoreShadow;
    [SCScreenshotManager captureImageWithFilter:filter
                                  configuration:scfg
                              completionHandler:^(CGImageRef _Nullable image, NSError * _Nullable err) {
        if (image) outCG = CGImageRetain(image);
        capErr = err;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)));
    if (outErr) *outErr = capErr;
    return outCG;
}

static void bs_draw_menubar_tooltip_preview(CGSize outPt, NSString *label, BOOL isCopied) {
    // Draw the tiny Lancet tooltip pill anchored neatly right below the menu bar icon!
    NSSize ts = [label sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium]}];
    CGFloat w = ceil(ts.width) + 34.0;
    CGFloat h = 25.0;
    CGFloat x = outPt.width - 214.0 - w * 0.5;
    CGFloat y = outPt.height - 26.0 - h - 5.0;
    NSRect pillR = NSMakeRect(x, y, w, h);

    [NSGraphicsContext saveGraphicsState];
    NSShadow *sh = [[NSShadow alloc] init];
    sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.42];
    sh.shadowBlurRadius = 12.0;
    sh.shadowOffset = NSMakeSize(0, -4.0);
    [sh set];
    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:pillR xRadius:h * 0.5 yRadius:h * 0.5];
    [[NSColor colorWithSRGBRed:0.115 green:0.115 blue:0.132 alpha:0.96] setFill];
    [pill fill];
    [NSGraphicsContext restoreGraphicsState];

    [[NSColor colorWithWhite:1.0 alpha:0.18] setStroke];
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(pillR, 0.5, 0.5) xRadius:h * 0.5 yRadius:h * 0.5];
    border.lineWidth = 0.85;
    [border stroke];

    NSColor *accent = isCopied
        ? [NSColor colorWithSRGBRed:0.25 green:0.84 blue:0.54 alpha:1.0]
        : [NSColor colorWithSRGBRed:1.00 green:0.34 blue:0.30 alpha:1.0];
    [accent setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x + 10.5, y + floor((h - 7.0) * 0.5), 7.0, 7.0)] fill];

    [label drawAtPoint:NSMakePoint(x + 22.5, y + floor((h - ts.height) * 0.5) + 0.5)
        withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:0.95 alpha:1.0]
        }];
}

static NSImage *bs_capture_full_desktop_with_windows(NSArray<NSWindow *> *openWindows, CGFloat scale, NSString *menuPillLabel) {
    NSScreen *scr = [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
    NSRect sf = scr ? scr.frame : NSMakeRect(0, 0, 1512, 982);
    CGSize outPt = sf.size;
    NSInteger pxW = MAX(1, (NSInteger)llround(outPt.width * scale));
    NSInteger pxH = MAX(1, (NSInteger)llround(outPt.height * scale));

    // Grab the REAL live macOS display (excluding our own process windows)
    NSImage *realDesktop = nil;
    NSError *err = nil;
    SCShareableContent *content = bs_cli_get_shareable(&err);
    if (content && content.displays.count > 0) {
        SCDisplay *disp = content.displays.firstObject;
        pid_t myPID = getpid();
        NSMutableArray<SCWindow *> *excl = [NSMutableArray array];
        for (SCWindow *w in content.windows) {
            if (w.owningApplication.processID == myPID) [excl addObject:w];
        }
        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:disp excludingWindows:excl];
        CGImageRef fullCG = bs_cli_capture_filter(filter, (size_t)llround(disp.width * scale),
                                                  (size_t)llround(disp.height * scale), NO, &err);
        if (fullCG) {
            realDesktop = [[NSImage alloc] initWithCGImage:fullCG size:outPt];
            CGImageRelease(fullCG);
        }
    }

    NSBitmapImageRep *canvas = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:pxW pixelsHigh:pxH bitsPerSample:8
                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:pxW * 4 bitsPerPixel:32];
    canvas.size = outPt;

    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:canvas];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [NSGraphicsContext setCurrentContext:ctx];

    if (realDesktop) {
        [realDesktop drawInRect:NSMakeRect(0, 0, outPt.width, outPt.height)
                       fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
    } else {
        NSURL *wpURL = [[NSWorkspace sharedWorkspace] desktopImageURLForScreen:scr];
        NSImage *wp = wpURL ? [[NSImage alloc] initWithContentsOfURL:wpURL] : nil;
        if (wp && wp.size.width > 0 && wp.size.height > 0) {
            CGFloat fill = fmax(outPt.width / wp.size.width, outPt.height / wp.size.height);
            CGFloat dw = wp.size.width * fill, dh = wp.size.height * fill;
            [wp drawInRect:NSMakeRect((outPt.width - dw) * 0.5, (outPt.height - dh) * 0.5, dw, dh)
                  fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
        }
    }

    for (NSWindow *w in openWindows) {
        if (!w || !w.isVisible) continue;
        NSRect wf = w.frame;
        NSRect drawR = NSMakeRect(wf.origin.x - sf.origin.x, wf.origin.y - sf.origin.y, wf.size.width, wf.size.height);
        bs_draw_window_card(w, drawR, 13.0, scale, YES);
    }

    if (menuPillLabel.length > 0) {
        bs_draw_menubar_tooltip_preview(outPt, menuPillLabel, [menuPillLabel.lowercaseString containsString:@"cop"]);
    }

    [NSGraphicsContext restoreGraphicsState];
    NSImage *out = [[NSImage alloc] initWithSize:outPt];
    [out addRepresentation:canvas];
    return out;
}

static void bs_cli_append_json(NSMutableString *outBuf, id obj) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:obj options:NSJSONWritingPrettyPrinted error:nil];
    if (d) {
        NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        if (s) {
            [outBuf appendString:s];
            [outBuf appendString:@"\n"];
        }
    }
}

static void bs_cli_print_json(id obj) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:obj options:NSJSONWritingPrettyPrinted error:nil];
    if (d) { fwrite(d.bytes, 1, d.length, stdout); fputc('\n', stdout); fflush(stdout); }
}

static int32_t bs_cli_emit_image(NSImage *img, CGFloat scale, NSDictionary *req, BOOL inDaemon, NSMutableString *outBuf) {
    if (!img) return 1;
    NSString *outPath = req[@"out_path"];
    BOOL wantCopy = [req[@"copy"] boolValue];
    BOOL wantOpen = [req[@"open_editor"] boolValue];
    BOOL wantJson = [req[@"json_out"] boolValue];

    if (wantCopy) {
        if ([NSThread isMainThread]) {
            bs_app_copy_image_to_clipboard(img, scale);
        } else {
            dispatch_sync(dispatch_get_main_queue(), ^{
                bs_app_copy_image_to_clipboard(img, scale);
            });
        }
    }

    NSString *savedPath = nil;
    if (outPath.length > 0) {
        savedPath = bs_app_save_image_to_disk(img, scale, outPath);
        if (!savedPath) {
            [outBuf appendFormat:@"lancet: failed to write %@\n", outPath];
            return 1;
        }
    } else if (!wantCopy && !wantOpen) {
        savedPath = bs_app_save_image_to_disk(img, scale, nil);
    }

    if (wantJson) {
        bs_cli_append_json(outBuf, @{
            @"ok": @YES, @"path": savedPath ?: @"", @"copied": @(wantCopy),
            @"width_pt": @(llround(img.size.width)), @"height_pt": @(llround(img.size.height)), @"scale": @(scale)
        });
    } else if (savedPath.length > 0) {
        [outBuf appendFormat:@"%@\n", savedPath];
    }

    if (wantOpen) {
        if (inDaemon) {
            dispatch_async(dispatch_get_main_queue(), ^{
                bs_editor_open_image(img, scale);
            });
        } else {
            [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
            bs_editor_open_image(img, scale);
            [NSApp run];
        }
    }
    return 0;
}

// ============================================================================
// CLI Full-Page Scrolling Capture (Stitched with Blood Core Engine!)
// ============================================================================

static NSData *bs_rgba_from_cg(CGImageRef img, uint32_t *outW, uint32_t *outH) {
    if (!img) return nil;
    uint32_t w = (uint32_t)CGImageGetWidth(img), h = (uint32_t)CGImageGetHeight(img);
    if (w == 0 || h == 0) return nil;
    NSMutableData *buf = [NSMutableData dataWithLength:(NSUInteger)w * h * 4];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf.mutableBytes, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    CGContextRelease(ctx); CGColorSpaceRelease(cs);
    *outW = w; *outH = h;
    return buf;
}

static int32_t bs_cli_run_scrolling(NSDictionary *req, BOOL inDaemon, NSMutableString *outBuf) {
    NSError *err = nil;
    SCShareableContent *content = bs_cli_get_shareable(&err);
    SCDisplay *disp = content.displays.firstObject;
    if (!disp) {
        [outBuf appendFormat:@"lancet: scrolling capture needs Screen Recording permission (%@)\n",
                err.localizedDescription ?: @"no display"];
        return 1;
    }

    CGFloat sc = [NSScreen mainScreen] ? [NSScreen mainScreen].backingScaleFactor : 2.0;
    CGRect cgRegion = CGRectZero; // CG top-left coordinates in screen points

    if ([req[@"has_rect"] boolValue]) {
        cgRegion = CGRectMake([req[@"rx"] doubleValue], [req[@"ry"] doubleValue],
                              [req[@"rw"] doubleValue], [req[@"rh"] doubleValue]);
    } else {
        // Match requested --app / --title / --id, or frontmost visible window
        uint32_t wantID = [req[@"window_id"] unsignedIntValue];
        NSString *appF = [req[@"app_filter"] lowercaseString];
        NSString *titleF = [req[@"title_filter"] lowercaseString];
        pid_t myPID = getpid();
        SCWindow *best = nil;
        for (SCWindow *w in content.windows) {
            if (w.windowLayer != 0 || !w.isOnScreen) continue;
            if (w.frame.size.width < 80 || w.frame.size.height < 80) continue;
            if (wantID > 0) { if (w.windowID == wantID) { best = w; break; } continue; }
            if (appF.length > 0 && ![[w.owningApplication.applicationName lowercaseString] containsString:appF]) continue;
            if (titleF.length > 0 && ![[w.title lowercaseString] containsString:titleF]) continue;
            if (appF.length == 0 && titleF.length == 0 && w.owningApplication.processID == myPID) continue;
            best = w; break;
        }
        if (!best) {
            [outBuf appendString:@"lancet: no matching window found for scrolling capture\n"];
            return 1;
        }
        // Inset slightly below titlebar so sticky window chrome doesn't confuse overlap stitching
        cgRegion = CGRectMake(best.frame.origin.x + 2, best.frame.origin.y + 52,
                              fmax(40, best.frame.size.width - 4), fmax(60, best.frame.size.height - 56));
    }

    BSAppSettings *cfg = [BSAppSettings shared];
    uint32_t maxH = ([req[@"max_height"] unsignedIntValue] > 0 ? [req[@"max_height"] unsignedIntValue] : (uint32_t)cfg.scrollMaxHeight) * (uint32_t)llround(sc);
    uint32_t speed = [req[@"speed"] unsignedIntValue] > 0 ? [req[@"speed"] unsignedIntValue] : (uint32_t)cfg.scrollSpeed;
    double delaySec = 0.52 - ((double)MIN(speed, (uint32_t)100) / 100.0) * 0.32;

    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:disp excludingWindows:@[]];
    NSMutableData *stitched = nil;
    NSData *prevRGBA = nil;
    uint32_t widthPx = 0, prevH = 0, totalH = 0;
    int stalls = 0;

    for (int step = 0; step < 60 && totalH < maxH && stalls < 2; step++) {
        CGImageRef fullCG = bs_cli_capture_filter(filter, (size_t)llround(disp.width * sc),
                                                  (size_t)llround(disp.height * sc), NO, &err);
        if (!fullCG) break;
        CGRect pxCrop = CGRectMake(round(cgRegion.origin.x * sc), round(cgRegion.origin.y * sc),
                                   round(cgRegion.size.width * sc), round(cgRegion.size.height * sc));
        CGImageRef sub = CGImageCreateWithImageInRect(fullCG, pxCrop);
        CGImageRelease(fullCG);
        uint32_t fw = 0, fh = 0;
        NSData *rgba = bs_rgba_from_cg(sub, &fw, &fh);
        if (sub) CGImageRelease(sub);
        if (!rgba || fw == 0 || fh == 0) break;

        if (!prevRGBA) {
            widthPx = fw; prevH = fh; totalH = fh;
            stitched = [NSMutableData dataWithData:rgba];
            prevRGBA = rgba;
        } else if (fw == widthPx) {
            uint32_t ov = bs_core_find_scroll_overlap((const uint8_t *)prevRGBA.bytes, prevRGBA.length,
                                                      (const uint8_t *)rgba.bytes, rgba.length, fw, prevH, fh);
            if (ov >= fh - 2) {
                stalls++;
            } else {
                stalls = 0;
                uint32_t newRows = (ov > 0 && ov < fh) ? (fh - ov) : fh;
                if (totalH + newRows > maxH) newRows = maxH > totalH ? (maxH - totalH) : 0;
                if (newRows > 0) {
                    size_t off = (size_t)(fh - newRows) * fw * 4;
                    [stitched appendBytes:((const uint8_t *)rgba.bytes) + off length:(size_t)newRows * fw * 4];
                    totalH += newRows;
                }
                prevRGBA = rgba; prevH = fh;
            }
        }

        // Scroll down inside the target region
        CGPoint center = CGPointMake(CGRectGetMidX(cgRegion), CGRectGetMidY(cgRegion));
        CGEventRef mv = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, center, kCGMouseButtonLeft);
        if (mv) { CGEventPost(kCGHIDEventTap, mv); CFRelease(mv); }
        int32_t delta = (int32_t)fmax(140, fmin(420, cgRegion.size.height * 0.45));
        CGEventRef scrEv = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, -delta);
        if (scrEv) { CGEventSetLocation(scrEv, center); CGEventPost(kCGHIDEventTap, scrEv); CFRelease(scrEv); }
        [NSThread sleepForTimeInterval:delaySec];
    }

    if (!stitched || widthPx == 0 || totalH == 0) {
        [outBuf appendString:@"lancet: scrolling capture produced no frames\n"];
        return 1;
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)stitched);
    CGImageRef finalCG = CGImageCreate(widthPx, totalH, 8, 32, widthPx * 4, cs,
                                       kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big,
                                       prov, NULL, false, kCGRenderingIntentDefault);
    NSImage *img = finalCG ? [[NSImage alloc] initWithCGImage:finalCG size:CGSizeMake(widthPx / sc, totalH / sc)] : nil;
    if (finalCG) CGImageRelease(finalCG);
    CGDataProviderRelease(prov); CGColorSpaceRelease(cs);
    return bs_cli_emit_image(img, sc, req, inDaemon, outBuf);
}

// ============================================================================
// OCR Command
// ============================================================================

static int32_t bs_cli_run_ocr_on_cgimage(CGImageRef cgImg, BOOL wantCopy, BOOL wantJson, NSMutableString *outBuf) {
    if (!cgImg) return 1;
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cgImg options:@{}];
    NSMutableArray<NSString *> *qrs = [NSMutableArray array];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];

    VNDetectBarcodesRequest *qrReq = [[VNDetectBarcodesRequest alloc] initWithCompletionHandler:^(VNRequest *r, NSError *e) {
        for (VNBarcodeObservation *obs in r.results) {
            if (obs.payloadStringValue.length > 0) [qrs addObject:obs.payloadStringValue];
        }
    }];
    VNRecognizeTextRequest *txtReq = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:^(VNRequest *r, NSError *e) {
        for (VNRecognizedTextObservation *obs in r.results) {
            VNRecognizedText *top = [obs topCandidates:1].firstObject;
            if (top.string.length > 0) [lines addObject:top.string];
        }
    }];
    txtReq.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    txtReq.usesLanguageCorrection = YES;
    [handler performRequests:@[qrReq, txtReq] error:nil];

    NSString *joined = qrs.count > 0 ? [qrs componentsJoinedByString:@"\n"] : [lines componentsJoinedByString:@"\n"];
    if (wantCopy && joined.length > 0) {
        void (^copyBlock)(void) = ^{
            NSPasteboard *pb = [NSPasteboard generalPasteboard];
            [pb clearContents];
            [pb setString:joined forType:NSPasteboardTypeString];
        };
        if ([NSThread isMainThread]) copyBlock();
        else dispatch_sync(dispatch_get_main_queue(), copyBlock);
    }
    if (wantJson) bs_cli_append_json(outBuf, @{@"qr": qrs, @"text": lines, @"combined": joined ?: @""});
    else if (joined.length > 0) [outBuf appendFormat:@"%@\n", joined];
    return 0;
}

// ============================================================================
// Self-Shot Showcase Mode (Full-Desktop Screenshots with Lancet Open!)
// ============================================================================

static void bs_raise_for_self_shot(NSWindow *win, NSWindowLevel lvl) {
    if (!win) return;
    win.level = lvl;
    win.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    [win orderFrontRegardless];
    [win makeKeyAndOrderFront:nil];
}

static int32_t bs_cli_self_shot(NSString *outDir, BOOL wantJson) {
    if (outDir.length == 0) outDir = @"/tmp/lancet-shots";
    [[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    [NSApp activateIgnoringOtherApps:YES];

    CGFloat scale = [NSScreen mainScreen] ? [NSScreen mainScreen].backingScaleFactor : 2.0;
    NSMutableArray<NSString *> *savedFiles = [NSMutableArray array];

    // 0. Grab a clean capture of the frontmost app window (e.g. Chrome) framed over Eric's real Wallpaper!
    NSImage *liveSubject = nil;
    {
        NSError *err = nil;
        SCShareableContent *content = bs_cli_get_shareable(&err);
        if (content) {
            pid_t myPID = getpid();
            SCWindow *frontWin = nil;
            for (SCWindow *w in content.windows) {
                if (w.owningApplication.processID == myPID || w.windowLayer != 0 || !w.isOnScreen) continue;
                if (w.frame.size.width < 300 || w.frame.size.height < 200) continue;
                frontWin = w; break;
            }
            if (frontWin) {
                SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:frontWin];
                CGImageRef cg = bs_cli_capture_filter(filter, (size_t)llround(frontWin.frame.size.width * scale),
                                                      (size_t)llround(frontWin.frame.size.height * scale), YES, &err);
                if (cg) {
                    liveSubject = bs_capture_compose_window_cg(cg, scale, [NSScreen mainScreen]);
                    CGImageRelease(cg);
                }
            }
        }
    }

    // 1. Open Opus-styled Preferences -> General right on top of the live desktop!
    bs_prefs_show(0);
    NSWindow *prefsWin = bs_prefs_window();
    bs_raise_for_self_shot(prefsWin, NSFloatingWindowLevel);
    bs_cli_pump(0.40);
    NSImage *fullPrefsGen = bs_capture_full_desktop_with_windows(@[prefsWin], scale, @"Copied");
    if (fullPrefsGen) {
        NSString *p = bs_app_save_image_to_disk(fullPrefsGen, scale, [outDir stringByAppendingPathComponent:@"03-full-prefs-general.png"]);
        if (p) [savedFiles addObject:p];
    }

    if (!liveSubject) {
        NSImage *prefsClean = bs_render_window_only(prefsWin, scale);
        CGImageRef prefsCleanCG = [prefsClean CGImageForProposedRect:NULL context:nil hints:nil];
        liveSubject = prefsCleanCG ? bs_capture_compose_window_cg(prefsCleanCG, scale, [NSScreen mainScreen]) : prefsClean;
    }

    // 2. Preferences -> Hotkeys on full desktop!
    bs_prefs_show(1);
    bs_raise_for_self_shot(prefsWin, NSFloatingWindowLevel);
    bs_cli_pump(0.35);
    NSImage *fullPrefsHk = bs_capture_full_desktop_with_windows(@[prefsWin], scale, nil);
    if (fullPrefsHk) {
        NSString *p = bs_app_save_image_to_disk(fullPrefsHk, scale, [outDir stringByAppendingPathComponent:@"04-full-prefs-hotkeys.png"]);
        if (p) [savedFiles addObject:p];
    }
    [prefsWin orderOut:nil];
    bs_cli_pump(0.15);

    // 3. Open Astra-styled Dark Editor holding the clean Wallpaper-framed window + live annotations + "Taken" menu pill!
    if (liveSubject) {
        bs_editor_open_image(liveSubject, scale);
        bs_editor_demo_show_annotations();
        NSWindow *edWin = bs_editor_last_window();
        bs_raise_for_self_shot(edWin, NSFloatingWindowLevel);
        bs_cli_pump(0.40);

        NSImage *fullEditor = bs_capture_full_desktop_with_windows(@[edWin], scale, @"Taken");
        if (fullEditor) {
            NSString *p = bs_app_save_image_to_disk(fullEditor, scale, [outDir stringByAppendingPathComponent:@"01-full-editor.png"]);
            if (p) [savedFiles addObject:p];
        }

        // 4. Open Raycast-style ⌘K Quick Actions Palette floating over the Editor!
        bs_editor_demo_open_more_menu();
        NSWindow *palWin = bs_editor_palette_window();
        bs_raise_for_self_shot(palWin, NSFloatingWindowLevel + 3);
        bs_cli_pump(0.40);
        NSMutableArray<NSWindow *> *pair = [NSMutableArray arrayWithObject:edWin];
        if (palWin) [pair addObject:palWin];
        NSImage *fullPalette = bs_capture_full_desktop_with_windows(pair, scale, nil);
        if (fullPalette) {
            NSString *p = bs_app_save_image_to_disk(fullPalette, scale, [outDir stringByAppendingPathComponent:@"02-full-palette.png"]);
            if (p) [savedFiles addObject:p];
        }
        if (palWin) [palWin orderOut:nil];
        [edWin orderOut:nil];
    }

    if (wantJson) bs_cli_print_json(@{@"ok": @YES, @"files": savedFiles});
    else { for (NSString *f in savedFiles) printf("%s\n", f.UTF8String); fflush(stdout); }
    return savedFiles.count > 0 ? 0 : 1;
}

static CGImageRef bs_cli_capture_display_with_fallback(CGFloat *outScale, NSError **outErr) {
    CGFloat sc = [NSScreen mainScreen] ? [NSScreen mainScreen].backingScaleFactor : 2.0;
    if (outScale) *outScale = sc;
    SCShareableContent *content = bs_cli_get_shareable(outErr);
    if (content && content.displays.count > 0) {
        SCDisplay *disp = content.displays.firstObject;
        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:disp excludingWindows:@[]];
        CGImageRef cg = bs_cli_capture_filter(filter, (size_t)llround(disp.width * sc),
                                              (size_t)llround(disp.height * sc), NO, outErr);
        if (cg) return cg;
    }
    // Fallback to native /usr/sbin/screencapture if display is idle/locked or SCDisplay unavailable
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"bs_sc_%u.png", arc4random()]];
    NSTask *t = [[NSTask alloc] init];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
    t.arguments = @[@"-x", @"-t", @"png", tmp];
    [t launchAndReturnError:nil];
    [t waitUntilExit];
    NSImage *im = [[NSImage alloc] initWithContentsOfFile:tmp];
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    if (!im) return NULL;
    CGImageRef cg = [im CGImageForProposedRect:NULL context:nil hints:nil];
    return cg ? CGImageRetain(cg) : NULL;
}

// ============================================================================
// Shared CLI Command Executor (Standalone & Live Daemon Unix Socket IPC!)
// ============================================================================

static int32_t bs_cli_execute_dict(NSDictionary *req, BOOL inDaemon, NSMutableString *outBuf) {
    NSString *cmd = req[@"cmd"] ?: @"";
    BOOL wantJson = [req[@"json_out"] boolValue];
    NSString *bgOverride = req[@"bg_override"];
    BSAppSettings *cfg = [BSAppSettings shared];
    NSString *savedBg = cfg.windowBg;
    if (bgOverride.length > 0) cfg.windowBg = bgOverride;

    int32_t rc = 1;
    if ([cmd isEqualToString:@"self-shot"]) {
        rc = bs_cli_self_shot(req[@"target_path"], wantJson);
    } else if ([cmd isEqualToString:@"scrolling"]) {
        rc = bs_cli_run_scrolling(req, inDaemon, outBuf);
    } else if ([cmd isEqualToString:@"annotate"]) {
        NSString *path = req[@"target_path"];
        NSImage *src = path.length > 0 ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
        if (!src || src.size.width <= 0 || src.size.height <= 0) {
            [outBuf appendFormat:@"lancet: annotate requires a valid input image path (got '%@')\n", path ?: @""];
            rc = 1;
        } else {
            CGFloat sc = 1.0;
            for (NSImageRep *rep in src.representations) {
                if (rep.pixelsWide > 0 && src.size.width > 0) {
                    sc = fmax(1.0, (CGFloat)rep.pixelsWide / src.size.width);
                    break;
                }
            }
            NSImage *annotated = bs_editor_render_headless_annotations(src, sc, req);
            rc = bs_cli_emit_image(annotated, sc, req, inDaemon, outBuf);
        }
    } else if ([cmd isEqualToString:@"prefs"]) {
        NSInteger tab = [req[@"prefs_tab"] integerValue];
        if (inDaemon) {
            dispatch_async(dispatch_get_main_queue(), ^{ bs_prefs_show(tab); });
        } else {
            [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
            bs_prefs_show(tab);
            [NSApp run];
        }
        rc = 0;
    } else if ([cmd isEqualToString:@"open"]) {
        NSString *path = req[@"target_path"];
        NSImage *img = path.length > 0 ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
        if (!img) {
            [outBuf appendFormat:@"lancet: cannot open image: %@\n", path ?: @"(empty)"];
            rc = 1;
        } else {
            CGFloat sc = [NSScreen mainScreen] ? [NSScreen mainScreen].backingScaleFactor : 2.0;
            if (inDaemon) {
                dispatch_async(dispatch_get_main_queue(), ^{ bs_editor_open_image(img, sc); });
            } else {
                [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
                bs_editor_open_image(img, sc);
                [NSApp run];
            }
            rc = 0;
        }
    } else if ([cmd isEqualToString:@"windows"]) {
        NSError *err = nil;
        SCShareableContent *content = bs_cli_get_shareable(&err);
        if (!content) {
            [outBuf appendFormat:@"lancet: ScreenCaptureKit error: %@\n", err.localizedDescription ?: @"no windows"];
            rc = 1;
        } else {
            NSMutableArray *list = [NSMutableArray array];
            for (SCWindow *w in content.windows) {
                if (w.windowLayer != 0 || !w.isOnScreen) continue;
                if (w.frame.size.width < 30 || w.frame.size.height < 30) continue;
                [list addObject:@{
                    @"id": @(w.windowID), @"app": w.owningApplication.applicationName ?: @"",
                    @"title": w.title ?: @"", @"x": @(llround(w.frame.origin.x)),
                    @"y": @(llround(w.frame.origin.y)), @"w": @(llround(w.frame.size.width)),
                    @"h": @(llround(w.frame.size.height)),
                }];
            }
            if (wantJson) {
                bs_cli_append_json(outBuf, list);
            } else {
                for (NSDictionary *d in list) {
                    [outBuf appendFormat:@"%6u  %-22s  %4ldx%-4ld  %@\n",
                           [d[@"id"] unsignedIntValue], [d[@"app"] UTF8String],
                           [d[@"w"] longValue], [d[@"h"] longValue], d[@"title"]];
                }
            }
            rc = 0;
        }
    } else if ([cmd isEqualToString:@"ocr"]) {
        NSString *path = req[@"target_path"];
        if (path.length > 0) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
            CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
            if (!cg) {
                [outBuf appendFormat:@"lancet: cannot read image %@\n", path];
                rc = 1;
            } else {
                rc = bs_cli_run_ocr_on_cgimage(cg, [req[@"copy"] boolValue], wantJson, outBuf);
            }
        } else {
            NSError *err = nil;
            CGFloat sc = 2.0;
            CGImageRef cg = bs_cli_capture_display_with_fallback(&sc, &err);
            if (!cg) {
                [outBuf appendFormat:@"lancet: capture failed: %@\n", err.localizedDescription ?: @"no display"];
                rc = 1;
            } else {
                CGImageRef target = cg;
                if ([req[@"has_rect"] boolValue]) {
                    CGImageRef sub = CGImageCreateWithImageInRect(cg, CGRectMake([req[@"rx"] doubleValue] * sc, [req[@"ry"] doubleValue] * sc,
                                                                                 [req[@"rw"] doubleValue] * sc, [req[@"rh"] doubleValue] * sc));
                    if (sub) { CGImageRelease(cg); target = sub; }
                }
                rc = bs_cli_run_ocr_on_cgimage(target, [req[@"copy"] boolValue], wantJson, outBuf);
                CGImageRelease(target);
            }
        }
    } else if ([cmd isEqualToString:@"fullscreen"] || [cmd isEqualToString:@"area"]) {
        if ([cmd isEqualToString:@"area"] && ![req[@"has_rect"] boolValue]) {
            __block NSImage *picked = nil; __block CGFloat pickedScale = 2.0;
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            void (^startPick)(void) = ^{
                bs_capture_area_for_callback(^(NSImage *img, CGFloat sc) {
                    picked = img; pickedScale = sc;
                    dispatch_semaphore_signal(sem);
                });
            };
            if ([NSThread isMainThread]) {
                startPick();
                while (dispatch_semaphore_wait(sem, DISPATCH_TIME_NOW) != 0) bs_cli_pump(0.02);
            } else {
                dispatch_async(dispatch_get_main_queue(), startPick);
                dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
            }
            rc = bs_cli_emit_image(picked, pickedScale, req, inDaemon, outBuf);
        } else {
            NSError *err = nil;
            CGFloat sc = 2.0;
            CGImageRef cg = bs_cli_capture_display_with_fallback(&sc, &err);
            if (!cg) {
                [outBuf appendFormat:@"lancet: capture failed: %@\n", err.localizedDescription ?: @"no display"];
                rc = 1;
            } else {
                if ([req[@"has_rect"] boolValue]) {
                    CGImageRef sub = CGImageCreateWithImageInRect(cg, CGRectMake([req[@"rx"] doubleValue] * sc, [req[@"ry"] doubleValue] * sc,
                                                                                 [req[@"rw"] doubleValue] * sc, [req[@"rh"] doubleValue] * sc));
                    CGImageRelease(cg); cg = sub;
                }
                if (!cg) {
                    rc = 1;
                } else {
                    NSImage *img = nil;
                    if ([cmd isEqualToString:@"fullscreen"] && ![req[@"has_rect"] boolValue] &&
                        ([cfg.windowBg isEqualToString:@"wallpaper"] || [cfg.windowBg isEqualToString:@"solid"])) {
                        img = bs_capture_compose_window_cg(cg, sc, [NSScreen mainScreen]);
                    } else {
                        img = [[NSImage alloc] initWithCGImage:cg size:CGSizeMake(CGImageGetWidth(cg) / sc, CGImageGetHeight(cg) / sc)];
                    }
                    CGImageRelease(cg);
                    rc = bs_cli_emit_image(img, sc, req, inDaemon, outBuf);
                }
            }
        }
    } else if ([cmd isEqualToString:@"window"]) {
        NSError *err = nil;
        SCShareableContent *content = bs_cli_get_shareable(&err);
        if (!content) {
            [outBuf appendFormat:@"lancet: %@\n", err.localizedDescription ?: @"no windows"];
            rc = 1;
        } else {
            uint32_t wantID = [req[@"window_id"] unsignedIntValue];
            NSString *appF = [req[@"app_filter"] lowercaseString];
            NSString *titleF = [req[@"title_filter"] lowercaseString];
            pid_t myPID = getpid();
            SCWindow *best = nil;
            for (SCWindow *w in content.windows) {
                if (w.windowLayer != 0 || !w.isOnScreen) continue;
                if (w.frame.size.width < 30 || w.frame.size.height < 30) continue;
                if (wantID > 0) { if (w.windowID == wantID) { best = w; break; } continue; }
                if (appF.length > 0 && ![[w.owningApplication.applicationName lowercaseString] containsString:appF]) continue;
                if (titleF.length > 0 && ![[w.title lowercaseString] containsString:titleF]) continue;
                if (appF.length == 0 && titleF.length == 0 && w.owningApplication.processID == myPID) continue;
                best = w; break;
            }
            if (!best) {
                [outBuf appendString:@"lancet: no matching window found\n"];
                rc = 1;
            } else {
                CGFloat sc = [NSScreen mainScreen] ? [NSScreen mainScreen].backingScaleFactor : 2.0;
                NSString *bg = cfg.windowBg ?: @"wallpaper";
                SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:best];
                CGImageRef cg = bs_cli_capture_filter(filter, (size_t)llround(best.frame.size.width * sc),
                                                      (size_t)llround(best.frame.size.height * sc), ![bg isEqualToString:@"transparent"], &err);
                if (!cg) {
                    [outBuf appendFormat:@"lancet: window capture failed: %@\n", err.localizedDescription ?: @"error"];
                    rc = 1;
                } else {
                    NSImage *composed = bs_capture_compose_window_cg(cg, sc, [NSScreen mainScreen]);
                    CGImageRelease(cg);
                    rc = bs_cli_emit_image(composed, sc, req, inDaemon, outBuf);
                }
            }
        }
    } else {
        [outBuf appendFormat:@"lancet: unknown command '%@' (run 'lancet help')\n", cmd];
        rc = 1;
    }

    if (bgOverride.length > 0) cfg.windowBg = savedBg;
    return rc;
}

int32_t bs_mac_handle_daemon_cli(const uint8_t *req_json_ptr, size_t req_json_len,
                                 uint8_t *out_ptr, size_t out_cap, uint64_t *out_len) {
    if (out_len) *out_len = 0;
    @autoreleasepool {
        NSData *data = [NSData dataWithBytes:req_json_ptr length:req_json_len];
        NSDictionary *req = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![req isKindOfClass:[NSDictionary class]]) {
            const char *msg = "lancet: invalid ipc request\n";
            size_t n = MIN(strlen(msg), out_cap);
            if (out_ptr && n > 0) memcpy(out_ptr, msg, n);
            if (out_len) *out_len = (uint64_t)n;
            return 1;
        }
        NSMutableString *outBuf = [NSMutableString string];
        int32_t rc = bs_cli_execute_dict(req, YES, outBuf);
        NSData *utf8 = [outBuf dataUsingEncoding:NSUTF8StringEncoding];
        size_t n = MIN((size_t)utf8.length, out_cap);
        if (out_ptr && n > 0) memcpy(out_ptr, utf8.bytes, n);
        if (out_len) *out_len = (uint64_t)n;
        return rc;
    }
}

int32_t bs_mac_run_cli(const uint8_t *req_json_ptr, size_t req_json_len) {
    @autoreleasepool {
        NSData *data = [NSData dataWithBytes:req_json_ptr length:req_json_len];
        NSDictionary *req = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![req isKindOfClass:[NSDictionary class]]) {
            fprintf(stderr, "lancet: invalid cli request\n");
            return 1;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];

        NSMutableString *outBuf = [NSMutableString string];
        int32_t rc = bs_cli_execute_dict(req, NO, outBuf);
        if (outBuf.length > 0) {
            NSData *utf8 = [outBuf dataUsingEncoding:NSUTF8StringEncoding];
            FILE *stream = (rc == 0) ? stdout : stderr;
            fwrite(utf8.bytes, 1, utf8.length, stream);
            fflush(stream);
        }
        return rc;
    }
}
