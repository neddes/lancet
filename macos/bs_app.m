#import "lancet_bridge.h"
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// ============================================================================
// Color Helpers (backed by Blood hex formatter)
// ============================================================================

NSColor *bs_color_from_hex(NSString *hex, NSColor *fallback) {
    if (!hex || hex.length == 0) return fallback;
    NSString *clean = [hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([clean hasPrefix:@"#"]) clean = [clean substringFromIndex:1];
    if (clean.length != 6) return fallback;
    unsigned int rgb = 0;
    NSScanner *scanner = [NSScanner scannerWithString:clean];
    if (![scanner scanHexInt:&rgb]) return fallback;
    CGFloat r = ((rgb >> 16) & 0xFF) / 255.0;
    CGFloat g = ((rgb >> 8) & 0xFF) / 255.0;
    CGFloat b = (rgb & 0xFF) / 255.0;
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1.0];
}

NSString *bs_hex_from_color(NSColor *color) {
    NSColor *srgb = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (!srgb) return @"#000000";
    uint8_t r = (uint8_t)lrint(fmax(0.0, fmin(1.0, srgb.redComponent)) * 255.0);
    uint8_t g = (uint8_t)lrint(fmax(0.0, fmin(1.0, srgb.greenComponent)) * 255.0);
    uint8_t b = (uint8_t)lrint(fmax(0.0, fmin(1.0, srgb.blueComponent)) * 255.0);
    uint8_t buf[16] = {0};
    uint64_t n = bs_core_format_hex(r, g, b, buf, sizeof(buf));
    if (n == 0) return @"#000000";
    return [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
}

// ============================================================================
// Hotkey Display Formatting
// ============================================================================

static NSString *bs_keycode_name(int32_t keyCode) {
    switch (keyCode) {
        case kVK_ANSI_A: return @"A"; case kVK_ANSI_B: return @"B"; case kVK_ANSI_C: return @"C";
        case kVK_ANSI_D: return @"D"; case kVK_ANSI_E: return @"E"; case kVK_ANSI_F: return @"F";
        case kVK_ANSI_G: return @"G"; case kVK_ANSI_H: return @"H"; case kVK_ANSI_I: return @"I";
        case kVK_ANSI_J: return @"J"; case kVK_ANSI_K: return @"K"; case kVK_ANSI_L: return @"L";
        case kVK_ANSI_M: return @"M"; case kVK_ANSI_N: return @"N"; case kVK_ANSI_O: return @"O";
        case kVK_ANSI_P: return @"P"; case kVK_ANSI_Q: return @"Q"; case kVK_ANSI_R: return @"R";
        case kVK_ANSI_S: return @"S"; case kVK_ANSI_T: return @"T"; case kVK_ANSI_U: return @"U";
        case kVK_ANSI_V: return @"V"; case kVK_ANSI_W: return @"W"; case kVK_ANSI_X: return @"X";
        case kVK_ANSI_Y: return @"Y"; case kVK_ANSI_Z: return @"Z";
        case kVK_ANSI_0: return @"0"; case kVK_ANSI_1: return @"1"; case kVK_ANSI_2: return @"2";
        case kVK_ANSI_3: return @"3"; case kVK_ANSI_4: return @"4"; case kVK_ANSI_5: return @"5";
        case kVK_ANSI_6: return @"6"; case kVK_ANSI_7: return @"7"; case kVK_ANSI_8: return @"8";
        case kVK_ANSI_9: return @"9";
        case kVK_ANSI_Minus: return @"-"; case kVK_ANSI_Equal: return @"=";
        case kVK_ANSI_LeftBracket: return @"["; case kVK_ANSI_RightBracket: return @"]";
        case kVK_ANSI_Semicolon: return @";"; case kVK_ANSI_Quote: return @"'";
        case kVK_ANSI_Comma: return @","; case kVK_ANSI_Period: return @".";
        case kVK_ANSI_Slash: return @"/"; case kVK_ANSI_Backslash: return @"\\";
        case kVK_ANSI_Grave: return @"`";
        case kVK_Space: return @"Space"; case kVK_Return: return @"↩";
        case kVK_Tab: return @"⇥"; case kVK_Delete: return @"⌫";
        case kVK_F1: return @"F1"; case kVK_F2: return @"F2"; case kVK_F3: return @"F3";
        case kVK_F4: return @"F4"; case kVK_F5: return @"F5"; case kVK_F6: return @"F6";
        case kVK_F7: return @"F7"; case kVK_F8: return @"F8"; case kVK_F9: return @"F9";
        case kVK_F10: return @"F10"; case kVK_F11: return @"F11"; case kVK_F12: return @"F12";
        case kVK_LeftArrow: return @"←"; case kVK_RightArrow: return @"→";
        case kVK_UpArrow: return @"↑"; case kVK_DownArrow: return @"↓";
        default: return [NSString stringWithFormat:@"#%d", keyCode];
    }
}

NSString *bs_hotkey_display_string(int32_t keyCode, uint32_t carbonMods) {
    if (keyCode < 0) return @"";
    NSMutableString *s = [NSMutableString string];
    if (carbonMods & controlKey) [s appendString:@"⌃"];
    if (carbonMods & optionKey)  [s appendString:@"⌥"];
    if (carbonMods & shiftKey)   [s appendString:@"⇧"];
    if (carbonMods & cmdKey)     [s appendString:@"⌘"];
    [s appendString:bs_keycode_name(keyCode)];
    return s;
}

// ============================================================================
// BSAppSettings (Backed by Blood src/settings.blood JSON persistence)
// ============================================================================

@implementation BSAppSettings

+ (instancetype)shared {
    static BSAppSettings *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[BSAppSettings alloc] init];
        [inst reloadFromBlood];
    });
    return inst;
}

- (void)applyDict:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]]) return;
    self.windowBg = d[@"window_bg"] ?: @"wallpaper";
    self.solidBgHex = d[@"solid_bg_hex"] ?: @"#2D3138";
    self.screenshotsFolder = d[@"screenshots_folder"] ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Desktop"];
    self.saveFormat = d[@"save_format"] ?: @"auto";
    self.jpegQuality = d[@"jpeg_quality"] ? [d[@"jpeg_quality"] integerValue] : 88;
    self.downscaleRetina = [d[@"downscale_retina"] boolValue];
    self.scrollMaxHeight = d[@"scroll_max_height"] ? [d[@"scroll_max_height"] integerValue] : 20000;
    self.scrollSpeed = d[@"scroll_speed"] ? [d[@"scroll_speed"] integerValue] : 75;
    self.launchAtStartup = d[@"launch_at_startup"] ? [d[@"launch_at_startup"] boolValue] : YES;
    self.afterShow = d[@"after_show"] ? [d[@"after_show"] boolValue] : YES;
    self.afterCopy = [d[@"after_copy"] boolValue];
    self.afterSave = [d[@"after_save"] boolValue];
    self.afterAreaCrop = d[@"after_area_crop"] ?: @"editor";
    self.hideThumbnail = d[@"hide_thumbnail"] ?: @"manual";
    self.escCopiesClipboard = d[@"esc_copies_clipboard"] ? [d[@"esc_copies_clipboard"] boolValue] : YES;
    self.showCrosshair = d[@"show_crosshair"] ? [d[@"show_crosshair"] boolValue] : YES;
    self.playSound = [d[@"play_sound"] boolValue];
    self.copyAsRetina = d[@"copy_as_retina"] ? [d[@"copy_as_retina"] boolValue] : YES;
    self.uploadMode = d[@"upload_mode"] ?: @"none";
    self.uploadEndpoint = d[@"upload_endpoint"] ?: @"";

    NSDictionary *hk = d[@"hotkeys"];
    if ([hk isKindOfClass:[NSDictionary class]]) {
        NSDictionary *b;
        b = hk[@"fullscreen"];    self.hkFullscreenKey = b ? [b[@"key_code"] intValue] : 18;    self.hkFullscreenMod = b ? [b[@"modifiers"] unsignedIntValue] : 768;
        b = hk[@"area"];          self.hkAreaKey = b ? [b[@"key_code"] intValue] : 19;          self.hkAreaMod = b ? [b[@"modifiers"] unsignedIntValue] : 768;
        b = hk[@"repeat_area"];   self.hkRepeatAreaKey = b ? [b[@"key_code"] intValue] : -1;    self.hkRepeatAreaMod = b ? [b[@"modifiers"] unsignedIntValue] : 0;
        b = hk[@"any_window"];    self.hkAnyWindowKey = b ? [b[@"key_code"] intValue] : -1;     self.hkAnyWindowMod = b ? [b[@"modifiers"] unsignedIntValue] : 0;
        b = hk[@"active_window"]; self.hkActiveWindowKey = b ? [b[@"key_code"] intValue] : 20;  self.hkActiveWindowMod = b ? [b[@"modifiers"] unsignedIntValue] : 768;
        b = hk[@"scrolling"];     self.hkScrollingKey = b ? [b[@"key_code"] intValue] : 21;     self.hkScrollingMod = b ? [b[@"modifiers"] unsignedIntValue] : 768;
        b = hk[@"show_app"];      self.hkShowAppKey = b ? [b[@"key_code"] intValue] : -1;       self.hkShowAppMod = b ? [b[@"modifiers"] unsignedIntValue] : 0;
        b = hk[@"ocr_qr"];        self.hkOcrQrKey = b ? [b[@"key_code"] intValue] : 31;         self.hkOcrQrMod = b ? [b[@"modifiers"] unsignedIntValue] : 6400;
    }
}

- (void)reloadFromBlood {
    uint8_t buf[16384];
    uint64_t n = bs_core_load_settings_json(buf, sizeof(buf));
    if (n > 0) {
        NSData *data = [NSData dataWithBytes:buf length:(NSUInteger)n];
        NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        [self applyDict:dict];
    }
}

- (void)resetDefaults {
    uint8_t buf[16384];
    uint64_t n = bs_core_default_settings_json(buf, sizeof(buf));
    if (n > 0) {
        NSData *data = [NSData dataWithBytes:buf length:(NSUInteger)n];
        NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        [self applyDict:dict];
        [self saveToBlood];
    }
}

- (void)saveToBlood {
    NSDictionary *dict = @{
        @"window_bg": self.windowBg ?: @"wallpaper",
        @"solid_bg_hex": self.solidBgHex ?: @"#2D3138",
        @"screenshots_folder": self.screenshotsFolder ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Desktop"],
        @"save_format": self.saveFormat ?: @"auto",
        @"jpeg_quality": @(self.jpegQuality),
        @"downscale_retina": @(self.downscaleRetina),
        @"scroll_max_height": @(self.scrollMaxHeight),
        @"scroll_speed": @(self.scrollSpeed),
        @"launch_at_startup": @(self.launchAtStartup),
        @"after_show": @(self.afterShow),
        @"after_copy": @(self.afterCopy),
        @"after_save": @(self.afterSave),
        @"after_area_crop": self.afterAreaCrop ?: @"editor",
        @"hide_thumbnail": self.hideThumbnail ?: @"manual",
        @"esc_copies_clipboard": @(self.escCopiesClipboard),
        @"show_crosshair": @(self.showCrosshair),
        @"play_sound": @(self.playSound),
        @"copy_as_retina": @(self.copyAsRetina),
        @"upload_mode": self.uploadMode ?: @"none",
        @"upload_endpoint": self.uploadEndpoint ?: @"",
        @"hotkeys": @{
            @"fullscreen":    @{@"key_code": @(self.hkFullscreenKey),   @"modifiers": @(self.hkFullscreenMod)},
            @"area":          @{@"key_code": @(self.hkAreaKey),         @"modifiers": @(self.hkAreaMod)},
            @"repeat_area":   @{@"key_code": @(self.hkRepeatAreaKey),   @"modifiers": @(self.hkRepeatAreaMod)},
            @"any_window":    @{@"key_code": @(self.hkAnyWindowKey),    @"modifiers": @(self.hkAnyWindowMod)},
            @"active_window": @{@"key_code": @(self.hkActiveWindowKey), @"modifiers": @(self.hkActiveWindowMod)},
            @"scrolling":     @{@"key_code": @(self.hkScrollingKey),    @"modifiers": @(self.hkScrollingMod)},
            @"show_app":      @{@"key_code": @(self.hkShowAppKey),      @"modifiers": @(self.hkShowAppMod)},
            @"ocr_qr":        @{@"key_code": @(self.hkOcrQrKey),        @"modifiers": @(self.hkOcrQrMod)},
        }
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (data && data.length > 0) {
        bs_core_save_settings_json((const uint8_t *)data.bytes, (size_t)data.length);
    }
    bs_app_register_hotkeys();
}

- (NSColor *)solidBgColor {
    return bs_color_from_hex(self.solidBgHex, [NSColor colorWithSRGBRed:0.18 green:0.19 blue:0.22 alpha:1.0]);
}

@end

// ============================================================================
// Image Encoding, Clipboard & Disk Saving
// ============================================================================

static NSBitmapImageRep *bs_bitmap_rep_from_image(NSImage *image, CGFloat scale, BOOL downscaleTo1x) {
    if (!image) return nil;
    CGSize ptSize = image.size;
    if (ptSize.width <= 0 || ptSize.height <= 0) return nil;
    CGFloat targetScale = downscaleTo1x ? 1.0 : fmax(1.0, scale);
    NSInteger pxW = (NSInteger)llround(ptSize.width * targetScale);
    NSInteger pxH = (NSInteger)llround(ptSize.height * targetScale);
    if (pxW <= 0 || pxH <= 0) return nil;

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:pxW
                      pixelsHigh:pxH
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                    bitmapFormat:0
                     bytesPerRow:pxW * 4
                    bitsPerPixel:32];
    rep.size = ptSize;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [NSGraphicsContext setCurrentContext:ctx];
    [[NSColor clearColor] setFill];
    NSRectFill(NSMakeRect(0, 0, ptSize.width, ptSize.height));
    [image drawInRect:NSMakeRect(0, 0, ptSize.width, ptSize.height)
             fromRect:NSZeroRect
            operation:NSCompositingOperationCopy
             fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    return rep;
}

static NSData *bs_encode_png_blood(NSBitmapImageRep *rep, CGFloat backingScale) {
    if (!rep) return nil;
    const uint8_t *px = rep.bitmapData;
    uint32_t w = (uint32_t)rep.pixelsWide;
    uint32_t h = (uint32_t)rep.pixelsHigh;
    size_t pxLen = (size_t)rep.bytesPerRow * (size_t)h;
    if (!px || w == 0 || h == 0 || pxLen < (size_t)w * (size_t)h * 4) return nil;
    uint32_t scaleInt = (uint32_t)MAX(1, llround(backingScale));
    size_t cap = (size_t)w * (size_t)h * 4 + 65536;
    NSMutableData *buf = [NSMutableData dataWithLength:cap];
    uint64_t written = bs_core_encode_png_buf(px, pxLen, w, h, scaleInt, 1,
                                              (uint8_t *)buf.mutableBytes, cap);
    if (written > 0 && written <= cap) {
        buf.length = (NSUInteger)written;
        return buf;
    }
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

BOOL bs_app_copy_image_to_clipboard(NSImage *image, CGFloat backingScale) {
    if (!image) return NO;
    BSAppSettings *cfg = [BSAppSettings shared];
    BOOL downscale = !cfg.copyAsRetina;
    NSBitmapImageRep *rep = bs_bitmap_rep_from_image(image, backingScale, downscale);
    if (!rep) return NO;
    CGFloat effScale = downscale ? 1.0 : fmax(1.0, backingScale);
    NSData *png = bs_encode_png_blood(rep, effScale);
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    if (png) {
        [pb setData:png forType:NSPasteboardTypePNG];
        return YES;
    }
    NSData *tiff = [rep TIFFRepresentation];
    if (tiff) {
        [pb setData:tiff forType:NSPasteboardTypeTIFF];
        return YES;
    }
    return NO;
}

NSString *bs_app_save_image_to_disk(NSImage *image, CGFloat backingScale, NSString *optionalPath) {
    if (!image) return nil;
    BSAppSettings *cfg = [BSAppSettings shared];
    NSBitmapImageRep *rep = bs_bitmap_rep_from_image(image, backingScale, cfg.downscaleRetina);
    if (!rep) return nil;

    BOOL useJpeg = NO;
    if (optionalPath) {
        NSString *ext = optionalPath.pathExtension.lowercaseString;
        useJpeg = ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]);
    } else if ([cfg.saveFormat isEqualToString:@"auto"]) {
        const uint8_t *px = rep.bitmapData;
        size_t len = (size_t)(rep.bytesPerRow * rep.pixelsHigh);
        if (px && len > 0) {
            useJpeg = (bs_core_should_use_jpeg(px, len, (uint32_t)rep.pixelsWide, (uint32_t)rep.pixelsHigh) != 0);
        }
    }

    NSString *destPath = optionalPath;
    if (!destPath) {
        NSString *folder = cfg.screenshotsFolder.length > 0
            ? cfg.screenshotsFolder
            : [NSHomeDirectory() stringByAppendingPathComponent:@"Desktop"];
        [[NSFileManager defaultManager] createDirectoryAtPath:folder
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"yyyy-MM-dd 'at' HH.mm.ss";
        NSString *ext = useJpeg ? @"jpg" : @"png";
        NSString *base = [NSString stringWithFormat:@"Lancet %@.%@", [df stringFromDate:[NSDate date]], ext];
        destPath = [folder stringByAppendingPathComponent:base];
        int suffix = 2;
        while ([[NSFileManager defaultManager] fileExistsAtPath:destPath]) {
            destPath = [folder stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"Lancet %@ (%d).%@", [df stringFromDate:[NSDate date]], suffix++, ext]];
        }
    }

    if (!useJpeg) {
        // Pure Blood Fast PNG Encoder + atomic write (src/png.blood)
        const uint8_t *px = rep.bitmapData;
        uint32_t w = (uint32_t)rep.pixelsWide;
        uint32_t h = (uint32_t)rep.pixelsHigh;
        size_t pxLen = (size_t)rep.bytesPerRow * (size_t)h;
        uint32_t scaleInt = (uint32_t)MAX(1, llround(cfg.downscaleRetina ? 1.0 : fmax(1.0, backingScale)));
        NSData *pathData = [destPath dataUsingEncoding:NSUTF8StringEncoding];
        if (px && pathData.length > 0 && pxLen >= (size_t)w * (size_t)h * 4) {
            uint64_t written = bs_core_encode_png_to_file(
                px, pxLen, w, h, scaleInt, 1,
                (const uint8_t *)pathData.bytes, (size_t)pathData.length);
            if (written > 0) return destPath;
        }
    }

    NSData *outData = nil;
    if (useJpeg) {
        // Fast hardware-accelerated JPEG encode via ImageIO
        CGImageRef cg = rep.CGImage;
        if (cg) {
            NSMutableData *jpgData = [NSMutableData data];
            CGImageDestinationRef dst = CGImageDestinationCreateWithData(
                (__bridge CFMutableDataRef)jpgData, (__bridge CFStringRef)UTTypeJPEG.identifier, 1, NULL);
            if (dst) {
                double q = fmax(0.4, fmin(1.0, cfg.jpegQuality / 100.0));
                NSDictionary *props = @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @(q)};
                CGImageDestinationAddImage(dst, cg, (__bridge CFDictionaryRef)props);
                if (CGImageDestinationFinalize(dst)) outData = jpgData;
                CFRelease(dst);
            }
        }
        if (!outData) {
            double q = fmax(0.4, fmin(1.0, cfg.jpegQuality / 100.0));
            outData = [rep representationUsingType:NSBitmapImageFileTypeJPEG
                                        properties:@{NSImageCompressionFactor: @(q)}];
        }
    } else {
        outData = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    }
    if (!outData) return nil;

    NSError *err = nil;
    if ([outData writeToFile:destPath options:NSDataWritingAtomic error:&err]) {
        return destPath;
    }
    return nil;
}

void bs_app_handle_captured_image(NSImage *image, CGFloat backingScale, BOOL isAreaCrop) {
    if (!image) return;
    BSAppSettings *cfg = [BSAppSettings shared];
    if (cfg.playSound) {
        NSSound *snd = [NSSound soundNamed:@"Pop"];
        [snd play];
    }
    if (cfg.afterCopy) {
        bs_app_copy_image_to_clipboard(image, backingScale);
    }
    if (cfg.afterSave) {
        bs_app_save_image_to_disk(image, backingScale, nil);
    }
    if (cfg.afterShow) {
        bs_app_show_menubar_pill(@"Taken", @"camera.aperture");
        if (isAreaCrop && [cfg.afterAreaCrop isEqualToString:@"thumbnail"]) {
            bs_editor_show_thumbnail(image, backingScale);
        } else {
            bs_editor_open_image(image, backingScale);
        }
    } else if (cfg.afterCopy) {
        bs_app_show_menubar_pill(@"Copied", @"checkmark.circle.fill");
    } else if (cfg.afterSave) {
        bs_app_show_menubar_pill(@"Saved", @"arrow.down.circle.fill");
    } else {
        bs_app_show_menubar_pill(@"Taken", @"camera.aperture");
    }
}

// ============================================================================
// Tiny Animated Tooltip Pill Anchored Below the Menu Bar Icon!
// ============================================================================

@interface BSMenuPillView : NSView
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *symbolName;
@end

@implementation BSMenuPillView
- (void)drawRect:(NSRect)dirtyRect {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    // Tiny top caret pointing up to the Lancet menu bar icon
    CGFloat bodyH = h - 5.0;
    NSRect body = NSMakeRect(0.5, 0.5, w - 1.0, bodyH - 1.0);
    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:body xRadius:bodyH * 0.5 yRadius:bodyH * 0.5];
    [[NSColor colorWithSRGBRed:0.115 green:0.115 blue:0.132 alpha:0.96] setFill];
    [pill fill];
    [[NSColor colorWithWhite:1.0 alpha:0.16] setStroke];
    pill.lineWidth = 0.85;
    [pill stroke];

    // Tiny vermilion/emerald status dot or symbol
    BOOL isCopied = [self.label.lowercaseString containsString:@"cop"];
    NSColor *accent = isCopied
        ? [NSColor colorWithSRGBRed:0.25 green:0.84 blue:0.54 alpha:1.0]
        : [NSColor colorWithSRGBRed:1.00 green:0.34 blue:0.30 alpha:1.0];

    CGFloat dotR = 3.5;
    NSRect dotRct = NSMakeRect(11.0, floor((bodyH - dotR * 2.0) * 0.5), dotR * 2.0, dotR * 2.0);
    [accent setFill];
    [[NSBezierPath bezierPathWithOvalInRect:dotRct] fill];

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor colorWithWhite:0.95 alpha:1.0]
    };
    NSSize ts = [self.label sizeWithAttributes:attrs];
    [self.label drawAtPoint:NSMakePoint(23.0, floor((bodyH - ts.height) * 0.5) + 0.5) withAttributes:attrs];
}
@end

static NSPanel *gToastPanel = nil;
static NSTimer *gToastTimer = nil;
static NSStatusItem *gStatusItem = nil;

void bs_app_show_menubar_pill(NSString *label, NSString *symbolName) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [gToastTimer invalidate];
        gToastTimer = nil;
        if (gToastPanel) {
            [gToastPanel orderOut:nil];
            gToastPanel = nil;
        }

        NSString *text = label.length > 0 ? label : @"Taken";
        NSSize ts = [text sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium]}];
        CGFloat w = ceil(ts.width) + 36.0;
        CGFloat h = 30.0;

        // Anchor directly beneath the Lancet NSStatusItem icon!
        NSScreen *scr = [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
        NSRect sf = scr ? scr.frame : NSMakeRect(0, 0, 1440, 900);
        CGFloat anchorX = NSMaxX(sf) - 180.0;
        CGFloat anchorTopY = NSMaxY(sf) - 26.0;

        if (gStatusItem && gStatusItem.button && gStatusItem.button.window) {
            NSRect iconF = gStatusItem.button.window.frame;
            if (iconF.size.width > 0) {
                anchorX = NSMidX(iconF);
                anchorTopY = NSMinY(iconF);
            }
        }

        CGFloat x = floor(fmax(sf.origin.x + 8.0, fmin(NSMaxX(sf) - w - 8.0, anchorX - w * 0.5)));
        NSRect startFrame = NSMakeRect(x, anchorTopY - h + 4.0, w, h);
        NSRect endFrame   = NSMakeRect(x, anchorTopY - h - 4.0, w, h);

        NSPanel *panel = [[NSPanel alloc] initWithContentRect:startFrame
                                                    styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        panel.level = NSStatusWindowLevel + 6;
        panel.opaque = NO;
        panel.backgroundColor = [NSColor clearColor];
        panel.hasShadow = YES;
        panel.ignoresMouseEvents = YES;
        panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorTransient;

        BSMenuPillView *pv = [[BSMenuPillView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
        pv.label = text;
        pv.symbolName = symbolName;
        panel.contentView = pv;

        panel.alphaValue = 0.0;
        [panel orderFrontRegardless];
        gToastPanel = panel;

        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.16;
            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            panel.animator.alphaValue = 1.0;
            [panel.animator setFrame:endFrame display:YES];
        }];

        gToastTimer = [NSTimer scheduledTimerWithTimeInterval:1.45 repeats:NO block:^(NSTimer * _Nonnull t) {
            NSPanel *p = gToastPanel;
            if (!p) return;
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                ctx.duration = 0.22;
                ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
                p.animator.alphaValue = 0.0;
                [p.animator setFrame:startFrame display:YES];
            } completionHandler:^{
                [p orderOut:nil];
                if (gToastPanel == p) gToastPanel = nil;
            }];
        }];
    });
}

void bs_app_show_toast(NSString *title, NSString *subtitle) {
    NSString *shortLbl = title;
    if ([title.lowercaseString containsString:@"copied"]) shortLbl = @"Copied";
    else if ([title.lowercaseString containsString:@"saved"]) shortLbl = @"Saved";
    else if ([title.lowercaseString containsString:@"taken"]) shortLbl = @"Taken";
    bs_app_show_menubar_pill(shortLbl, nil);
}

// ============================================================================
// Launch at Startup (LaunchAgent)
// ============================================================================

void bs_app_update_launch_at_startup(BOOL enabled) {
    NSString *agentsDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents"];
    NSString *plistPath = [agentsDir stringByAppendingPathComponent:@"com.neddes.lancet.plist"];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (!enabled) {
        [fm removeItemAtPath:plistPath error:nil];
        return;
    }
    [fm createDirectoryAtPath:agentsDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *execPath = [[NSBundle mainBundle] executablePath];
    if (execPath.length == 0) return;
    NSDictionary *plist = @{
        @"Label": @"com.neddes.lancet",
        @"ProgramArguments": @[execPath],
        @"RunAtLoad": @YES,
        @"KeepAlive": @NO
    };
    [plist writeToFile:plistPath atomically:YES];
}

// ============================================================================
// Global Hotkeys (Carbon RegisterEventHotKey)
// ============================================================================

static EventHotKeyRef gHotKeyRefs[16] = {0};
static int gHotKeyCount = 0;
static EventHandlerRef gHotKeyHandler = NULL;

static OSStatus bs_carbon_hotkey_handler(EventHandlerCallRef nextHandler, EventRef theEvent, void *userData) {
    EventHotKeyID hkID;
    OSStatus err = GetEventParameter(theEvent, kEventParamDirectObject, typeEventHotKeyID,
                                     NULL, sizeof(hkID), NULL, &hkID);
    if (err != noErr) return err;

    dispatch_async(dispatch_get_main_queue(), ^{
        switch ((BSHotkeyAction)hkID.id) {
            case BSHotkeyFullscreen:   bs_capture_fullscreen(); break;
            case BSHotkeyArea:         bs_capture_area(); break;
            case BSHotkeyRepeatArea:   bs_capture_repeat_area(); break;
            case BSHotkeyAnyWindow:    bs_capture_any_window(); break;
            case BSHotkeyActiveWindow: bs_capture_active_window(); break;
            case BSHotkeyScrolling:    bs_capture_scrolling(); break;
            case BSHotkeyShowApp:      bs_editor_show_or_focus_last(); break;
            case BSHotkeyOcrQr:        bs_capture_ocr_qr(); break;
        }
    });
    return noErr;
}

static void bs_register_one_hotkey(BSHotkeyAction action, int32_t keyCode, uint32_t carbonMods) {
    if (keyCode < 0 || gHotKeyCount >= 16) return;
    EventHotKeyID hkID;
    hkID.signature = 'BSHK';
    hkID.id = (UInt32)action;
    EventHotKeyRef ref = NULL;
    OSStatus st = RegisterEventHotKey((UInt32)keyCode, (UInt32)carbonMods, hkID,
                                      GetApplicationEventTarget(), 0, &ref);
    if (st == noErr && ref != NULL) {
        gHotKeyRefs[gHotKeyCount++] = ref;
    }
}

void bs_app_register_hotkeys(void) {
    if (!gHotKeyHandler) {
        EventTypeSpec spec;
        spec.eventClass = kEventClassKeyboard;
        spec.eventKind = kEventHotKeyPressed;
        InstallEventHandler(GetApplicationEventTarget(), &bs_carbon_hotkey_handler, 1, &spec, NULL, &gHotKeyHandler);
    }
    for (int i = 0; i < gHotKeyCount; i++) {
        if (gHotKeyRefs[i]) {
            UnregisterEventHotKey(gHotKeyRefs[i]);
            gHotKeyRefs[i] = NULL;
        }
    }
    gHotKeyCount = 0;

    BSAppSettings *s = [BSAppSettings shared];
    bs_register_one_hotkey(BSHotkeyFullscreen,   s.hkFullscreenKey,   s.hkFullscreenMod);
    bs_register_one_hotkey(BSHotkeyArea,         s.hkAreaKey,         s.hkAreaMod);
    bs_register_one_hotkey(BSHotkeyRepeatArea,   s.hkRepeatAreaKey,   s.hkRepeatAreaMod);
    bs_register_one_hotkey(BSHotkeyAnyWindow,    s.hkAnyWindowKey,    s.hkAnyWindowMod);
    bs_register_one_hotkey(BSHotkeyActiveWindow, s.hkActiveWindowKey, s.hkActiveWindowMod);
    bs_register_one_hotkey(BSHotkeyScrolling,    s.hkScrollingKey,    s.hkScrollingMod);
    bs_register_one_hotkey(BSHotkeyShowApp,      s.hkShowAppKey,      s.hkShowAppMod);
    bs_register_one_hotkey(BSHotkeyOcrQr,        s.hkOcrQrKey,        s.hkOcrQrMod);
}

// ============================================================================
// Status Bar Icon & Menu Bar Controller
// ============================================================================

@interface BSAppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSMenu *statusMenu;
@end

static BSAppDelegate *gAppDelegate = nil;

static NSImage *bs_create_menubar_icon(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor blackColor] setStroke];
        [[NSColor blackColor] setFill];

        // Crisp viewfinder corners + center aperture dot (clean minimal menu-bar icon)
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = 1.65;
        p.lineCapStyle = NSLineCapStyleRound;
        p.lineJoinStyle = NSLineJoinStyleRound;

        // Top-left corner
        [p moveToPoint:NSMakePoint(2.5, 12.2)];
        [p lineToPoint:NSMakePoint(2.5, 14.5)];
        [p curveToPoint:NSMakePoint(4.5, 16.0) controlPoint1:NSMakePoint(2.5, 15.4) controlPoint2:NSMakePoint(3.4, 16.0)];
        [p lineToPoint:NSMakePoint(6.8, 16.0)];

        // Top-right corner
        [p moveToPoint:NSMakePoint(11.2, 16.0)];
        [p lineToPoint:NSMakePoint(13.5, 16.0)];
        [p curveToPoint:NSMakePoint(15.5, 14.5) controlPoint1:NSMakePoint(14.6, 16.0) controlPoint2:NSMakePoint(15.5, 15.4)];
        [p lineToPoint:NSMakePoint(15.5, 12.2)];

        // Bottom-right corner
        [p moveToPoint:NSMakePoint(15.5, 5.8)];
        [p lineToPoint:NSMakePoint(15.5, 3.5)];
        [p curveToPoint:NSMakePoint(13.5, 2.0) controlPoint1:NSMakePoint(15.5, 2.6) controlPoint2:NSMakePoint(14.6, 2.0)];
        [p lineToPoint:NSMakePoint(11.2, 2.0)];

        // Bottom-left corner
        [p moveToPoint:NSMakePoint(6.8, 2.0)];
        [p lineToPoint:NSMakePoint(4.5, 2.0)];
        [p curveToPoint:NSMakePoint(2.5, 3.5) controlPoint1:NSMakePoint(3.4, 2.0) controlPoint2:NSMakePoint(2.5, 2.6)];
        [p lineToPoint:NSMakePoint(2.5, 5.8)];
        [p stroke];

        // Center lens circle
        NSBezierPath *lens = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.2, 6.2, 5.6, 5.6)];
        lens.lineWidth = 1.5;
        [lens stroke];

        // Tiny center glint
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(8.1, 8.1, 1.8, 1.8)];
        [dot fill];

        return YES;
    }];
    img.template = YES;
    return img;
}

@implementation BSAppDelegate

- (void)setupMainMenuForShortcuts {
    NSMenu *mainMenu = [[NSMenu alloc] init];
    NSMenuItem *appMenuItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Lancet"];
    [appMenu addItemWithTitle:@"Preferences…" action:@selector(openPreferences:) keyEquivalent:@","];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Quit Lancet" action:@selector(terminate:) keyEquivalent:@"q"];
    appMenuItem.submenu = appMenu;
    [mainMenu addItem:appMenuItem];

    NSMenuItem *editMenuItem = [[NSMenuItem alloc] init];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Undo" action:@selector(bsUndo:) keyEquivalent:@"z"];
    NSMenuItem *redoItem = [[NSMenuItem alloc] initWithTitle:@"Redo" action:@selector(bsRedo:) keyEquivalent:@"Z"];
    redoItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [editMenu addItem:redoItem];
    [editMenu addItem:[NSMenuItem separatorItem]];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editMenuItem.submenu = editMenu;
    [mainMenu addItem:editMenuItem];

    [NSApp setMainMenu:mainMenu];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [self setupMainMenuForShortcuts];

    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    gStatusItem = self.statusItem;
    self.statusItem.button.image = bs_create_menubar_icon();
    self.statusItem.button.toolTip = @"Lancet — Fast Screenshot & Annotation";

    self.statusMenu = [[NSMenu alloc] initWithTitle:@"Lancet"];
    self.statusMenu.delegate = self;
    self.statusItem.menu = self.statusMenu;

    bs_app_register_hotkeys();

    // Start pure Blood Unix domain socket IPC server for sub-millisecond CLI routing
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        bs_core_ipc_serve();
    });
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    bs_core_ipc_cleanup();
}

- (NSMenuItem *)makeItem:(NSString *)title
                sfSymbol:(NSString *)sym
                  action:(SEL)action
                 keyCode:(int32_t)kc
                mods:(uint32_t)mods {
    NSString *display = title;
    NSString *hk = bs_hotkey_display_string(kc, mods);
    if (hk.length > 0) {
        display = [NSString stringWithFormat:@"%@\t%@", title, hk];
    }
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    if (sym.length > 0) {
        NSImage *img = [NSImage imageWithSystemSymbolName:sym accessibilityDescription:title];
        if (img) {
            NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular];
            item.image = [img imageWithSymbolConfiguration:cfg];
        }
    }
    if (hk.length > 0) {
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        NSTextTab *tab = [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentRight location:225.0 options:@{}];
        ps.tabStops = @[tab];
        NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:display attributes:@{
            NSFontAttributeName: [NSFont menuFontOfSize:13.0],
            NSParagraphStyleAttributeName: ps
        }];
        NSRange hkRange = [display rangeOfString:hk options:NSBackwardsSearch];
        if (hkRange.location != NSNotFound) {
            [attr addAttributes:@{
                NSForegroundColorAttributeName: [NSColor tertiaryLabelColor],
                NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular]
            } range:hkRange];
        }
        item.attributedTitle = attr;
    }
    return item;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    BSAppSettings *s = [BSAppSettings shared];

    [menu addItem:[self makeItem:@"Capture Fullscreen" sfSymbol:@"macwindow.on.rectangle" action:@selector(actFullscreen:) keyCode:s.hkFullscreenKey mods:s.hkFullscreenMod]];
    [menu addItem:[self makeItem:@"Capture Area" sfSymbol:@"viewfinder" action:@selector(actArea:) keyCode:s.hkAreaKey mods:s.hkAreaMod]];

    NSMenuItem *rep = [self makeItem:@"Repeat Area" sfSymbol:@"arrow.counterclockwise" action:@selector(actRepeatArea:) keyCode:s.hkRepeatAreaKey mods:s.hkRepeatAreaMod];
    rep.enabled = bs_capture_has_last_area();
    [menu addItem:rep];

    [menu addItem:[self makeItem:@"Capture Any Window" sfSymbol:@"uiwindow.split.2x1" action:@selector(actAnyWindow:) keyCode:s.hkAnyWindowKey mods:s.hkAnyWindowMod]];
    [menu addItem:[self makeItem:@"Capture Active Window" sfSymbol:@"macwindow" action:@selector(actActiveWindow:) keyCode:s.hkActiveWindowKey mods:s.hkActiveWindowMod]];
    [menu addItem:[self makeItem:@"Scrolling Capture" sfSymbol:@"scroll" action:@selector(actScrolling:) keyCode:s.hkScrollingKey mods:s.hkScrollingMod]];

    [menu addItem:[NSMenuItem separatorItem]];

    [menu addItem:[self makeItem:@"Recognize Text / QR" sfSymbol:@"text.viewfinder" action:@selector(actOcrQr:) keyCode:s.hkOcrQrKey mods:s.hkOcrQrMod]];

    [menu addItem:[NSMenuItem separatorItem]];

    [menu addItem:[self makeItem:@"Quick Actions…" sfSymbol:@"magnifyingglass" action:@selector(actQuickPalette:) keyCode:kVK_ANSI_K mods:cmdKey]];
    [menu addItem:[self makeItem:@"Open from Clipboard" sfSymbol:@"doc.on.clipboard" action:@selector(actFromClipboard:) keyCode:-1 mods:0]];
    [menu addItem:[self makeItem:@"Show Editor" sfSymbol:@"photo" action:@selector(actShowEditor:) keyCode:s.hkShowAppKey mods:s.hkShowAppMod]];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *prefs = [[NSMenuItem alloc] initWithTitle:@"Preferences…" action:@selector(openPreferences:) keyEquivalent:@","];
    prefs.target = self;
    prefs.image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:@"Preferences"];
    [menu addItem:prefs];

    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit Lancet" action:@selector(actQuit:) keyEquivalent:@"q"];
    quit.target = self;
    quit.image = [NSImage imageWithSystemSymbolName:@"power" accessibilityDescription:@"Quit"];
    [menu addItem:quit];
}

- (void)actFullscreen:(id)sender   { bs_capture_fullscreen(); }
- (void)actArea:(id)sender         { bs_capture_area(); }
- (void)actRepeatArea:(id)sender   { bs_capture_repeat_area(); }
- (void)actAnyWindow:(id)sender    { bs_capture_any_window(); }
- (void)actActiveWindow:(id)sender { bs_capture_active_window(); }
- (void)actScrolling:(id)sender    { bs_capture_scrolling(); }
- (void)actOcrQr:(id)sender        { bs_capture_ocr_qr(); }
- (void)actQuickPalette:(id)sender { bs_editor_open_quick_palette_global(); }
- (void)actFromClipboard:(id)sender { bs_editor_open_from_clipboard(); }
- (void)actShowEditor:(id)sender   { bs_editor_show_or_focus_last(); }
- (void)openPreferences:(id)sender { bs_prefs_show(0); }
- (void)actQuit:(id)sender         { [NSApp terminate:nil]; }

@end

// ============================================================================
// Blood Entry Point -> Cocoa Run Loop
// ============================================================================

int32_t bs_mac_run_app(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        gAppDelegate = [[BSAppDelegate alloc] init];
        [NSApp setDelegate:gAppDelegate];
        [NSApp run];
    }
    return 0;
}
