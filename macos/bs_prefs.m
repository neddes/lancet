#import "lancet_bridge.h"
#import <QuartzCore/QuartzCore.h>

// ============================================================================
// Opus Graphite Monochrome Tokens (#0D0D0F / #161618 / #1F1F23 / #EDEDF0)
// ============================================================================

static NSColor *bs_p_sidebar(void)  { return [NSColor colorWithSRGBRed:0.075 green:0.075 blue:0.086 alpha:1.0]; } // #131316
static NSColor *bs_p_surface(void)  { return [NSColor colorWithSRGBRed:0.090 green:0.090 blue:0.102 alpha:1.0]; } // #17171A
static NSColor *bs_p_card(void)     { return [NSColor colorWithSRGBRed:0.118 green:0.118 blue:0.133 alpha:1.0]; } // #1E1E22
static NSColor *bs_p_raised(void)   { return [NSColor colorWithSRGBRed:0.155 green:0.155 blue:0.175 alpha:1.0]; } // #27272D
static NSColor *bs_p_border(void)   { return [NSColor colorWithWhite:1.0 alpha:0.095]; }
static NSColor *bs_p_divider(void)  { return [NSColor colorWithWhite:1.0 alpha:0.065]; }
static NSColor *bs_p_text(void)     { return [NSColor colorWithSRGBRed:0.933 green:0.933 blue:0.945 alpha:1.0]; } // #EEEEF1
static NSColor *bs_p_muted(void)    { return [NSColor colorWithSRGBRed:0.565 green:0.565 blue:0.605 alpha:1.0]; } // #90909A
static NSColor *bs_p_ink(void)      { return [NSColor colorWithSRGBRed:0.941 green:0.180 blue:0.247 alpha:1.0]; } // #F02E3F

// ============================================================================
// Custom Drawn Dark Card, Sidebar Nav Row, Folder Button, Checkbox, Switch
// ============================================================================

@interface BSPrefsCardView : NSView
@property (nonatomic, strong) NSColor *fillColor;
@property (nonatomic, strong) NSColor *strokeColor;
@property (nonatomic, assign) CGFloat cornerRadius;
@end

@implementation BSPrefsCardView
- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:self.cornerRadius yRadius:self.cornerRadius];
    [(self.fillColor ?: bs_p_card()) setFill];
    [p fill];
    if (self.strokeColor) {
        [self.strokeColor setStroke];
        p.lineWidth = 0.85;
        [p stroke];
    }
}
@end

@interface BSPrefsNavRow : NSControl
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) NSInteger tabIndex;
@property (nonatomic, copy) void (^onClick)(NSInteger tabIdx);
@end

@implementation BSPrefsNavRow
- (void)drawRect:(NSRect)dirtyRect {
    if (self.active) {
        NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:r xRadius:8.0 yRadius:8.0];
        [bs_p_raised() setFill];
        [pill fill];
        [[NSColor colorWithWhite:1.0 alpha:0.08] setStroke];
        pill.lineWidth = 0.75;
        [pill stroke];
    }
    NSColor *fg = self.active ? bs_p_text() : bs_p_muted();
    NSImage *sym = [NSImage imageWithSystemSymbolName:self.symbolName accessibilityDescription:self.title];
    if (sym) {
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:13.5 weight:self.active ? NSFontWeightSemibold : NSFontWeightRegular];
        NSImage *sized = [sym imageWithSymbolConfiguration:cfg];
        NSImage *tinted = [NSImage imageWithSize:sized.size flipped:NO drawingHandler:^BOOL(NSRect ir) {
            [sized drawInRect:ir];
            [fg setFill];
            NSRectFillUsingOperation(ir, NSCompositingOperationSourceAtop);
            return YES;
        }];
        CGFloat iy = floor((self.bounds.size.height - sized.size.height) * 0.5);
        [tinted drawAtPoint:NSMakePoint(12.0, iy) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    }
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:self.active ? NSFontWeightMedium : NSFontWeightRegular],
        NSForegroundColorAttributeName: fg
    };
    NSSize ts = [self.title sizeWithAttributes:attrs];
    [self.title drawAtPoint:NSMakePoint(36.0, floor((self.bounds.size.height - ts.height) * 0.5) + 0.5) withAttributes:attrs];
}
- (void)mouseDown:(NSEvent *)event { if (self.onClick) self.onClick(self.tabIndex); }
@end

@interface BSPrefsFolderButton : NSControl
@property (nonatomic, copy) NSString *pathText;
@property (nonatomic, copy) void (^onClick)(void);
@end

@implementation BSPrefsFolderButton
- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:r xRadius:7.0 yRadius:7.0];
    [bs_p_raised() setFill];
    [pill fill];
    [bs_p_border() setStroke];
    pill.lineWidth = 0.85;
    [pill stroke];

    NSColor *icCol = bs_p_muted();
    NSImage *folder = [NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:@"Folder"];
    if (folder) {
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:12.5 weight:NSFontWeightMedium];
        NSImage *sized = [folder imageWithSymbolConfiguration:cfg];
        NSImage *tinted = [NSImage imageWithSize:sized.size flipped:NO drawingHandler:^BOOL(NSRect ir) {
            [sized drawInRect:ir];
            [icCol setFill];
            NSRectFillUsingOperation(ir, NSCompositingOperationSourceAtop);
            return YES;
        }];
        [tinted drawAtPoint:NSMakePoint(10.0, floor((self.bounds.size.height - sized.size.height) * 0.5))
                   fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    }

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: bs_p_text(),
        NSParagraphStyleAttributeName: ps
    };
    NSString *display = self.pathText ?: @"~/Desktop";
    [display drawInRect:NSMakeRect(30.0, floor((self.bounds.size.height - 16.0) * 0.5) + 0.5, self.bounds.size.width - 52.0, 16.0)
         withAttributes:attrs];

    NSImage *chev = [NSImage imageWithSystemSymbolName:@"chevron.down" accessibilityDescription:@"Choose"];
    if (chev) {
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:9.5 weight:NSFontWeightSemibold];
        NSImage *sized = [chev imageWithSymbolConfiguration:cfg];
        NSImage *tinted = [NSImage imageWithSize:sized.size flipped:NO drawingHandler:^BOOL(NSRect ir) {
            [sized drawInRect:ir];
            [icCol setFill];
            NSRectFillUsingOperation(ir, NSCompositingOperationSourceAtop);
            return YES;
        }];
        [tinted drawAtPoint:NSMakePoint(self.bounds.size.width - sized.size.width - 9.0, floor((self.bounds.size.height - sized.size.height) * 0.5))
                   fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    }
}
- (void)mouseDown:(NSEvent *)event { if (self.onClick) self.onClick(); }
@end

@interface BSPrefsCheckRow : NSControl
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) BOOL checked;
@property (nonatomic, copy) void (^onToggle)(BOOL checked);
@end

@implementation BSPrefsCheckRow
- (void)drawRect:(NSRect)dirtyRect {
    CGFloat box = 16.0;
    CGFloat by = floor((self.bounds.size.height - box) * 0.5);
    NSRect br = NSMakeRect(16.0, by, box, box);
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:br xRadius:4.5 yRadius:4.5];
    if (self.checked) {
        [bs_p_text() setFill];
        [p fill];
        NSBezierPath *chk = [NSBezierPath bezierPath];
        chk.lineWidth = 1.85;
        chk.lineCapStyle = NSLineCapStyleRound;
        chk.lineJoinStyle = NSLineJoinStyleRound;
        [chk moveToPoint:NSMakePoint(br.origin.x + 3.8, br.origin.y + 8.0)];
        [chk lineToPoint:NSMakePoint(br.origin.x + 6.8, br.origin.y + 4.8)];
        [chk lineToPoint:NSMakePoint(br.origin.x + 12.2, br.origin.y + 11.4)];
        [bs_p_sidebar() setStroke];
        [chk stroke];
    } else {
        [[NSColor colorWithWhite:1.0 alpha:0.06] setFill];
        [p fill];
        [[NSColor colorWithWhite:1.0 alpha:0.20] setStroke];
        p.lineWidth = 1.0;
        [p stroke];
    }
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: bs_p_text()
    };
    NSSize ts = [self.title sizeWithAttributes:attrs];
    [self.title drawAtPoint:NSMakePoint(42.0, floor((self.bounds.size.height - ts.height) * 0.5) + 0.5) withAttributes:attrs];
}
- (void)mouseDown:(NSEvent *)event {
    self.checked = !self.checked;
    [self setNeedsDisplay:YES];
    if (self.onToggle) self.onToggle(self.checked);
}
@end

@interface BSPrefsSegment : NSControl
@property (nonatomic, strong) NSArray<NSString *> *labels;
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, copy) void (^onChange)(NSInteger idx);
@end

@implementation BSPrefsSegment
- (void)drawRect:(NSRect)dirtyRect {
    NSRect outer = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:outer xRadius:7.0 yRadius:7.0];
    [[NSColor colorWithSRGBRed:0.075 green:0.075 blue:0.088 alpha:1.0] setFill];
    [bg fill];
    [bs_p_border() setStroke];
    bg.lineWidth = 0.75;
    [bg stroke];

    NSUInteger count = MAX((NSUInteger)1, self.labels.count);
    CGFloat pad = 2.5;
    CGFloat segW = (self.bounds.size.width - pad * 2.0) / (CGFloat)count;
    CGFloat segH = self.bounds.size.height - pad * 2.0;

    for (NSUInteger i = 0; i < count; i++) {
        NSRect sr = NSMakeRect(pad + i * segW, pad, segW, segH);
        BOOL on = ((NSInteger)i == self.selectedIndex);
        if (on) {
            NSBezierPath *ap = [NSBezierPath bezierPathWithRoundedRect:sr xRadius:5.0 yRadius:5.0];
            [[NSColor colorWithSRGBRed:0.22 green:0.22 blue:0.25 alpha:1.0] setFill];
            [ap fill];
            [[NSColor colorWithWhite:1.0 alpha:0.12] setStroke];
            ap.lineWidth = 0.6;
            [ap stroke];
        }
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentCenter;
        NSDictionary *attrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:on ? NSFontWeightMedium : NSFontWeightRegular],
            NSForegroundColorAttributeName: on ? bs_p_text() : bs_p_muted(),
            NSParagraphStyleAttributeName: ps
        };
        [self.labels[i] drawInRect:NSMakeRect(sr.origin.x, sr.origin.y + floor((segH - 15.0) * 0.5), sr.size.width, 16.0)
                    withAttributes:attrs];
    }
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSUInteger count = MAX((NSUInteger)1, self.labels.count);
    NSInteger idx = (NSInteger)floor((p.x / fmax(1.0, self.bounds.size.width)) * (CGFloat)count);
    idx = MAX(0, MIN((NSInteger)count - 1, idx));
    self.selectedIndex = idx;
    [self setNeedsDisplay:YES];
    if (self.onChange) self.onChange(idx);
}
@end

// ============================================================================
// Opus Visual Window Background Card
// ============================================================================

@interface BSOpusBgCard : NSControl
@property (nonatomic, copy) NSString *modeKey;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) BOOL selectedCard;
@property (nonatomic, copy) void (^onSelect)(NSString *modeKey);
@end

@implementation BSOpusBgCard

- (void)drawRect:(NSRect)dirtyRect {
    NSRect cardRect = NSMakeRect(2, 26, self.bounds.size.width - 4, self.bounds.size.height - 28);
    NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:cardRect xRadius:9.0 yRadius:9.0];

    [NSGraphicsContext saveGraphicsState];
    [clip addClip];

    if ([self.modeKey isEqualToString:@"wallpaper"]) {
        NSGradient *sky = [[NSGradient alloc] initWithColors:@[
            [NSColor colorWithSRGBRed:0.13 green:0.17 blue:0.28 alpha:1.0],
            [NSColor colorWithSRGBRed:0.22 green:0.28 blue:0.42 alpha:1.0],
            [NSColor colorWithSRGBRed:0.32 green:0.38 blue:0.50 alpha:1.0]
        ]];
        [sky drawInRect:cardRect angle:-90.0];
        NSBezierPath *mtn = [NSBezierPath bezierPath];
        [mtn moveToPoint:NSMakePoint(NSMinX(cardRect), NSMinY(cardRect))];
        [mtn lineToPoint:NSMakePoint(NSMinX(cardRect), NSMinY(cardRect) + cardRect.size.height * 0.42)];
        [mtn lineToPoint:NSMakePoint(NSMinX(cardRect) + cardRect.size.width * 0.28, NSMinY(cardRect) + cardRect.size.height * 0.64)];
        [mtn lineToPoint:NSMakePoint(NSMinX(cardRect) + cardRect.size.width * 0.56, NSMinY(cardRect) + cardRect.size.height * 0.36)];
        [mtn lineToPoint:NSMakePoint(NSMinX(cardRect) + cardRect.size.width * 0.82, NSMinY(cardRect) + cardRect.size.height * 0.60)];
        [mtn lineToPoint:NSMakePoint(NSMaxX(cardRect), NSMinY(cardRect) + cardRect.size.height * 0.40)];
        [mtn lineToPoint:NSMakePoint(NSMaxX(cardRect), NSMinY(cardRect))];
        [mtn closePath];
        [[NSColor colorWithSRGBRed:0.10 green:0.13 blue:0.21 alpha:0.86] setFill];
        [mtn fill];
    } else if ([self.modeKey isEqualToString:@"transparent"]) {
        [[NSColor colorWithSRGBRed:0.18 green:0.18 blue:0.20 alpha:1.0] setFill];
        NSRectFill(cardRect);
        [[NSColor colorWithSRGBRed:0.25 green:0.25 blue:0.28 alpha:1.0] setFill];
        for (CGFloat y = cardRect.origin.y; y < NSMaxY(cardRect); y += 8.0) {
            for (CGFloat x = cardRect.origin.x; x < NSMaxX(cardRect); x += 8.0) {
                int ix = (int)((x - cardRect.origin.x) / 8.0);
                int iy = (int)((y - cardRect.origin.y) / 8.0);
                if ((ix + iy) % 2 == 0) NSRectFill(NSMakeRect(x, y, 8.0, 8.0));
            }
        }
    } else if ([self.modeKey isEqualToString:@"solid"]) {
        [[NSColor colorWithSRGBRed:0.71 green:0.76 blue:0.78 alpha:1.0] setFill];
        NSRectFill(cardRect);
    } else {
        [[NSColor colorWithSRGBRed:0.10 green:0.10 blue:0.12 alpha:1.0] setFill];
        NSRectFill(cardRect);
    }

    CGFloat mw = cardRect.size.width * 0.56;
    CGFloat mh = cardRect.size.height * 0.56;
    NSRect mini = NSMakeRect(NSMidX(cardRect) - mw * 0.5, NSMidY(cardRect) - mh * 0.5, mw, mh);

    if (![self.modeKey isEqualToString:@"trim"]) {
        [NSGraphicsContext saveGraphicsState];
        NSShadow *sh = [[NSShadow alloc] init];
        sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.36];
        sh.shadowBlurRadius = 9.0;
        sh.shadowOffset = NSMakeSize(0, -3.0);
        [sh set];
        [[NSColor colorWithWhite:0.97 alpha:1.0] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:mini xRadius:4.5 yRadius:4.5] fill];
        [NSGraphicsContext restoreGraphicsState];
    } else {
        [[NSColor colorWithWhite:0.97 alpha:1.0] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:mini xRadius:4.5 yRadius:4.5] fill];
        NSRect br = NSInsetRect(mini, -4.5, -4.5);
        NSBezierPath *cr = [NSBezierPath bezierPath];
        cr.lineWidth = 1.4;
        CGFloat cl = 7.5;
        [cr moveToPoint:NSMakePoint(NSMinX(br), NSMaxY(br) - cl)]; [cr lineToPoint:NSMakePoint(NSMinX(br), NSMaxY(br))]; [cr lineToPoint:NSMakePoint(NSMinX(br) + cl, NSMaxY(br))];
        [cr moveToPoint:NSMakePoint(NSMaxX(br) - cl, NSMaxY(br))]; [cr lineToPoint:NSMakePoint(NSMaxX(br), NSMaxY(br))]; [cr lineToPoint:NSMakePoint(NSMaxX(br), NSMaxY(br) - cl)];
        [cr moveToPoint:NSMakePoint(NSMaxX(br), NSMinY(br) + cl)]; [cr lineToPoint:NSMakePoint(NSMaxX(br), NSMinY(br))]; [cr lineToPoint:NSMakePoint(NSMaxX(br) - cl, NSMinY(br))];
        [cr moveToPoint:NSMakePoint(NSMinX(br) + cl, NSMinY(br))]; [cr lineToPoint:NSMakePoint(NSMinX(br), NSMinY(br))]; [cr lineToPoint:NSMakePoint(NSMinX(br), NSMinY(br) + cl)];
        [[NSColor colorWithWhite:0.86 alpha:1.0] setStroke];
        [cr stroke];
    }

    CGFloat dotY = NSMaxY(mini) - 9.5;
    CGFloat dotX = mini.origin.x + 6.5;
    NSArray<NSColor *> *dots = @[
        [NSColor colorWithSRGBRed:1.0 green:0.37 blue:0.34 alpha:1.0],
        [NSColor colorWithSRGBRed:1.0 green:0.74 blue:0.18 alpha:1.0],
        [NSColor colorWithSRGBRed:0.15 green:0.79 blue:0.25 alpha:1.0]
    ];
    for (NSUInteger i = 0; i < 3; i++) {
        [dots[i] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(dotX + i * 6.8, dotY, 4.4, 4.4)] fill];
    }
    [[NSColor colorWithSRGBRed:0.10 green:0.36 blue:0.30 alpha:1.0] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMaxX(mini) - 19, NSMinY(mini) + 6, 13, 6) xRadius:2 yRadius:2] fill];

    [NSGraphicsContext restoreGraphicsState];

    if (self.selectedCard) {
        NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(cardRect, 0.5, 0.5) xRadius:9.0 yRadius:9.0];
        [[NSColor colorWithWhite:0.95 alpha:0.92] setStroke];
        ring.lineWidth = 1.75;
        [ring stroke];
    } else {
        [[NSColor colorWithWhite:1.0 alpha:0.12] setStroke];
        clip.lineWidth = 1.0;
        [clip stroke];
    }

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:self.selectedCard ? NSFontWeightMedium : NSFontWeightRegular],
        NSForegroundColorAttributeName: self.selectedCard ? bs_p_text() : bs_p_muted()
    };
    [self.title drawAtPoint:NSMakePoint(4, 4) withAttributes:attrs];
}
- (void)mouseDown:(NSEvent *)event { if (self.onSelect) self.onSelect(self.modeKey); }
@end

// ============================================================================
// Sleek Dark Toggle Switch (Opus Style)
// ============================================================================

@interface BSOpusSwitch : NSControl
@property (nonatomic, assign) BOOL on;
@property (nonatomic, copy) void (^onToggle)(BOOL isOn);
@end

@implementation BSOpusSwitch
- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSMakeRect(0, 2, 36, 20);
    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10];
    [(self.on ? bs_p_ink() : [NSColor colorWithWhite:1.0 alpha:0.16]) setFill];
    [pill fill];
    CGFloat kx = self.on ? 18.0 : 2.0;
    [[NSColor whiteColor] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(kx, 4.0, 16.0, 16.0)] fill];
}
- (void)mouseDown:(NSEvent *)event {
    self.on = !self.on;
    [self setNeedsDisplay:YES];
    if (self.onToggle) self.onToggle(self.on);
}
@end

// ============================================================================
// Opus Multi-Keycap Hotkey Recorder Row (Tactile Individual <kbd> Caps!)
// ============================================================================

@interface BSOpusHotkeyRecorder : NSView
@property (nonatomic, assign) int32_t keyCode;
@property (nonatomic, assign) uint32_t carbonMods;
@property (nonatomic, assign) BOOL recording;
@property (nonatomic, copy) void (^onChange)(int32_t keyCode, uint32_t carbonMods);
@end

@implementation BSOpusHotkeyRecorder

- (BOOL)acceptsFirstResponder { return YES; }

- (void)drawRect:(NSRect)dirtyRect {
    if (self.recording) {
        NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:r xRadius:6.0 yRadius:6.0];
        [[bs_p_ink() colorWithAlphaComponent:0.18] setFill];
        [pill fill];
        [bs_p_ink() setStroke];
        pill.lineWidth = 1.25;
        [pill stroke];
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentCenter;
        [@"Press keys…" drawInRect:NSMakeRect(4, floor((self.bounds.size.height - 15.0) * 0.5), self.bounds.size.width - 8, 16)
                    withAttributes:@{
                        NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
                        NSForegroundColorAttributeName: [NSColor whiteColor],
                        NSParagraphStyleAttributeName: ps
                    }];
        return;
    }

    if (self.keyCode < 0) {
        NSRect r = NSMakeRect(self.bounds.size.width - 74, 1, 73, self.bounds.size.height - 2);
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:r xRadius:6.0 yRadius:6.0];
        [[NSColor colorWithWhite:1.0 alpha:0.05] setFill];
        [pill fill];
        [[NSColor colorWithWhite:1.0 alpha:0.10] setStroke];
        pill.lineWidth = 0.75;
        [pill stroke];
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentCenter;
        [@"Record" drawInRect:NSMakeRect(r.origin.x, floor((self.bounds.size.height - 15.0) * 0.5), r.size.width, 16)
               withAttributes:@{
                   NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
                   NSForegroundColorAttributeName: bs_p_muted(),
                   NSParagraphStyleAttributeName: ps
               }];
        return;
    }

    // Draw crisp individual Opus-style keycaps right-aligned!
    NSString *full = bs_hotkey_display_string(self.keyCode, self.carbonMods);
    NSMutableArray<NSString *> *caps = [NSMutableArray array];
    [full enumerateSubstringsInRange:NSMakeRange(0, full.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *sub, NSRange r, NSRange er, BOOL *stop) {
        if (sub.length > 0) [caps addObject:sub];
    }];

    CGFloat rx = self.bounds.size.width;
    CGFloat capH = 22.0;
    CGFloat cy = floor((self.bounds.size.height - capH) * 0.5);
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: bs_p_text()
    };
    for (NSInteger i = (NSInteger)caps.count - 1; i >= 0; i--) {
        NSString *tok = caps[i];
        NSSize ts = [tok sizeWithAttributes:attrs];
        CGFloat cw = fmax(22.0, ceil(ts.width) + 10.0);
        rx -= cw;
        NSRect cr = NSMakeRect(rx, cy, cw, capH);
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(cr, 0.5, 0.5) xRadius:5.0 yRadius:5.0];
        [[NSColor colorWithWhite:1.0 alpha:0.08] setFill];
        [p fill];
        [[NSColor colorWithWhite:1.0 alpha:0.14] setStroke];
        p.lineWidth = 0.75;
        [p stroke];
        [tok drawAtPoint:NSMakePoint(cr.origin.x + floor((cw - ts.width) * 0.5), cy + floor((capH - ts.height) * 0.5) + 0.5)
          withAttributes:attrs];
        rx -= 4.0;
    }
}

- (void)mouseDown:(NSEvent *)event {
    self.recording = !self.recording;
    if (self.recording) [self.window makeFirstResponder:self];
    [self setNeedsDisplay:YES];
}

- (void)rightMouseDown:(NSEvent *)event {
    self.recording = NO; self.keyCode = -1; self.carbonMods = 0; [self setNeedsDisplay:YES];
    if (self.onChange) self.onChange(-1, 0);
}

- (BOOL)resignFirstResponder { self.recording = NO; [self setNeedsDisplay:YES]; return [super resignFirstResponder]; }

- (void)keyDown:(NSEvent *)event {
    if (!self.recording) { [super keyDown:event]; return; }
    if (event.keyCode == kVK_Escape) { self.recording = NO; [self setNeedsDisplay:YES]; return; }
    if (event.keyCode == kVK_Delete) {
        self.recording = NO; self.keyCode = -1; self.carbonMods = 0; [self setNeedsDisplay:YES];
        if (self.onChange) self.onChange(-1, 0);
        return;
    }
    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    uint32_t cMods = 0;
    if (flags & NSEventModifierFlagCommand) cMods |= cmdKey;
    if (flags & NSEventModifierFlagShift)   cMods |= shiftKey;
    if (flags & NSEventModifierFlagOption)  cMods |= optionKey;
    if (flags & NSEventModifierFlagControl) cMods |= controlKey;
    if (cMods == 0) { NSBeep(); return; }
    self.keyCode = (int32_t)event.keyCode;
    self.carbonMods = cMods;
    self.recording = NO;
    [self setNeedsDisplay:YES];
    if (self.onChange) self.onChange(self.keyCode, self.carbonMods);
}

@end

// ============================================================================
// Opus-Style Preferences Window Controller (Spacious, Tactile, Uncramped!)
// ============================================================================

@interface BSPrefsWindowController : NSWindowController <NSWindowDelegate>
@property (nonatomic, assign) NSInteger activeTab;
@property (nonatomic, strong) NSMutableArray<BSPrefsNavRow *> *navRows;
@property (nonatomic, strong) NSView *paneHost;
@property (nonatomic, strong) NSMutableArray<BSOpusBgCard *> *bgCards;
@property (nonatomic, strong) BSPrefsFolderButton *folderBtn;
@property (nonatomic, strong) NSTextField *maxHeightValLbl;
@property (nonatomic, strong) NSTextField *fmtNoteLbl;
@end

static BSPrefsWindowController *gPrefsController = nil;

@implementation BSPrefsWindowController

- (instancetype)init {
    CGFloat w = 856.0, h = 656.0;
    NSScreen *scr = [NSScreen mainScreen];
    NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1440, 900);
    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(NSMidX(vf) - w * 0.5, NSMidY(vf) - h * 0.5, w, h)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
                    backing:NSBackingStoreBuffered defer:NO];
    win.title = @"Settings";
    win.titleVisibility = NSWindowTitleHidden;
    win.titlebarAppearsTransparent = YES;
    win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    win.backgroundColor = bs_p_surface();

    self = [super initWithWindow:win];
    if (self) {
        win.delegate = self;
        _navRows = [NSMutableArray array];
        [self buildChrome];
        [self switchToTab:0];
    }
    return self;
}

- (void)buildChrome {
    NSView *root = self.window.contentView;
    root.wantsLayer = YES;
    root.layer.backgroundColor = bs_p_surface().CGColor;
    CGFloat W = root.bounds.size.width;
    CGFloat H = root.bounds.size.height;
    CGFloat sideW = 186.0;

    // Left Sidebar with generous internal padding!
    BSPrefsCardView *side = [[BSPrefsCardView alloc] initWithFrame:NSMakeRect(0, 0, sideW, H)];
    side.fillColor = bs_p_sidebar();
    side.cornerRadius = 0.0;

    NSView *sideBorder = [[NSView alloc] initWithFrame:NSMakeRect(sideW - 1, 0, 1, H)];
    sideBorder.wantsLayer = YES;
    sideBorder.layer.backgroundColor = bs_p_border().CGColor;
    [side addSubview:sideBorder];

    NSArray *tabs = @[
        @[@"General",   @"slider.horizontal.3"],
        @[@"Hotkeys",   @"keyboard"],
        @[@"Uploading", @"arrow.up.to.line"],
        @[@"Advanced",  @"terminal"],
    ];
    CGFloat y = H - 88.0;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < tabs.count; i++) {
        BSPrefsNavRow *row = [[BSPrefsNavRow alloc] initWithFrame:NSMakeRect(14, y, sideW - 28, 36)];
        row.title = tabs[i][0];
        row.symbolName = tabs[i][1];
        row.tabIndex = (NSInteger)i;
        row.onClick = ^(NSInteger idx) { [weakSelf switchToTab:idx]; };
        [side addSubview:row];
        [self.navRows addObject:row];
        y -= 42.0;
    }

    NSTextField *ver = [NSTextField labelWithString:@"Lancet 0.1"];
    ver.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
    ver.textColor = [NSColor colorWithWhite:0.44 alpha:1.0];
    ver.frame = NSMakeRect(22, 18, 130, 16);
    [side addSubview:ver];

    [root addSubview:side];

    self.paneHost = [[NSView alloc] initWithFrame:NSMakeRect(sideW, 0, W - sideW, H)];
    [root addSubview:self.paneHost];
}

- (void)switchToTab:(NSInteger)tab {
    self.activeTab = tab;
    for (BSPrefsNavRow *r in self.navRows) {
        r.active = (r.tabIndex == tab);
        [r setNeedsDisplay:YES];
    }
    for (NSView *sub in [self.paneHost.subviews copy]) [sub removeFromSuperview];
    switch (tab) {
        case 0: [self buildGeneralPane]; break;
        case 1: [self buildHotkeysPane]; break;
        case 2: [self buildUploadingPane]; break;
        default: [self buildAdvancedPane]; break;
    }
}

- (BSPrefsCardView *)makeCardFrame:(NSRect)frame {
    BSPrefsCardView *c = [[BSPrefsCardView alloc] initWithFrame:frame];
    c.fillColor = bs_p_card();
    c.strokeColor = bs_p_border();
    c.cornerRadius = 11.0;
    return c;
}

- (void)addDividerTo:(NSView *)card atY:(CGFloat)y {
    NSView *d = [[NSView alloc] initWithFrame:NSMakeRect(16, y, card.bounds.size.width - 32, 1)];
    d.wantsLayer = YES;
    d.layer.backgroundColor = bs_p_divider().CGColor;
    [card addSubview:d];
}

- (NSTextField *)sectionHeading:(NSString *)text at:(NSRect)r {
    NSTextField *l = [NSTextField labelWithString:text];
    l.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    l.textColor = bs_p_muted();
    l.frame = r;
    return l;
}

- (void)addShortcutRowTo:(NSView *)card y:(CGFloat)y rowH:(CGFloat)rowH title:(NSString *)title keyCode:(int32_t)kc mods:(uint32_t)mods action:(BSHotkeyAction)act {
    CGFloat w = card.bounds.size.width;
    NSTextField *lbl = [NSTextField labelWithString:title];
    lbl.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    lbl.textColor = bs_p_text();
    lbl.frame = NSMakeRect(16, y + floor((rowH - 17.0) * 0.5), w - 144, 17);
    [card addSubview:lbl];

    BSOpusHotkeyRecorder *rec = [[BSOpusHotkeyRecorder alloc] initWithFrame:NSMakeRect(w - 126, y + floor((rowH - 24.0) * 0.5), 110, 24)];
    rec.keyCode = kc;
    rec.carbonMods = mods;
    rec.onChange = ^(int32_t newKC, uint32_t newMods) {
        BSAppSettings *cfg = [BSAppSettings shared];
        switch (act) {
            case BSHotkeyFullscreen:   cfg.hkFullscreenKey = newKC;   cfg.hkFullscreenMod = newMods; break;
            case BSHotkeyArea:         cfg.hkAreaKey = newKC;         cfg.hkAreaMod = newMods; break;
            case BSHotkeyRepeatArea:   cfg.hkRepeatAreaKey = newKC;   cfg.hkRepeatAreaMod = newMods; break;
            case BSHotkeyAnyWindow:    cfg.hkAnyWindowKey = newKC;    cfg.hkAnyWindowMod = newMods; break;
            case BSHotkeyActiveWindow: cfg.hkActiveWindowKey = newKC; cfg.hkActiveWindowMod = newMods; break;
            case BSHotkeyScrolling:    cfg.hkScrollingKey = newKC;    cfg.hkScrollingMod = newMods; break;
            case BSHotkeyShowApp:      cfg.hkShowAppKey = newKC;      cfg.hkShowAppMod = newMods; break;
            case BSHotkeyOcrQr:        cfg.hkOcrQrKey = newKC;        cfg.hkOcrQrMod = newMods; break;
        }
        [cfg saveToBlood];
    };
    [card addSubview:rec];
}

// ============================================================================
// Tab 0: General (Spacious Opus Two-Column Layout!)
// ============================================================================

- (void)buildGeneralPane {
    BSAppSettings *s = [BSAppSettings shared];
    NSView *host = self.paneHost;
    CGFloat W = host.bounds.size.width;
    CGFloat H = host.bounds.size.height;
    CGFloat pad = 30.0;
    CGFloat innerW = W - pad * 2.0;

    NSTextField *title = [NSTextField labelWithString:@"General"];
    title.font = [NSFont systemFontOfSize:20.0 weight:NSFontWeightSemibold];
    title.textColor = bs_p_text();
    title.frame = NSMakeRect(pad, H - 56, 200, 26);
    [host addSubview:title];

    [host addSubview:[self sectionHeading:@"Window background" at:NSMakeRect(pad, H - 86, 200, 16)]];
    self.bgCards = [NSMutableArray array];
    NSArray *cards = @[
        @[@"wallpaper",   @"Wallpaper"],
        @[@"transparent", @"Transparent"],
        @[@"solid",       @"Solid Color"],
        @[@"trim",        @"Trim shadow"]
    ];
    CGFloat gap = 14.0;
    CGFloat cardW = floor((innerW - gap * 3.0) / 4.0);
    CGFloat cardH = 112.0;
    CGFloat cardY = H - 96.0 - cardH;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < cards.count; i++) {
        BSOpusBgCard *c = [[BSOpusBgCard alloc] initWithFrame:NSMakeRect(pad + i * (cardW + gap), cardY, cardW, cardH)];
        c.modeKey = cards[i][0];
        c.title = cards[i][1];
        c.selectedCard = [s.windowBg isEqualToString:c.modeKey];
        c.onSelect = ^(NSString *mk) {
            [BSAppSettings shared].windowBg = mk;
            [[BSAppSettings shared] saveToBlood];
            for (BSOpusBgCard *x in weakSelf.bgCards) {
                x.selectedCard = [x.modeKey isEqualToString:mk];
                [x setNeedsDisplay:YES];
            }
        };
        [host addSubview:c];
        [self.bgCards addObject:c];
    }

    // Two-column grid below Window Background
    CGFloat colGap = 20.0;
    CGFloat colW = floor((innerW - colGap) * 0.5);
    CGFloat leftX = pad;
    CGFloat rightX = pad + colW + colGap;
    CGFloat colTop = cardY - 22.0;

    // --- LEFT COLUMN: Files (174pt tall, 3 airy rows) ---
    [host addSubview:[self sectionHeading:@"Files" at:NSMakeRect(leftX, colTop - 16, colW, 16)]];
    NSView *filesCard = [self makeCardFrame:NSMakeRect(leftX, colTop - 196, colW, 172)];
    [host addSubview:filesCard];

    // Row 1 (y: 120..172 = 52pt): Save to
    NSTextField *saveLbl = [NSTextField labelWithString:@"Save to"];
    saveLbl.font = [NSFont systemFontOfSize:12.5];
    saveLbl.textColor = bs_p_text();
    saveLbl.frame = NSMakeRect(16, 137, 62, 18);
    [filesCard addSubview:saveLbl];

    BSPrefsFolderButton *fBtn = [[BSPrefsFolderButton alloc] initWithFrame:NSMakeRect(94, 131, colW - 110, 30)];
    fBtn.pathText = s.screenshotsFolder.stringByAbbreviatingWithTildeInPath;
    fBtn.onClick = ^{ [weakSelf pickFolder:nil]; };
    [filesCard addSubview:fBtn];
    self.folderBtn = fBtn;
    [self addDividerTo:filesCard atY:118];

    // Row 2 (y: 60..118 = 58pt): Format
    NSTextField *fmtLbl = [NSTextField labelWithString:@"Format"];
    fmtLbl.font = [NSFont systemFontOfSize:12.5];
    fmtLbl.textColor = bs_p_text();
    fmtLbl.frame = NSMakeRect(16, 92, 110, 17);
    [filesCard addSubview:fmtLbl];

    NSTextField *fmtNote = [NSTextField labelWithString:[s.saveFormat isEqualToString:@"png"] ? @"Lossless PNG" : @"JPEG photos, PNG UI"];
    fmtNote.font = [NSFont systemFontOfSize:11.0];
    fmtNote.textColor = bs_p_muted();
    fmtNote.frame = NSMakeRect(16, 72, 148, 15);
    [filesCard addSubview:fmtNote];
    self.fmtNoteLbl = fmtNote;

    BSPrefsSegment *fmtSeg = [[BSPrefsSegment alloc] initWithFrame:NSMakeRect(colW - 122, 76, 106, 28)];
    fmtSeg.labels = @[@"PNG", @"Auto"];
    fmtSeg.selectedIndex = [s.saveFormat isEqualToString:@"png"] ? 0 : 1;
    fmtSeg.onChange = ^(NSInteger idx) {
        BOOL isPng = (idx == 0);
        [BSAppSettings shared].saveFormat = isPng ? @"png" : @"auto";
        [[BSAppSettings shared] saveToBlood];
        weakSelf.fmtNoteLbl.stringValue = isPng ? @"Lossless PNG" : @"JPEG photos, PNG UI";
    };
    [filesCard addSubview:fmtSeg];
    [self addDividerTo:filesCard atY:60];

    // Row 3 (y: 0..60 = 60pt): Downscale Retina
    NSTextField *retLbl = [NSTextField labelWithString:@"Downscale Retina to 1×"];
    retLbl.font = [NSFont systemFontOfSize:12.5];
    retLbl.textColor = bs_p_text();
    retLbl.frame = NSMakeRect(16, 33, 196, 17);
    [filesCard addSubview:retLbl];

    NSTextField *retSub = [NSTextField labelWithString:@"Half the pixels, smaller files"];
    retSub.font = [NSFont systemFontOfSize:11.0];
    retSub.textColor = bs_p_muted();
    retSub.frame = NSMakeRect(16, 13, 196, 15);
    [filesCard addSubview:retSub];

    BSOpusSwitch *retSw = [[BSOpusSwitch alloc] initWithFrame:NSMakeRect(colW - 52, 18, 36, 24)];
    retSw.on = s.downscaleRetina;
    retSw.onToggle = ^(BOOL isOn) {
        [BSAppSettings shared].downscaleRetina = isOn;
        [[BSAppSettings shared] saveToBlood];
    };
    [filesCard addSubview:retSw];

    // Scrolling capture card (116pt tall, 2 airy rows)
    CGFloat scTop = colTop - 220;
    [host addSubview:[self sectionHeading:@"Scrolling capture" at:NSMakeRect(leftX, scTop - 16, colW, 16)]];
    NSView *scrollCard = [self makeCardFrame:NSMakeRect(leftX, scTop - 140, colW, 116)];
    [host addSubview:scrollCard];

    NSTextField *mhLbl = [NSTextField labelWithString:@"Max height"];
    mhLbl.font = [NSFont systemFontOfSize:12.5];
    mhLbl.textColor = bs_p_text();
    mhLbl.frame = NSMakeRect(16, 78, 76, 18);
    [scrollCard addSubview:mhLbl];

    NSSlider *mhSl = [NSSlider sliderWithValue:s.scrollMaxHeight minValue:4000 maxValue:40000 target:self action:@selector(maxHeightSliderChanged:)];
    mhSl.frame = NSMakeRect(94, 76, colW - 184, 22);
    [scrollCard addSubview:mhSl];

    NSNumberFormatter *nf = [[NSNumberFormatter alloc] init];
    nf.numberStyle = NSNumberFormatterDecimalStyle;
    NSTextField *mhVal = [NSTextField labelWithString:[NSString stringWithFormat:@"%@ px", [nf stringFromNumber:@(s.scrollMaxHeight)]]];
    mhVal.font = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightMedium];
    mhVal.textColor = bs_p_muted();
    mhVal.alignment = NSTextAlignmentRight;
    mhVal.frame = NSMakeRect(colW - 86, 78, 70, 16);
    [scrollCard addSubview:mhVal];
    self.maxHeightValLbl = mhVal;
    [self addDividerTo:scrollCard atY:58];

    NSTextField *spLbl = [NSTextField labelWithString:@"Speed"];
    spLbl.font = [NSFont systemFontOfSize:12.5];
    spLbl.textColor = bs_p_text();
    spLbl.frame = NSMakeRect(16, 20, 64, 18);
    [scrollCard addSubview:spLbl];

    BSPrefsSegment *spSeg = [[BSPrefsSegment alloc] initWithFrame:NSMakeRect(colW - 184, 15, 168, 28)];
    spSeg.labels = @[@"Slow", @"Medium", @"Fast"];
    spSeg.selectedIndex = (s.scrollSpeed < 45) ? 0 : (s.scrollSpeed > 80 ? 2 : 1);
    spSeg.onChange = ^(NSInteger idx) {
        [BSAppSettings shared].scrollSpeed = (idx == 0) ? 30 : (idx == 1 ? 65 : 95);
        [[BSAppSettings shared] saveToBlood];
    };
    [scrollCard addSubview:spSeg];

    // --- RIGHT COLUMN: After a screenshot (144pt) + Capture shortcuts (198pt) ---
    [host addSubview:[self sectionHeading:@"After a screenshot" at:NSMakeRect(rightX, colTop - 16, colW, 16)]];
    NSView *afterCard = [self makeCardFrame:NSMakeRect(rightX, colTop - 168, colW, 144)];
    [host addSubview:afterCard];

    NSArray *checks = @[
        @[@"Open in editor",      @(s.afterShow),          @(1)],
        @[@"Copy to clipboard",   @(s.afterCopy),          @(2)],
        @[@"Save to folder",      @(s.afterSave),          @(3)],
        @[@"Copy & close on Esc", @(s.escCopiesClipboard), @(4)],
    ];
    CGFloat cy = 108.0;
    for (NSUInteger i = 0; i < checks.count; i++) {
        NSArray *ch = checks[i];
        BSPrefsCheckRow *cr = [[BSPrefsCheckRow alloc] initWithFrame:NSMakeRect(0, cy, colW, 34)];
        cr.title = ch[0];
        cr.checked = [ch[1] boolValue];
        NSInteger tag = [ch[2] integerValue];
        cr.onToggle = ^(BOOL on) {
            BSAppSettings *cfg = [BSAppSettings shared];
            if (tag == 1) cfg.afterShow = on;
            else if (tag == 2) cfg.afterCopy = on;
            else if (tag == 3) cfg.afterSave = on;
            else if (tag == 4) cfg.escCopiesClipboard = on;
            [cfg saveToBlood];
        };
        [afterCard addSubview:cr];
        cy -= 34.0;
    }

    // Capture shortcuts right on General (5 spacious 38pt rows = 192pt)
    CGFloat hkTop = colTop - 190;
    [host addSubview:[self sectionHeading:@"Capture shortcuts" at:NSMakeRect(rightX, hkTop - 16, colW, 16)]];
    NSView *hkCard = [self makeCardFrame:NSMakeRect(rightX, hkTop - 216, colW, 192)];
    [host addSubview:hkCard];

    NSArray *quickHK = @[
        @[@"Fullscreen",      @(s.hkFullscreenKey),   @(s.hkFullscreenMod),   @(BSHotkeyFullscreen)],
        @[@"Area",            @(s.hkAreaKey),         @(s.hkAreaMod),         @(BSHotkeyArea)],
        @[@"Active Window",   @(s.hkActiveWindowKey), @(s.hkActiveWindowMod), @(BSHotkeyActiveWindow)],
        @[@"Scrolling",       @(s.hkScrollingKey),    @(s.hkScrollingMod),    @(BSHotkeyScrolling)],
        @[@"Instant Text/QR", @(s.hkOcrQrKey),        @(s.hkOcrQrMod),        @(BSHotkeyOcrQr)],
    ];
    CGFloat hy = 152.0;
    for (NSUInteger i = 0; i < quickHK.count; i++) {
        NSArray *r = quickHK[i];
        [self addShortcutRowTo:hkCard y:hy rowH:38.0 title:r[0] keyCode:[r[1] intValue] mods:[r[2] unsignedIntValue] action:(BSHotkeyAction)[r[3] integerValue]];
        if (i + 1 < quickHK.count) [self addDividerTo:hkCard atY:hy - 1];
        hy -= 38.0;
    }
}

// ============================================================================
// Tab 1: Hotkeys
// ============================================================================

- (void)buildHotkeysPane {
    BSAppSettings *s = [BSAppSettings shared];
    NSView *host = self.paneHost;
    CGFloat W = host.bounds.size.width, H = host.bounds.size.height, pad = 30.0;
    CGFloat innerW = W - pad * 2.0;

    NSTextField *title = [NSTextField labelWithString:@"Hotkeys"];
    title.font = [NSFont systemFontOfSize:20.0 weight:NSFontWeightSemibold];
    title.textColor = bs_p_text();
    title.frame = NSMakeRect(pad, H - 56, 200, 26);
    [host addSubview:title];

    NSTextField *note = [NSTextField labelWithString:@"Click any shortcut pill, then press new keys. Right-click or Delete clears. Esc cancels."];
    note.font = [NSFont systemFontOfSize:12.0];
    note.textColor = bs_p_muted();
    note.frame = NSMakeRect(pad, H - 82, innerW, 18);
    [host addSubview:note];

    NSButton *sysBtn = [NSButton buttonWithTitle:@"System Settings…" target:self action:@selector(openSystemKeyboardSettings:)];
    sysBtn.bezelStyle = NSBezelStyleRounded;
    sysBtn.frame = NSMakeRect(W - pad - 138, H - 60, 138, 28);
    [host addSubview:sysBtn];

    CGFloat colGap = 20.0;
    CGFloat colW = floor((innerW - colGap) * 0.5);
    CGFloat topY = H - 118.0;
    CGFloat cardH = 312.0;

    [host addSubview:[self sectionHeading:@"Global Capture" at:NSMakeRect(pad, topY, colW, 16)]];
    NSView *capCard = [self makeCardFrame:NSMakeRect(pad, topY - cardH - 8, colW, cardH)];
    [host addSubview:capCard];

    NSArray *rows = @[
        @[@"Fullscreen",         @(s.hkFullscreenKey),   @(s.hkFullscreenMod),   @(BSHotkeyFullscreen)],
        @[@"Area (Section)",     @(s.hkAreaKey),         @(s.hkAreaMod),         @(BSHotkeyArea)],
        @[@"Repeat Area",        @(s.hkRepeatAreaKey),   @(s.hkRepeatAreaMod),   @(BSHotkeyRepeatArea)],
        @[@"Any Window",         @(s.hkAnyWindowKey),    @(s.hkAnyWindowMod),    @(BSHotkeyAnyWindow)],
        @[@"Active Window",      @(s.hkActiveWindowKey), @(s.hkActiveWindowMod), @(BSHotkeyActiveWindow)],
        @[@"Scrolling",          @(s.hkScrollingKey),    @(s.hkScrollingMod),    @(BSHotkeyScrolling)],
        @[@"Show Lancet",     @(s.hkShowAppKey),      @(s.hkShowAppMod),      @(BSHotkeyShowApp)],
        @[@"Instant Text / QR",  @(s.hkOcrQrKey),        @(s.hkOcrQrMod),        @(BSHotkeyOcrQr)],
    ];
    CGFloat y = cardH - 39.0;
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSArray *r = rows[i];
        [self addShortcutRowTo:capCard y:y rowH:38.0 title:r[0] keyCode:[r[1] intValue] mods:[r[2] unsignedIntValue] action:(BSHotkeyAction)[r[3] integerValue]];
        if (i + 1 < rows.count) [self addDividerTo:capCard atY:y - 1];
        y -= 39.0;
    }

    CGFloat rx = pad + colW + colGap;
    [host addSubview:[self sectionHeading:@"Editor & Quick Actions" at:NSMakeRect(rx, topY, colW, 16)]];
    NSView *edCard = [self makeCardFrame:NSMakeRect(rx, topY - cardH - 8, colW, cardH)];
    [host addSubview:edCard];

    NSArray *edRows = @[
        @[@"Quick Actions Palette",   @"⌘ K"],
        @[@"Copy & Close",            @"ESC"],
        @[@"Copy Hovered Color",      @"Tab"],
        @[@"Arrow / Text / Ruler",    @"A / T / D"],
        @[@"Magnifier / Blur",        @"M / B"],
        @[@"Highlighter / Spotlight", @"H / S"],
        @[@"Counter / Oval / Line",   @"C / O / L"],
        @[@"Add Capture / Paste",     @"⌘A / ⌘V"],
    ];
    CGFloat ey = cardH - 39.0;
    for (NSUInteger i = 0; i < edRows.count; i++) {
        NSTextField *l = [NSTextField labelWithString:edRows[i][0]];
        l.font = [NSFont systemFontOfSize:12.5];
        l.textColor = bs_p_text();
        l.frame = NSMakeRect(16, ey + 10, colW - 114, 18);
        [edCard addSubview:l];

        NSTextField *k = [NSTextField labelWithString:edRows[i][1]];
        k.font = [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightMedium];
        k.textColor = bs_p_muted();
        k.alignment = NSTextAlignmentRight;
        k.frame = NSMakeRect(colW - 102, ey + 10, 86, 18);
        [edCard addSubview:k];

        if (i + 1 < edRows.count) [self addDividerTo:edCard atY:ey - 1];
        ey -= 39.0;
    }
}

// ============================================================================
// Tab 2: Uploading
// ============================================================================

- (void)buildUploadingPane {
    BSAppSettings *s = [BSAppSettings shared];
    NSView *host = self.paneHost;
    CGFloat W = host.bounds.size.width, H = host.bounds.size.height, pad = 30.0;

    NSTextField *title = [NSTextField labelWithString:@"Uploading"];
    title.font = [NSFont systemFontOfSize:20.0 weight:NSFontWeightSemibold];
    title.textColor = bs_p_text();
    title.frame = NSMakeRect(pad, H - 56, 200, 26);
    [host addSubview:title];

    NSTextField *note = [NSTextField labelWithString:@"Uploads stay off until you add a destination. All captures remain local on your Mac."];
    note.font = [NSFont systemFontOfSize:12.5];
    note.textColor = bs_p_muted();
    note.frame = NSMakeRect(pad, H - 86, W - pad * 2, 18);
    [host addSubview:note];

    NSView *card = [self makeCardFrame:NSMakeRect(pad, H - 186, W - pad * 2, 80)];
    [host addSubview:card];

    NSTextField *epLbl = [NSTextField labelWithString:@"Webhook / S3 endpoint"];
    epLbl.font = [NSFont systemFontOfSize:12.5];
    epLbl.textColor = bs_p_text();
    epLbl.frame = NSMakeRect(16, 30, 174, 18);
    [card addSubview:epLbl];

    NSTextField *ep = [[NSTextField alloc] initWithFrame:NSMakeRect(198, 26, card.bounds.size.width - 214, 28)];
    ep.placeholderString = @"https://…";
    ep.stringValue = s.uploadEndpoint ?: @"";
    ep.target = self;
    ep.action = @selector(endpointChanged:);
    [card addSubview:ep];
}

// ============================================================================
// Tab 3: Advanced
// ============================================================================

- (void)buildAdvancedPane {
    BSAppSettings *s = [BSAppSettings shared];
    NSView *host = self.paneHost;
    CGFloat W = host.bounds.size.width, H = host.bounds.size.height, pad = 30.0;

    NSTextField *title = [NSTextField labelWithString:@"Advanced"];
    title.font = [NSFont systemFontOfSize:20.0 weight:NSFontWeightSemibold];
    title.textColor = bs_p_text();
    title.frame = NSMakeRect(pad, H - 56, 200, 26);
    [host addSubview:title];

    NSView *card = [self makeCardFrame:NSMakeRect(pad, H - 322, W - pad * 2, 240)];
    [host addSubview:card];

    NSArray *switches = @[
        @[@"Launch at startup",        @(s.launchAtStartup), @(1)],
        @[@"Crosshair guides on Area", @(s.showCrosshair),   @(2)],
        @[@"Play capture sound",       @(s.playSound),       @(3)],
        @[@"Copy at Retina (2×)",      @(s.copyAsRetina),    @(4)],
    ];
    CGFloat y = 192.0;
    for (NSArray *sw in switches) {
        NSTextField *l = [NSTextField labelWithString:sw[0]];
        l.font = [NSFont systemFontOfSize:12.5];
        l.textColor = bs_p_text();
        l.frame = NSMakeRect(16, y + 6, 300, 18);
        [card addSubview:l];

        BSOpusSwitch *tog = [[BSOpusSwitch alloc] initWithFrame:NSMakeRect(card.bounds.size.width - 52, y + 2, 36, 24)];
        tog.on = [sw[1] boolValue];
        NSInteger tag = [sw[2] integerValue];
        tog.onToggle = ^(BOOL isOn) {
            BSAppSettings *cfg = [BSAppSettings shared];
            if (tag == 1) { cfg.launchAtStartup = isOn; bs_app_update_launch_at_startup(isOn); }
            else if (tag == 2) cfg.showCrosshair = isOn;
            else if (tag == 3) cfg.playSound = isOn;
            else if (tag == 4) cfg.copyAsRetina = isOn;
            [cfg saveToBlood];
        };
        [card addSubview:tog];
        [self addDividerTo:card atY:y - 8];
        y -= 46.0;
    }

    NSTextField *cfgLbl = [NSTextField labelWithString:@"Settings file  •  ~/.config/lancet/settings.json"];
    cfgLbl.font = [NSFont systemFontOfSize:12.0];
    cfgLbl.textColor = bs_p_muted();
    cfgLbl.frame = NSMakeRect(16, 16, 360, 18);
    [card addSubview:cfgLbl];

    NSButton *revealBtn = [NSButton buttonWithTitle:@"Show in Finder" target:self action:@selector(revealSettings:)];
    revealBtn.bezelStyle = NSBezelStyleRounded;
    revealBtn.frame = NSMakeRect(card.bounds.size.width - 128, 12, 112, 26);
    [card addSubview:revealBtn];

    NSButton *resetBtn = [NSButton buttonWithTitle:@"Reset Defaults" target:self action:@selector(resetDefaultsClicked:)];
    resetBtn.bezelStyle = NSBezelStyleRounded;
    resetBtn.frame = NSMakeRect(pad, H - 368, 134, 28);
    [host addSubview:resetBtn];
}

// ============================================================================
// Control Handlers
// ============================================================================

- (void)pickFolder:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES; panel.canChooseFiles = NO;
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        [BSAppSettings shared].screenshotsFolder = panel.URL.path;
        [[BSAppSettings shared] saveToBlood];
        self.folderBtn.pathText = panel.URL.path.stringByAbbreviatingWithTildeInPath;
        [self.folderBtn setNeedsDisplay:YES];
    }
}

- (void)maxHeightSliderChanged:(NSSlider *)sender {
    NSInteger v = (NSInteger)(round(sender.doubleValue / 1000.0) * 1000.0);
    [BSAppSettings shared].scrollMaxHeight = v;
    NSNumberFormatter *nf = [[NSNumberFormatter alloc] init];
    nf.numberStyle = NSNumberFormatterDecimalStyle;
    self.maxHeightValLbl.stringValue = [NSString stringWithFormat:@"%@ px", [nf stringFromNumber:@(v)]];
    [[BSAppSettings shared] saveToBlood];
}

- (void)endpointChanged:(NSTextField *)sender {
    [BSAppSettings shared].uploadEndpoint = sender.stringValue;
    [[BSAppSettings shared] saveToBlood];
}

- (void)openSystemKeyboardSettings:(id)sender {
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Keyboard-Settings.extension"]];
}

- (void)revealSettings:(id)sender {
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@".config/lancet/settings.json"];
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:p]]];
}

- (void)resetDefaultsClicked:(id)sender {
    [[BSAppSettings shared] resetDefaults];
    [self switchToTab:self.activeTab];
    bs_app_show_toast(@"Settings Reset", @"Restored Lancet defaults");
}

@end

void bs_prefs_show(NSInteger initialTab) {
    if (!gPrefsController) gPrefsController = [[BSPrefsWindowController alloc] init];
    [gPrefsController switchToTab:initialTab];
    [NSApp activateIgnoringOtherApps:YES];
    [gPrefsController showWindow:nil];
    [gPrefsController.window makeKeyAndOrderFront:nil];
}

NSWindow *bs_prefs_window(void) {
    return gPrefsController ? gPrefsController.window : nil;
}
