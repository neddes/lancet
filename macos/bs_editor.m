#import "lancet_bridge.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// ============================================================================
// Astra Carbon + Vermilion Color Tokens
// ============================================================================

static NSColor *bs_col_canvas(void)    { return [NSColor colorWithSRGBRed:0.090 green:0.090 blue:0.102 alpha:1.0]; } // #17171A
static NSColor *bs_col_chrome(void)    { return [NSColor colorWithSRGBRed:0.125 green:0.125 blue:0.141 alpha:1.0]; } // #202024
static NSColor *bs_col_footer(void)    { return [NSColor colorWithSRGBRed:0.122 green:0.122 blue:0.133 alpha:1.0]; } // #1F1F22
static NSColor *bs_col_float(void)     { return [NSColor colorWithSRGBRed:0.165 green:0.165 blue:0.184 alpha:0.96]; } // #2A2A2F
static NSColor *bs_col_vermilion(void) { return [NSColor colorWithSRGBRed:0.910 green:0.310 blue:0.267 alpha:1.0]; } // #E84F44
static NSColor *bs_col_accent(void)    { return [NSColor colorWithSRGBRed:1.000 green:0.337 blue:0.298 alpha:1.0]; } // #FF564C
static NSColor *bs_col_hairline(void)  { return [NSColor colorWithWhite:1.0 alpha:0.10]; }

// ============================================================================
// Annotation Data Model
// ============================================================================

typedef NS_ENUM(NSInteger, BSTool) {
    BSToolSelect = 0,
    BSToolArrow,
    BSToolText,
    BSToolMeasure,
    BSToolRect,
    BSToolBackdrop,
    BSToolPen,
    BSToolMagnifier,
    BSToolBlur,
    BSToolHighlighter,
    BSToolSpotlight,
    BSToolCounter,
    BSToolOval,
    BSToolLine,
    BSToolCrop,
};

@interface BSAnnotation : NSObject <NSCopying>
@property (nonatomic, assign) BSTool kind;
@property (nonatomic, assign) NSPoint startPt;
@property (nonatomic, assign) NSPoint endPt;
@property (nonatomic, strong) NSMutableArray<NSValue *> *points;
@property (nonatomic, strong) NSColor *color;
@property (nonatomic, assign) CGFloat strokeWidth;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, assign) BOOL styleAlt;
@property (nonatomic, assign) NSInteger subStyle; // Arrow: 0=straight, 1=curved, 2=double | Blur: 0=blur, 1=pix, 2=erase
@property (nonatomic, assign) NSInteger counterValue;
@property (nonatomic, assign) NSRect measureHRect;
@property (nonatomic, assign) NSRect measureVRect;
@property (nonatomic, strong) NSImage *overlayImage;
@end

@implementation BSAnnotation

- (instancetype)init {
    self = [super init];
    if (self) {
        _points = [NSMutableArray array];
        _color = bs_col_accent();
        _strokeWidth = 4.0;
        _styleAlt = YES;
        _subStyle = 0;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    BSAnnotation *c = [[BSAnnotation alloc] init];
    c.kind = self.kind;
    c.startPt = self.startPt;
    c.endPt = self.endPt;
    c.points = [self.points mutableCopy];
    c.color = self.color;
    c.strokeWidth = self.strokeWidth;
    c.text = [self.text copy];
    c.styleAlt = self.styleAlt;
    c.subStyle = self.subStyle;
    c.counterValue = self.counterValue;
    c.measureHRect = self.measureHRect;
    c.measureVRect = self.measureVRect;
    c.overlayImage = self.overlayImage;
    return c;
}

- (NSRect)boundingRect {
    if ((self.kind == BSToolPen || self.kind == BSToolHighlighter) && self.points.count > 0) {
        CGFloat minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9;
        for (NSValue *v in self.points) {
            NSPoint p = v.pointValue;
            minX = fmin(minX, p.x); minY = fmin(minY, p.y);
            maxX = fmax(maxX, p.x); maxY = fmax(maxY, p.y);
        }
        return NSInsetRect(NSMakeRect(minX, minY, maxX - minX, maxY - minY), -self.strokeWidth - 4, -self.strokeWidth - 4);
    }
    if (self.kind == BSToolCounter) {
        CGFloat r = fmax(14.0, 10.0 + self.strokeWidth * 1.8);
        return NSMakeRect(self.startPt.x - r, self.startPt.y - r, r * 2.0, r * 2.0);
    }
    if (self.kind == BSToolText) {
        CGFloat fontSize = fmax(14.0, 12.0 + self.strokeWidth * 2.0);
        NSString *t = self.text.length > 0 ? self.text : @"Text";
        NSSize ts = [t sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold]}];
        CGFloat padX = self.styleAlt ? 14.0 : 4.0;
        CGFloat padY = self.styleAlt ? 7.0 : 3.0;
        return NSMakeRect(self.startPt.x - padX, self.startPt.y - padY, ts.width + padX * 2, ts.height + padY * 2);
    }
    if (self.kind == BSToolMeasure) {
        return NSUnionRect(self.measureHRect, self.measureVRect);
    }
    CGFloat x = fmin(self.startPt.x, self.endPt.x);
    CGFloat y = fmin(self.startPt.y, self.endPt.y);
    CGFloat w = fabs(self.endPt.x - self.startPt.x);
    CGFloat h = fabs(self.endPt.y - self.startPt.y);
    return NSMakeRect(x, y, fmax(w, 8.0), fmax(h, 8.0));
}

- (void)translateByDX:(CGFloat)dx dy:(CGFloat)dy {
    self.startPt = NSMakePoint(self.startPt.x + dx, self.startPt.y + dy);
    self.endPt = NSMakePoint(self.endPt.x + dx, self.endPt.y + dy);
    self.measureHRect = NSOffsetRect(self.measureHRect, dx, dy);
    self.measureVRect = NSOffsetRect(self.measureVRect, dx, dy);
    for (NSUInteger i = 0; i < self.points.count; i++) {
        NSPoint p = self.points[i].pointValue;
        self.points[i] = [NSValue valueWithPoint:NSMakePoint(p.x + dx, p.y + dy)];
    }
}

@end

// ============================================================================
// Crisp SF Symbol / Custom Vector Icon Helpers for Dark Carbon Chrome
// ============================================================================

static NSImage *bs_sf_icon(NSString *name, CGFloat ptSize, NSFontWeight weight) {
    NSImage *im = [NSImage imageWithSystemSymbolName:name accessibilityDescription:name];
    if (!im) return nil;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:ptSize weight:weight];
    NSImage *out = [im imageWithSymbolConfiguration:cfg];
    out.template = YES;
    return out;
}

static NSImage *bs_icon_lancet_badge(CGFloat size) {
    return [NSImage imageWithSize:NSMakeSize(size, size) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSBezierPath *sq = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 0.5, 0.5)
                                                           xRadius:size * 0.27 yRadius:size * 0.27];
        NSGradient *g = [[NSGradient alloc] initWithColors:@[
            [NSColor colorWithSRGBRed:1.0 green:0.47 blue:0.38 alpha:1.0],
            [NSColor colorWithSRGBRed:0.85 green:0.15 blue:0.18 alpha:1.0]
        ]];
        [g drawInBezierPath:sq angle:-90.0];
        [[NSColor whiteColor] setStroke];
        [[NSColor whiteColor] setFill];
        NSBezierPath *vf = [NSBezierPath bezierPath];
        vf.lineWidth = fmax(1.2, size * 0.085);
        vf.lineCapStyle = NSLineCapStyleRound;
        CGFloat a = size * 0.24, b = size * 0.76, c = size * 0.37, d = size * 0.63;
        [vf moveToPoint:NSMakePoint(a, d)]; [vf lineToPoint:NSMakePoint(a, b)]; [vf lineToPoint:NSMakePoint(c, b)];
        [vf moveToPoint:NSMakePoint(d, b)]; [vf lineToPoint:NSMakePoint(b, b)]; [vf lineToPoint:NSMakePoint(b, d)];
        [vf moveToPoint:NSMakePoint(b, c)]; [vf lineToPoint:NSMakePoint(b, a)]; [vf lineToPoint:NSMakePoint(d, a)];
        [vf moveToPoint:NSMakePoint(c, a)]; [vf lineToPoint:NSMakePoint(a, a)]; [vf lineToPoint:NSMakePoint(a, c)];
        [vf stroke];
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(size * 0.38, size * 0.38, size * 0.24, size * 0.24)];
        [dot fill];
        return YES;
    }];
}

static NSString *bs_tool_display_name(BSTool t) {
    switch (t) {
        case BSToolSelect:      return @"Select";
        case BSToolArrow:       return @"Arrow";
        case BSToolText:        return @"Text";
        case BSToolMeasure:     return @"Ruler";
        case BSToolRect:        return @"Rectangle";
        case BSToolBackdrop:    return @"Backdrop";
        case BSToolPen:         return @"Pen";
        case BSToolMagnifier:   return @"Magnifier";
        case BSToolBlur:        return @"Blur/Erase";
        case BSToolHighlighter: return @"Highlighter";
        case BSToolSpotlight:   return @"Spotlight";
        case BSToolCounter:     return @"Counter";
        case BSToolOval:        return @"Oval";
        case BSToolLine:        return @"Line";
        case BSToolCrop:        return @"Crop";
    }
    return @"Tool";
}

// ============================================================================
// Vermilion Fill Slider (Astra Inspector Style!)
// ============================================================================

@interface BSVermilionSlider : NSControl
@property (nonatomic, assign) CGFloat value; // 0.0 .. 1.0
@property (nonatomic, copy) void (^onChange)(CGFloat val);
@end

@implementation BSVermilionSlider

- (void)drawRect:(NSRect)dirtyRect {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat pad = 7.0;
    CGFloat leftX = pad;
    CGFloat rightX = w - pad;
    CGFloat midY = h * 0.5;
    CGFloat trackH = 5.0;
    CGFloat v = fmax(0.0, fmin(1.0, self.value));
    CGFloat knobX = leftX + (rightX - leftX) * v;

    NSRect trackRect = NSMakeRect(leftX, midY - trackH * 0.5, rightX - leftX, trackH);
    [[NSColor colorWithWhite:1.0 alpha:0.20] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:trackRect xRadius:2.5 yRadius:2.5] fill];

    NSRect fillRect = NSMakeRect(leftX, midY - trackH * 0.5, fmax(trackH, knobX - leftX), trackH);
    [bs_col_accent() setFill];
    [[NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:2.5 yRadius:2.5] fill];

    CGFloat r = 6.5;
    NSRect knobRect = NSMakeRect(knobX - r, midY - r, r * 2.0, r * 2.0);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *sh = [[NSShadow alloc] init];
    sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.45];
    sh.shadowBlurRadius = 4.0;
    sh.shadowOffset = NSMakeSize(0, -1.0);
    [sh set];
    [[NSColor whiteColor] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:knobRect] fill];
    [NSGraphicsContext restoreGraphicsState];
}

- (void)updateFromEvent:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    CGFloat pad = 7.0;
    CGFloat span = fmax(1.0, self.bounds.size.width - pad * 2.0);
    self.value = fmax(0.0, fmin(1.0, (p.x - pad) / span));
    [self setNeedsDisplay:YES];
    if (self.onChange) self.onChange(self.value);
}

- (void)mouseDown:(NSEvent *)event    { [self updateFromEvent:event]; }
- (void)mouseDragged:(NSEvent *)event { [self updateFromEvent:event]; }

@end

// ============================================================================
// Dark Keycap Helper View (matching Astra's crisp <kbd> pills!)
// ============================================================================

static NSView *bs_make_keycap(NSString *label, CGFloat x, CGFloat y) {
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor colorWithWhite:0.86 alpha:1.0]
    };
    NSSize ts = [label sizeWithAttributes:attrs];
    CGFloat w = fmax(22.0, ceil(ts.width) + 12.0);
    NSView *pill = [[NSView alloc] initWithFrame:NSMakeRect(x, y, w, 21.0)];
    pill.wantsLayer = YES;
    pill.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.08].CGColor;
    pill.layer.cornerRadius = 5.0;
    pill.layer.borderWidth = 0.75;
    pill.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.12].CGColor;

    NSTextField *tf = [NSTextField labelWithString:label];
    tf.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    tf.textColor = [NSColor colorWithWhite:0.88 alpha:1.0];
    tf.alignment = NSTextAlignmentCenter;
    tf.frame = NSMakeRect(0, 3.0, w, 15.0);
    [pill addSubview:tf];
    return pill;
}

// ============================================================================
// Raycast-Style ⌘K Quick Actions Command Palette (Astra Concept 3!)
// ============================================================================

@class BSEditorWindowController;

@interface BSQuickPalettePanel : NSPanel
@end
@implementation BSQuickPalettePanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
@end

@interface BSFilledCardView : NSView
@property (nonatomic, strong) NSColor *fillColor;
@property (nonatomic, strong) NSColor *borderColor;
@property (nonatomic, assign) CGFloat cornerRadius;
@end

@implementation BSFilledCardView
- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:self.cornerRadius yRadius:self.cornerRadius];
    [(self.fillColor ?: bs_col_float()) setFill];
    [p fill];
    if (self.borderColor) {
        [self.borderColor setStroke];
        p.lineWidth = 1.0;
        [p stroke];
    }
}
@end

@interface BSQuickPaletteController : NSWindowController <NSTextFieldDelegate, NSWindowDelegate>
@property (nonatomic, weak) BSEditorWindowController *editor;
@property (nonatomic, strong) NSTextField *searchField;
@property (nonatomic, strong) NSView *listHost;
@property (nonatomic, strong) NSArray<NSDictionary *> *allItems;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *filtered;
@property (nonatomic, assign) NSInteger selectedRow;
- (void)openForEditor:(BSEditorWindowController *)editor relativeToWindow:(NSWindow *)parent;
@end

static BSQuickPaletteController *gQuickPalette = nil;

// Forward declarations
@interface BSCanvasView : NSView <NSTextFieldDelegate>
@property (nonatomic, weak) BSEditorWindowController *controller;
@property (nonatomic, strong) NSImage *baseImage;
@property (nonatomic, strong) NSBitmapImageRep *baseRGBA;
@property (nonatomic, assign) CGFloat backingScale;
@property (nonatomic, assign) CGFloat zoom;
@property (nonatomic, assign) BSTool activeTool;
@property (nonatomic, strong) NSColor *activeColor;
@property (nonatomic, assign) CGFloat strokeWidth;
@property (nonatomic, assign) BOOL textFilledBadge;
@property (nonatomic, assign) NSInteger arrowSubStyle; // 0=straight, 1=curved, 2=double
@property (nonatomic, assign) NSInteger blurSubStyle;  // 0=blur, 1=pixelate, 2=erase
@property (nonatomic, assign) NSInteger backdropMode;  // 0=none, 1=wallpaper, 2=gradient, 3=solid
@property (nonatomic, assign) CGFloat backdropPadding;
@property (nonatomic, assign) CGFloat backdropRadius;

@property (nonatomic, strong) NSMutableArray<BSAnnotation *> *annotations;
@property (nonatomic, strong) NSMutableArray<NSArray<BSAnnotation *> *> *undoStack;
@property (nonatomic, strong) NSMutableArray<NSArray<BSAnnotation *> *> *redoStack;
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, assign) NSInteger nextCounter;

@property (nonatomic, strong) BSAnnotation *draft;
@property (nonatomic, assign) BOOL isDragging;
@property (nonatomic, assign) NSPoint dragLastImgPt;
@property (nonatomic, assign) BOOL hasCropRect;
@property (nonatomic, assign) NSRect cropRect;

@property (nonatomic, assign) BOOL hasHoverMeasure;
@property (nonatomic, assign) NSRect hoverMeasureH;
@property (nonatomic, assign) NSRect hoverMeasureV;

@property (nonatomic, strong) NSTextField *inlineTextField;
@property (nonatomic, assign) NSPoint inlineTextImgPt;
@property (nonatomic, assign) NSInteger editingTextAnnIndex;

@property (nonatomic, strong) NSColor *dotGridColor;

- (NSImage *)renderFinalImage;
- (void)commitInlineText;
- (void)pushUndoSnapshot;
- (void)performUndo;
- (void)performRedo;
- (void)resetAllAnnotations;
- (void)applyCropIfActive;
- (void)cancelCrop;
- (void)addImageOverlay:(NSImage *)img;
@end

@interface BSEditorWindowController : NSWindowController <NSWindowDelegate>
@property (nonatomic, strong) BSCanvasView *canvasView;
@property (nonatomic, strong) NSView *topBarView;
@property (nonatomic, strong) NSView *footerBarView;
@property (nonatomic, strong) NSView *dockCard;
@property (nonatomic, strong) NSView *inspectorCard;
@property (nonatomic, strong) NSTextField *inspectorTitleLabel;
@property (nonatomic, strong) NSMutableArray<NSButton *> *swatchButtons;
@property (nonatomic, strong) BSVermilionSlider *widthSlider;
@property (nonatomic, strong) NSTextField *widthValueLabel;
@property (nonatomic, strong) NSSegmentedControl *styleSegment;

@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSButton *> *toolButtons;
@property (nonatomic, strong) NSButton *moreBtn;
@property (nonatomic, strong) NSView *liveColorDot;
@property (nonatomic, strong) NSTextField *liveHexLabel;
@property (nonatomic, strong) NSTextField *sizeLabel;
@property (nonatomic, strong) NSTextField *zoomLabel;
@property (nonatomic, copy) NSString *currentHoveredHex;
@property (nonatomic, strong) NSPopover *resizePopover;

- (void)updateHoveredColor:(NSColor *)color hex:(NSString *)hex;
- (void)updateTelemetryLabels;
- (void)selectTool:(BSTool)tool;
- (void)openQuickPalette;
- (void)copyRenderedToClipboardAndClose:(BOOL)closeAfter;
- (void)saveRenderedImage;
- (void)pinRenderedImage;
- (void)handleEscapeKey;
@end

static NSMutableArray<BSEditorWindowController *> *gOpenEditors = nil;
static NSMutableArray<NSWindow *> *gPinnedWindows = nil;
static NSPanel *gThumbnailPanel = nil;
static NSTimer *gThumbnailTimer = nil;

// ============================================================================
// BSQuickPaletteController Implementation (Raycast ⌘K Command Palette)
// ============================================================================

@implementation BSQuickPaletteController

- (instancetype)init {
    CGFloat w = 480.0, h = 552.0;
    BSQuickPalettePanel *p = [[BSQuickPalettePanel alloc]
        initWithContentRect:NSMakeRect(0, 0, w, h)
                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskFullSizeContentView
                    backing:NSBackingStoreBuffered
                      defer:NO];
    p.level = NSFloatingWindowLevel + 2;
    p.opaque = NO;
    p.backgroundColor = [NSColor clearColor];
    p.hasShadow = YES;
    p.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

    self = [super initWithWindow:p];
    if (self) {
        p.delegate = self;
        _allItems = @[
            @{@"sec": @"Capture", @"id": @"cap_full",   @"title": @"Fullscreen",       @"sym": @"display",                    @"keys": @[@"⇧",@"⌘",@"1"]},
            @{@"sec": @"Capture", @"id": @"cap_area",   @"title": @"Area",             @"sym": @"viewfinder",                 @"keys": @[@"⇧",@"⌘",@"2"]},
            @{@"sec": @"Capture", @"id": @"cap_win",    @"title": @"Active Window",    @"sym": @"macwindow",                  @"keys": @[@"⇧",@"⌘",@"3"]},
            @{@"sec": @"Capture", @"id": @"cap_scroll", @"title": @"Scrolling",        @"sym": @"scroll",                     @"keys": @[@"⇧",@"⌘",@"4"]},
            @{@"sec": @"Capture", @"id": @"cap_ocr",    @"title": @"Instant Text/QR",  @"sym": @"text.viewfinder",            @"keys": @[@"⌃",@"⌥",@"⌘",@"O"]},
            @{@"sec": @"More tools", @"id": @"t_mag",   @"title": @"Magnifier",        @"sym": @"plus.magnifyingglass",       @"keys": @[@"M"], @"tool": @(BSToolMagnifier)},
            @{@"sec": @"More tools", @"id": @"t_blur",  @"title": @"Blur/Erase",       @"sym": @"checkerboard.rectangle",     @"keys": @[@"B"], @"tool": @(BSToolBlur)},
            @{@"sec": @"More tools", @"id": @"t_high",  @"title": @"Highlighter",      @"sym": @"highlighter",                @"keys": @[@"H"], @"tool": @(BSToolHighlighter)},
            @{@"sec": @"More tools", @"id": @"t_spot",  @"title": @"Spotlight",        @"sym": @"scope",                      @"keys": @[@"S"], @"tool": @(BSToolSpotlight)},
            @{@"sec": @"More tools", @"id": @"t_cnt",   @"title": @"Counter",          @"sym": @"1.circle",                   @"keys": @[@"C"], @"tool": @(BSToolCounter)},
            @{@"sec": @"More tools", @"id": @"t_oval",  @"title": @"Oval",             @"sym": @"oval",                       @"keys": @[@"O"], @"tool": @(BSToolOval)},
            @{@"sec": @"More tools", @"id": @"t_line",  @"title": @"Line",             @"sym": @"line.diagonal",              @"keys": @[@"L"], @"tool": @(BSToolLine)},
            @{@"sec": @"More tools", @"id": @"act_add", @"title": @"Add Capture",      @"sym": @"plus.rectangle.on.rectangle",@"keys": @[@"⌘",@"A"]},
            @{@"sec": @"More tools", @"id": @"act_pst", @"title": @"Paste Image",      @"sym": @"doc.on.clipboard",           @"keys": @[@"⌘",@"V"]},
        ];
        _filtered = [_allItems mutableCopy];
        _selectedRow = 1; // Highlight "Area" initially just like Astra mockup!
        [self buildPaletteUI];
    }
    return self;
}

- (void)buildPaletteUI {
    CGFloat w = self.window.frame.size.width;
    CGFloat h = self.window.frame.size.height;

    BSFilledCardView *card = [[BSFilledCardView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    card.fillColor = [NSColor colorWithSRGBRed:0.125 green:0.125 blue:0.145 alpha:1.0];
    card.borderColor = [NSColor colorWithWhite:1.0 alpha:0.14];
    card.cornerRadius = 14.0;
    card.wantsLayer = YES;
    card.layer.cornerRadius = 14.0;
    card.layer.masksToBounds = YES;
    self.window.contentView = card;

    // Top search bar (50pt)
    NSImageView *searchIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(16, h - 34, 18, 18)];
    searchIcon.image = bs_sf_icon(@"magnifyingglass", 14, NSFontWeightMedium);
    searchIcon.contentTintColor = [NSColor colorWithWhite:0.58 alpha:1.0];
    [card addSubview:searchIcon];

    NSTextField *sf = [[NSTextField alloc] initWithFrame:NSMakeRect(42, h - 36, w - 118, 22)];
    sf.bordered = NO;
    sf.drawsBackground = NO;
    sf.focusRingType = NSFocusRingTypeNone;
    sf.font = [NSFont systemFontOfSize:15.0 weight:NSFontWeightRegular];
    sf.textColor = [NSColor colorWithWhite:0.95 alpha:1.0];
    sf.placeholderString = @"Search actions…";
    sf.delegate = self;
    [card addSubview:sf];
    self.searchField = sf;

    [card addSubview:bs_make_keycap(@"⌘", w - 62, h - 36)];
    [card addSubview:bs_make_keycap(@"K", w - 36, h - 36)];

    NSView *topSep = [[NSView alloc] initWithFrame:NSMakeRect(0, h - 50, w, 1)];
    topSep.wantsLayer = YES;
    topSep.layer.backgroundColor = bs_col_hairline().CGColor;
    [card addSubview:topSep];

    // List host
    self.listHost = [[NSView alloc] initWithFrame:NSMakeRect(0, 38, w, h - 88)];
    [card addSubview:self.listHost];

    // Footer bar (38pt)
    NSView *footSep = [[NSView alloc] initWithFrame:NSMakeRect(0, 38, w, 1)];
    footSep.wantsLayer = YES;
    footSep.layer.backgroundColor = bs_col_hairline().CGColor;
    [card addSubview:footSep];

    NSImageView *logo = [[NSImageView alloc] initWithFrame:NSMakeRect(16, 10, 18, 18)];
    logo.image = bs_icon_lancet_badge(18);
    [card addSubview:logo];

    NSTextField *brand = [NSTextField labelWithString:@"Lancet"];
    brand.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    brand.textColor = [NSColor colorWithWhite:0.78 alpha:1.0];
    brand.frame = NSMakeRect(40, 11, 90, 16);
    [card addSubview:brand];

    NSTextField *navLbl = [NSTextField labelWithString:@"Navigate"];
    navLbl.font = [NSFont systemFontOfSize:11.5];
    navLbl.textColor = [NSColor colorWithWhite:0.55 alpha:1.0];
    navLbl.frame = NSMakeRect(w - 238, 11, 56, 16);
    [card addSubview:navLbl];
    [card addSubview:bs_make_keycap(@"↑", w - 180, 9)];
    [card addSubview:bs_make_keycap(@"↓", w - 154, 9)];

    NSTextField *runLbl = [NSTextField labelWithString:@"Run action"];
    runLbl.font = [NSFont systemFontOfSize:11.5];
    runLbl.textColor = [NSColor colorWithWhite:0.78 alpha:1.0];
    runLbl.frame = NSMakeRect(w - 110, 11, 68, 16);
    [card addSubview:runLbl];
    [card addSubview:bs_make_keycap(@"↵", w - 38, 9)];

    [self rebuildRows];
}

- (void)rebuildRows {
    for (NSView *s in [self.listHost.subviews copy]) [s removeFromSuperview];
    CGFloat w = self.listHost.bounds.size.width;
    CGFloat y = self.listHost.bounds.size.height - 8.0;
    NSString *lastSec = nil;

    for (NSUInteger i = 0; i < self.filtered.count; i++) {
        NSDictionary *item = self.filtered[i];
        NSString *sec = item[@"sec"];
        if (![sec isEqualToString:lastSec]) {
            if (lastSec != nil) {
                y -= 6.0;
                NSView *div = [[NSView alloc] initWithFrame:NSMakeRect(12, y, w - 24, 1)];
                div.wantsLayer = YES;
                div.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.08].CGColor;
                [self.listHost addSubview:div];
                y -= 6.0;
            }
            y -= 18.0;
            NSTextField *hdr = [NSTextField labelWithString:sec];
            hdr.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold];
            hdr.textColor = [NSColor colorWithWhite:0.55 alpha:1.0];
            hdr.frame = NSMakeRect(18, y, 200, 15);
            [self.listHost addSubview:hdr];
            y -= 4.0;
            lastSec = sec;
        }

        CGFloat rowH = 26.0;
        y -= rowH;
        if (y < 4.0) break;

        BOOL sel = ((NSInteger)i == self.selectedRow);
        NSButton *row = [[NSButton alloc] initWithFrame:NSMakeRect(10, y, w - 20, rowH)];
        row.bordered = NO;
        row.title = @"";
        row.tag = (NSInteger)i;
        row.target = self;
        row.action = @selector(rowClicked:);
        row.wantsLayer = YES;
        row.layer.cornerRadius = 7.0;
        row.layer.backgroundColor = sel ? [NSColor colorWithWhite:1.0 alpha:0.09].CGColor : [NSColor clearColor].CGColor;

        NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(10, 5, 16, 16)];
        iv.image = bs_sf_icon(item[@"sym"], 13, NSFontWeightMedium);
        iv.contentTintColor = sel ? bs_col_accent() : [NSColor colorWithWhite:0.68 alpha:1.0];
        [row addSubview:iv];

        NSTextField *lbl = [NSTextField labelWithString:item[@"title"]];
        lbl.font = [NSFont systemFontOfSize:13.0 weight:sel ? NSFontWeightMedium : NSFontWeightRegular];
        lbl.textColor = sel ? [NSColor whiteColor] : [NSColor colorWithWhite:0.86 alpha:1.0];
        lbl.frame = NSMakeRect(34, 4, 240, 18);
        [row addSubview:lbl];

        NSArray<NSString *> *keys = item[@"keys"];
        CGFloat kx = row.bounds.size.width - 8.0;
        for (NSInteger k = (NSInteger)keys.count - 1; k >= 0; k--) {
            NSView *cap = bs_make_keycap(keys[k], 0, 2.5);
            kx -= cap.frame.size.width;
            cap.frame = NSMakeRect(kx, 2.5, cap.frame.size.width, 21.0);
            [row addSubview:cap];
            kx -= 4.0;
        }

        [self.listHost addSubview:row];
    }
}

- (void)executeItem:(NSDictionary *)item {
    [self.window orderOut:nil];
    if (!item) return;
    NSString *aid = item[@"id"];
    if (item[@"tool"] && self.editor) {
        [self.editor selectTool:(BSTool)[item[@"tool"] integerValue]];
        return;
    }
    if ([aid isEqualToString:@"cap_full"])        bs_capture_fullscreen();
    else if ([aid isEqualToString:@"cap_area"])   bs_capture_area();
    else if ([aid isEqualToString:@"cap_win"])    bs_capture_active_window();
    else if ([aid isEqualToString:@"cap_scroll"]) bs_capture_scrolling();
    else if ([aid isEqualToString:@"cap_ocr"])    bs_capture_ocr_qr();
    else if ([aid isEqualToString:@"act_add"] && self.editor) {
        BSEditorWindowController *ed = self.editor;
        bs_capture_area_for_callback(^(NSImage *img, CGFloat scale) {
            if (img) [ed.canvasView addImageOverlay:img];
        });
    } else if ([aid isEqualToString:@"act_pst"] && self.editor) {
        NSImage *clip = [[NSImage alloc] initWithPasteboard:[NSPasteboard generalPasteboard]];
        if (clip) [self.editor.canvasView addImageOverlay:clip];
        else bs_app_show_toast(@"Clipboard Empty", @"Copy an image first to paste");
    }
}

- (void)rowClicked:(NSButton *)sender {
    NSInteger idx = sender.tag;
    if (idx >= 0 && idx < (NSInteger)self.filtered.count) {
        [self executeItem:self.filtered[idx]];
    }
}

- (void)controlTextDidChange:(NSNotification *)obj {
    NSString *q = [self.searchField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].lowercaseString;
    [self.filtered removeAllObjects];
    for (NSDictionary *it in self.allItems) {
        if (q.length == 0 ||
            [[it[@"title"] lowercaseString] containsString:q] ||
            [[it[@"sec"] lowercaseString] containsString:q]) {
            [self.filtered addObject:it];
        }
    }
    self.selectedRow = 0;
    [self rebuildRows];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)sel {
    if (sel == @selector(cancelOperation:)) {
        [self.window orderOut:nil];
        return YES;
    }
    if (sel == @selector(moveDown:)) {
        if (self.filtered.count > 0) {
            self.selectedRow = (self.selectedRow + 1) % (NSInteger)self.filtered.count;
            [self rebuildRows];
        }
        return YES;
    }
    if (sel == @selector(moveUp:)) {
        if (self.filtered.count > 0) {
            self.selectedRow = (self.selectedRow - 1 + (NSInteger)self.filtered.count) % (NSInteger)self.filtered.count;
            [self rebuildRows];
        }
        return YES;
    }
    if (sel == @selector(insertNewline:)) {
        if (self.selectedRow >= 0 && self.selectedRow < (NSInteger)self.filtered.count) {
            [self executeItem:self.filtered[self.selectedRow]];
        }
        return YES;
    }
    return NO;
}

- (void)windowDidResignKey:(NSNotification *)notification {
    [self.window orderOut:nil];
}

- (void)openForEditor:(BSEditorWindowController *)editor relativeToWindow:(NSWindow *)parent {
    self.editor = editor;
    self.searchField.stringValue = @"";
    self.filtered = [self.allItems mutableCopy];
    self.selectedRow = 1;
    [self rebuildRows];

    NSRect ref = parent ? parent.frame : ([NSScreen mainScreen] ? [NSScreen mainScreen].visibleFrame : NSMakeRect(0, 0, 1440, 900));
    CGFloat w = self.window.frame.size.width;
    CGFloat h = self.window.frame.size.height;
    [self.window setFrameOrigin:NSMakePoint(round(NSMidX(ref) - w * 0.5), round(NSMidY(ref) - h * 0.5 + 10.0))];
    [NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.searchField];
}

@end

// ============================================================================
// BSCanvasView Implementation (Astra Dark Dot-Grid Canvas + All Tools)
// ============================================================================

@implementation BSCanvasView

- (instancetype)initWithImage:(NSImage *)image scale:(CGFloat)scale {
    self = [super initWithFrame:NSMakeRect(0, 0, 800, 600)];
    if (self) {
        self.clipsToBounds = YES;
        _backingScale = fmax(1.0, scale);
        _zoom = 1.0;
        _activeTool = BSToolSelect;
        _activeColor = bs_col_accent();
        _strokeWidth = 4.0;
        _textFilledBadge = YES;
        _arrowSubStyle = 1; // Sleek curved arrow default matching Astra!
        _blurSubStyle = 0;
        _backdropMode = 0;
        _backdropPadding = 44.0;
        _backdropRadius = 12.0;
        _annotations = [NSMutableArray array];
        _undoStack = [NSMutableArray array];
        _redoStack = [NSMutableArray array];
        _selectedIndex = -1;
        _nextCounter = 1;
        _editingTextAnnIndex = -1;

        // Subtle dark dot-grid canvas (exact Astra #17171A + #FFFFFF12 dots!)
        NSImage *dotTile = [NSImage imageWithSize:NSMakeSize(14, 14) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [bs_col_canvas() setFill];
            NSRectFill(r);
            [[NSColor colorWithWhite:1.0 alpha:0.08] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.2, 6.2, 1.5, 1.5)] fill];
            return YES;
        }];
        _dotGridColor = [NSColor colorWithPatternImage:dotTile];

        [self setBaseImageAndRefreshRGBA:image];
    }
    return self;
}

- (void)setBaseImageAndRefreshRGBA:(NSImage *)image {
    self.baseImage = image;
    CGSize pt = image.size;
    NSInteger pxW = MAX(1, (NSInteger)llround(pt.width * self.backingScale));
    NSInteger pxH = MAX(1, (NSInteger)llround(pt.height * self.backingScale));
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
    rep.size = pt;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [image drawInRect:NSMakeRect(0, 0, pt.width, pt.height) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    self.baseRGBA = rep;
}

- (BOOL)acceptsFirstResponder { return YES; }

- (CGSize)effectiveCanvasPtSize {
    CGSize s = self.baseImage ? self.baseImage.size : NSMakeSize(640, 480);
    if (self.backdropMode != 0) {
        s.width += self.backdropPadding * 2.0;
        s.height += self.backdropPadding * 2.0;
    }
    return s;
}

- (NSRect)imageDisplayRect {
    CGSize eff = [self effectiveCanvasPtSize];
    CGFloat dw = eff.width * self.zoom;
    CGFloat dh = eff.height * self.zoom;
    // Leave generous space at bottom for Astra's floating bottom tool dock!
    CGFloat x = fmax(28.0, floor((self.bounds.size.width - dw) * 0.5));
    CGFloat availH = self.bounds.size.height - 62.0;
    CGFloat y = fmax(70.0, floor(62.0 + (availH - dh) * 0.5));
    return NSMakeRect(x, y, dw, dh);
}

- (NSPoint)imagePointFromViewPoint:(NSPoint)vp {
    NSRect dr = [self imageDisplayRect];
    CGFloat pad = (self.backdropMode != 0) ? self.backdropPadding : 0.0;
    return NSMakePoint((vp.x - dr.origin.x) / self.zoom - pad,
                       (vp.y - dr.origin.y) / self.zoom - pad);
}

- (NSPoint)viewPointFromImagePoint:(NSPoint)ip {
    NSRect dr = [self imageDisplayRect];
    CGFloat pad = (self.backdropMode != 0) ? self.backdropPadding : 0.0;
    return NSMakePoint(dr.origin.x + (ip.x + pad) * self.zoom,
                       dr.origin.y + (ip.y + pad) * self.zoom);
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                      options:NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                                        owner:self
                                                     userInfo:nil];
    [self addTrackingArea:ta];
}

- (void)pushUndoSnapshot {
    NSMutableArray *snap = [NSMutableArray arrayWithCapacity:self.annotations.count];
    for (BSAnnotation *a in self.annotations) [snap addObject:[a copy]];
    [self.undoStack addObject:snap];
    if (self.undoStack.count > 60) [self.undoStack removeObjectAtIndex:0];
    [self.redoStack removeAllObjects];
}

- (void)performUndo {
    if (self.undoStack.count == 0) return;
    NSMutableArray *cur = [NSMutableArray arrayWithCapacity:self.annotations.count];
    for (BSAnnotation *a in self.annotations) [cur addObject:[a copy]];
    [self.redoStack addObject:cur];
    self.annotations = [[self.undoStack lastObject] mutableCopy];
    [self.undoStack removeLastObject];
    self.selectedIndex = -1;
    [self setNeedsDisplay:YES];
}

- (void)performRedo {
    if (self.redoStack.count == 0) return;
    NSMutableArray *cur = [NSMutableArray arrayWithCapacity:self.annotations.count];
    for (BSAnnotation *a in self.annotations) [cur addObject:[a copy]];
    [self.undoStack addObject:cur];
    self.annotations = [[self.redoStack lastObject] mutableCopy];
    [self.redoStack removeLastObject];
    self.selectedIndex = -1;
    [self setNeedsDisplay:YES];
}

- (void)resetAllAnnotations {
    if (self.annotations.count == 0 && self.backdropMode == 0) return;
    [self pushUndoSnapshot];
    [self.annotations removeAllObjects];
    self.backdropMode = 0;
    self.selectedIndex = -1;
    self.nextCounter = 1;
    [self setNeedsDisplay:YES];
    [self.controller updateTelemetryLabels];
}

- (void)addImageOverlay:(NSImage *)img {
    if (!img) return;
    [self pushUndoSnapshot];
    BSAnnotation *ann = [[BSAnnotation alloc] init];
    ann.kind = BSToolRect;
    ann.overlayImage = img;
    CGSize bs = self.baseImage.size;
    CGFloat w = fmin(img.size.width, bs.width * 0.7);
    CGFloat h = w * (img.size.height / fmax(1.0, img.size.width));
    ann.startPt = NSMakePoint((bs.width - w) * 0.5, (bs.height - h) * 0.5);
    ann.endPt = NSMakePoint(ann.startPt.x + w, ann.startPt.y + h);
    [self.annotations addObject:ann];
    self.selectedIndex = (NSInteger)self.annotations.count - 1;
    [self.controller selectTool:BSToolSelect];
    [self setNeedsDisplay:YES];
}

// ============================================================================
// Drawing Annotations (including Straight / Curved / Double Arrows!)
// ============================================================================

- (void)drawArrowHeadAt:(NSPoint)tip angle:(CGFloat)ang len:(CGFloat)headLen wid:(CGFloat)headWid {
    CGFloat ux = cos(ang), uy = sin(ang);
    CGFloat px = -uy, py = ux;
    NSPoint base = NSMakePoint(tip.x - ux * headLen * 0.76, tip.y - uy * headLen * 0.76);
    NSPoint leftW = NSMakePoint(tip.x - ux * headLen + px * headWid * 0.56, tip.y - uy * headLen + py * headWid * 0.56);
    NSPoint rightW = NSMakePoint(tip.x - ux * headLen - px * headWid * 0.56, tip.y - uy * headLen - py * headWid * 0.56);
    NSBezierPath *head = [NSBezierPath bezierPath];
    [head moveToPoint:tip];
    [head lineToPoint:leftW];
    [head lineToPoint:base];
    [head lineToPoint:rightW];
    [head closePath];
    [head fill];
}

- (void)drawAnnotation:(BSAnnotation *)ann inBaseSize:(CGSize)baseSize {
    if (ann.overlayImage) {
        NSRect r = [ann boundingRect];
        [NSGraphicsContext saveGraphicsState];
        NSShadow *sh = [[NSShadow alloc] init];
        sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.30];
        sh.shadowBlurRadius = 12.0;
        sh.shadowOffset = NSMakeSize(0, -4.0);
        [sh set];
        [ann.overlayImage drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [NSGraphicsContext restoreGraphicsState];
        return;
    }

    switch (ann.kind) {
        case BSToolLine: {
            [ann.color setStroke];
            NSBezierPath *p = [NSBezierPath bezierPath];
            p.lineWidth = ann.strokeWidth;
            p.lineCapStyle = NSLineCapStyleRound;
            [p moveToPoint:ann.startPt];
            [p lineToPoint:ann.endPt];
            [p stroke];
            break;
        }
        case BSToolArrow: {
            CGFloat dx = ann.endPt.x - ann.startPt.x;
            CGFloat dy = ann.endPt.y - ann.startPt.y;
            CGFloat dist = hypot(dx, dy);
            if (dist < 4.0) break;
            CGFloat headLen = fmax(14.0, ann.strokeWidth * 4.0);
            CGFloat headWid = fmax(10.0, ann.strokeWidth * 2.8);

            [NSGraphicsContext saveGraphicsState];
            NSShadow *sh = [[NSShadow alloc] init];
            sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.28];
            sh.shadowBlurRadius = 5.0;
            sh.shadowOffset = NSMakeSize(0, -2.0);
            [sh set];
            [ann.color setStroke];
            [ann.color setFill];

            NSBezierPath *shaft = [NSBezierPath bezierPath];
            shaft.lineWidth = ann.strokeWidth;
            shaft.lineCapStyle = NSLineCapStyleRound;

            if (ann.subStyle == 1) {
                // Curved quadratic Bézier arrow (Astra signature!)
                CGFloat mx = (ann.startPt.x + ann.endPt.x) * 0.5;
                CGFloat my = (ann.startPt.y + ann.endPt.y) * 0.5;
                CGFloat bend = fmin(48.0, dist * 0.24);
                CGFloat nx = -dy / dist, ny = dx / dist;
                NSPoint ctrl = NSMakePoint(mx + nx * bend, my + ny * bend);
                CGFloat endAng = atan2(ann.endPt.y - ctrl.y, ann.endPt.x - ctrl.x);
                NSPoint endTrim = NSMakePoint(ann.endPt.x - cos(endAng) * headLen * 0.65,
                                              ann.endPt.y - sin(endAng) * headLen * 0.65);
                [shaft moveToPoint:ann.startPt];
                [shaft curveToPoint:endTrim controlPoint1:ctrl controlPoint2:ctrl];
                [shaft stroke];
                [self drawArrowHeadAt:ann.endPt angle:endAng len:headLen wid:headWid];
            } else {
                CGFloat ang = atan2(dy, dx);
                NSPoint sPt = ann.startPt;
                NSPoint ePt = NSMakePoint(ann.endPt.x - cos(ang) * headLen * 0.65,
                                          ann.endPt.y - sin(ang) * headLen * 0.65);
                if (ann.subStyle == 2) {
                    sPt = NSMakePoint(ann.startPt.x + cos(ang) * headLen * 0.65,
                                      ann.startPt.y + sin(ang) * headLen * 0.65);
                }
                [shaft moveToPoint:sPt];
                [shaft lineToPoint:ePt];
                [shaft stroke];
                [self drawArrowHeadAt:ann.endPt angle:ang len:headLen wid:headWid];
                if (ann.subStyle == 2) {
                    [self drawArrowHeadAt:ann.startPt angle:ang + M_PI len:headLen wid:headWid];
                }
            }
            [NSGraphicsContext restoreGraphicsState];
            break;
        }
        case BSToolRect: {
            NSRect r = [ann boundingRect];
            NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:5.0 yRadius:5.0];
            if (ann.styleAlt) {
                [[ann.color colorWithAlphaComponent:0.18] setFill];
                [p fill];
            }
            [ann.color setStroke];
            p.lineWidth = ann.strokeWidth;
            [p stroke];
            break;
        }
        case BSToolOval: {
            NSRect r = [ann boundingRect];
            NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect:r];
            if (ann.styleAlt) {
                [[ann.color colorWithAlphaComponent:0.18] setFill];
                [p fill];
            }
            [ann.color setStroke];
            p.lineWidth = ann.strokeWidth;
            [p stroke];
            break;
        }
        case BSToolPen: {
            if (ann.points.count < 2) break;
            [ann.color setStroke];
            NSBezierPath *p = [NSBezierPath bezierPath];
            p.lineWidth = ann.strokeWidth;
            p.lineCapStyle = NSLineCapStyleRound;
            p.lineJoinStyle = NSLineJoinStyleRound;
            [p moveToPoint:ann.points[0].pointValue];
            for (NSUInteger i = 1; i < ann.points.count; i++) {
                NSPoint prev = ann.points[i - 1].pointValue;
                NSPoint cur = ann.points[i].pointValue;
                NSPoint mid = NSMakePoint((prev.x + cur.x) * 0.5, (prev.y + cur.y) * 0.5);
                [p curveToPoint:mid controlPoint1:prev controlPoint2:prev];
            }
            [p lineToPoint:ann.points.lastObject.pointValue];
            [p stroke];
            break;
        }
        case BSToolHighlighter: {
            [NSGraphicsContext saveGraphicsState];
            // Translucent source-over works crisply on BOTH light and dark UI screenshots!
            if (ann.points.count >= 2) {
                [[ann.color colorWithAlphaComponent:0.38] setStroke];
                NSBezierPath *p = [NSBezierPath bezierPath];
                p.lineWidth = fmax(14.0, ann.strokeWidth * 3.8);
                p.lineCapStyle = NSLineCapStyleRound;
                p.lineJoinStyle = NSLineJoinStyleRound;
                [p moveToPoint:ann.points[0].pointValue];
                for (NSUInteger i = 1; i < ann.points.count; i++) [p lineToPoint:ann.points[i].pointValue];
                [p stroke];
            } else {
                NSRect r = [ann boundingRect];
                [[ann.color colorWithAlphaComponent:0.38] setFill];
                [[NSBezierPath bezierPathWithRoundedRect:r xRadius:4.0 yRadius:4.0] fill];
                [[ann.color colorWithAlphaComponent:0.55] setStroke];
                NSBezierPath *edge = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 0.5, 0.5) xRadius:4.0 yRadius:4.0];
                edge.lineWidth = 1.0;
                [edge stroke];
            }
            [NSGraphicsContext restoreGraphicsState];
            break;
        }
        case BSToolText: {
            if (ann.text.length == 0) break;
            CGFloat fontSize = fmax(14.0, 12.0 + ann.strokeWidth * 2.0);
            NSFont *font = [NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold];
            NSSize ts = [ann.text sizeWithAttributes:@{NSFontAttributeName: font}];
            if (ann.styleAlt) {
                NSRect pill = NSMakeRect(ann.startPt.x - 13.0, ann.startPt.y - 6.0, ts.width + 26.0, ts.height + 12.0);
                [NSGraphicsContext saveGraphicsState];
                NSShadow *sh = [[NSShadow alloc] init];
                sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.26];
                sh.shadowBlurRadius = 8.0;
                sh.shadowOffset = NSMakeSize(0, -2.5);
                [sh set];
                NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:pill xRadius:pill.size.height * 0.5 yRadius:pill.size.height * 0.5];
                [ann.color setFill];
                [bg fill];
                [NSGraphicsContext restoreGraphicsState];
                [ann.text drawAtPoint:ann.startPt withAttributes:@{
                    NSFontAttributeName: font,
                    NSForegroundColorAttributeName: [NSColor whiteColor]
                }];
            } else {
                [ann.text drawAtPoint:ann.startPt withAttributes:@{
                    NSFontAttributeName: font,
                    NSForegroundColorAttributeName: ann.color
                }];
            }
            break;
        }
        case BSToolCounter: {
            CGFloat r = fmax(14.0, 10.0 + ann.strokeWidth * 1.8);
            NSRect circle = NSMakeRect(ann.startPt.x - r, ann.startPt.y - r, r * 2.0, r * 2.0);
            [NSGraphicsContext saveGraphicsState];
            NSShadow *sh = [[NSShadow alloc] init];
            sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.30];
            sh.shadowBlurRadius = 6.0;
            sh.shadowOffset = NSMakeSize(0, -2.0);
            [sh set];
            NSBezierPath *bg = [NSBezierPath bezierPathWithOvalInRect:circle];
            [ann.color setFill];
            [bg fill];
            [NSGraphicsContext restoreGraphicsState];
            [[NSColor whiteColor] setStroke];
            bg.lineWidth = 2.0;
            [bg stroke];

            NSString *num = [NSString stringWithFormat:@"%ld", (long)ann.counterValue];
            NSFont *f = [NSFont systemFontOfSize:r * 1.05 weight:NSFontWeightBold];
            NSDictionary *attrs = @{NSFontAttributeName: f, NSForegroundColorAttributeName: [NSColor whiteColor]};
            NSSize ts = [num sizeWithAttributes:attrs];
            [num drawAtPoint:NSMakePoint(ann.startPt.x - ts.width * 0.5, ann.startPt.y - ts.height * 0.5 - 0.5)
              withAttributes:attrs];
            break;
        }
        case BSToolBlur: {
            NSRect r = NSIntersectionRect([ann boundingRect], NSMakeRect(0, 0, baseSize.width, baseSize.height));
            if (r.size.width < 2 || r.size.height < 2) break;
            if (ann.subStyle == 2) {
                NSColor *bg = [self sampleColorAtImagePoint:NSMakePoint(r.origin.x + 1, r.origin.y + 1)] ?: [NSColor whiteColor];
                [bg setFill];
                [[NSBezierPath bezierPathWithRoundedRect:r xRadius:4.0 yRadius:4.0] fill];
            } else if (self.baseRGBA) {
                CGFloat s = self.backingScale;
                NSInteger pxW = self.baseRGBA.pixelsWide;
                NSInteger pxH = self.baseRGBA.pixelsHigh;
                uint32_t rx = (uint32_t)fmax(0, floor(r.origin.x * s));
                uint32_t ry = (uint32_t)fmax(0, floor((baseSize.height - (r.origin.y + r.size.height)) * s));
                uint32_t rw = (uint32_t)fmin(pxW - rx, ceil(r.size.width * s));
                uint32_t rh = (uint32_t)fmin(pxH - ry, ceil(r.size.height * s));
                if (rw > 0 && rh > 0) {
                    NSBitmapImageRep *patch = [[NSBitmapImageRep alloc]
                        initWithBitmapDataPlanes:NULL pixelsWide:rw pixelsHigh:rh bitsPerSample:8
                                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                  colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:rw * 4 bitsPerPixel:32];
                    const uint8_t *src = self.baseRGBA.bitmapData;
                    uint8_t *dst = patch.bitmapData;
                    size_t srcStride = (size_t)self.baseRGBA.bytesPerRow;
                    size_t dstStride = (size_t)patch.bytesPerRow;
                    for (uint32_t row = 0; row < rh; row++) {
                        memcpy(dst + row * dstStride, src + (ry + row) * srcStride + rx * 4, rw * 4);
                    }
                    uint32_t blk = (uint32_t)fmax(6, lrint((ann.subStyle == 1 ? 10.0 : 5.0) + ann.strokeWidth * 1.5));
                    bs_core_pixelate_region(dst, (size_t)rh * dstStride, rw, rh, 0, 0, rw, rh, blk);
                    if (ann.subStyle == 0) {
                        CIImage *ci = [[CIImage alloc] initWithBitmapImageRep:patch];
                        CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"];
                        [blur setValue:ci forKey:kCIInputImageKey];
                        [blur setValue:@(fmax(4.0, ann.strokeWidth * 1.8)) forKey:kCIInputRadiusKey];
                        CIImage *outCI = [blur.outputImage imageByCroppingToRect:ci.extent];
                        if (outCI) {
                            NSImage *blurred = [[NSImage alloc] initWithSize:r.size];
                            [blurred addRepresentation:[NSCIImageRep imageRepWithCIImage:outCI]];
                            [blurred drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
                            break;
                        }
                    }
                    NSImage *pixImg = [[NSImage alloc] initWithSize:r.size];
                    [pixImg addRepresentation:patch];
                    [pixImg drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
                }
            }
            break;
        }
        case BSToolMagnifier: {
            NSRect r = [ann boundingRect];
            CGFloat diam = fmin(r.size.width, r.size.height);
            if (diam < 20.0) break;
            NSPoint center = NSMakePoint(NSMidX(r), NSMidY(r));
            NSRect circle = NSMakeRect(center.x - diam * 0.5, center.y - diam * 0.5, diam, diam);
            CGFloat mag = fmax(1.8, 1.5 + ann.strokeWidth * 0.18);
            NSRect srcRect = NSMakeRect(center.x - (diam * 0.5) / mag, center.y - (diam * 0.5) / mag, diam / mag, diam / mag);

            [NSGraphicsContext saveGraphicsState];
            NSShadow *sh = [[NSShadow alloc] init];
            sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.38];
            sh.shadowBlurRadius = 14.0;
            sh.shadowOffset = NSMakeSize(0, -4.0);
            [sh set];
            NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:circle];
            [[NSColor whiteColor] setFill];
            [ring fill];
            [NSGraphicsContext restoreGraphicsState];

            [NSGraphicsContext saveGraphicsState];
            [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(circle, 3.0, 3.0)] addClip];
            [self.baseImage drawInRect:circle fromRect:srcRect operation:NSCompositingOperationCopy fraction:1.0];
            [NSGraphicsContext restoreGraphicsState];

            [[NSColor whiteColor] setStroke];
            ring.lineWidth = 3.5;
            [ring stroke];
            break;
        }
        case BSToolMeasure:
            [self drawMeasureHR:ann.measureHRect VR:ann.measureVRect color:ann.color];
            break;
        case BSToolSpotlight:
        default:
            break;
    }
}

- (void)drawMeasureHR:(NSRect)hRect VR:(NSRect)vRect color:(NSColor *)color {
    [color setStroke];
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightSemibold];
    NSColor *pillBg = [NSColor colorWithSRGBRed:0.16 green:0.15 blue:0.19 alpha:0.95];

    if (hRect.size.width > 1.0) {
        CGFloat y = NSMidY(hRect);
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = 1.5;
        [p moveToPoint:NSMakePoint(NSMinX(hRect), y)];
        [p lineToPoint:NSMakePoint(NSMaxX(hRect), y)];
        [p moveToPoint:NSMakePoint(NSMinX(hRect), y - 6)];
        [p lineToPoint:NSMakePoint(NSMinX(hRect), y + 6)];
        [p moveToPoint:NSMakePoint(NSMaxX(hRect), y - 6)];
        [p lineToPoint:NSMakePoint(NSMaxX(hRect), y + 6)];
        [p stroke];

        NSString *lbl = [NSString stringWithFormat:@"%ld px", (long)llround(hRect.size.width)];
        NSSize ts = [lbl sizeWithAttributes:@{NSFontAttributeName: font}];
        NSRect pill = NSMakeRect(NSMidX(hRect) - ts.width * 0.5 - 7, y - ts.height * 0.5 - 3, ts.width + 14, ts.height + 6);
        [pillBg setFill];
        [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:5 yRadius:5] fill];
        [lbl drawAtPoint:NSMakePoint(pill.origin.x + 7, pill.origin.y + 3)
          withAttributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: [NSColor whiteColor]}];
    }

    if (vRect.size.height > 1.0) {
        [color setStroke];
        CGFloat x = NSMidX(vRect);
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = 1.5;
        [p moveToPoint:NSMakePoint(x, NSMinY(vRect))];
        [p lineToPoint:NSMakePoint(x, NSMaxY(vRect))];
        [p moveToPoint:NSMakePoint(x - 6, NSMinY(vRect))];
        [p lineToPoint:NSMakePoint(x + 6, NSMinY(vRect))];
        [p moveToPoint:NSMakePoint(x - 6, NSMaxY(vRect))];
        [p lineToPoint:NSMakePoint(x + 6, NSMaxY(vRect))];
        [p stroke];

        NSString *lbl = [NSString stringWithFormat:@"%ld px", (long)llround(vRect.size.height)];
        NSSize ts = [lbl sizeWithAttributes:@{NSFontAttributeName: font}];
        NSRect pill = NSMakeRect(x + 8, NSMidY(vRect) - ts.height * 0.5 - 3, ts.width + 14, ts.height + 6);
        [pillBg setFill];
        [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:5 yRadius:5] fill];
        [lbl drawAtPoint:NSMakePoint(pill.origin.x + 7, pill.origin.y + 3)
          withAttributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: [NSColor whiteColor]}];
    }
}

- (void)drawSpotlightsInBaseSize:(CGSize)baseSize {
    NSMutableArray<BSAnnotation *> *spots = [NSMutableArray array];
    for (BSAnnotation *a in self.annotations) if (a.kind == BSToolSpotlight) [spots addObject:a];
    if (self.draft && self.draft.kind == BSToolSpotlight) [spots addObject:self.draft];
    if (spots.count == 0) return;

    NSBezierPath *mask = [NSBezierPath bezierPathWithRect:NSMakeRect(0, 0, baseSize.width, baseSize.height)];
    for (BSAnnotation *s in spots) {
        [mask appendBezierPath:[NSBezierPath bezierPathWithRoundedRect:[s boundingRect] xRadius:8.0 yRadius:8.0]];
    }
    mask.windingRule = NSWindingRuleEvenOdd;
    [[NSColor colorWithWhite:0.0 alpha:0.54] setFill];
    [mask fill];
}

- (void)drawBackdropInRect:(NSRect)fullRect {
    if (self.backdropMode == 1) {
        NSURL *wpURL = [[NSWorkspace sharedWorkspace] desktopImageURLForScreen:[NSScreen mainScreen]];
        NSImage *wp = wpURL ? [[NSImage alloc] initWithContentsOfURL:wpURL] : nil;
        if (wp && wp.size.width > 0 && wp.size.height > 0) {
            CGFloat fill = fmax(fullRect.size.width / wp.size.width, fullRect.size.height / wp.size.height);
            CGFloat dw = wp.size.width * fill, dh = wp.size.height * fill;
            [wp drawInRect:NSMakeRect(fullRect.origin.x + (fullRect.size.width - dw) * 0.5,
                                      fullRect.origin.y + (fullRect.size.height - dh) * 0.5, dw, dh)
                  fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
            return;
        }
        NSGradient *g = [[NSGradient alloc] initWithColors:@[
            [NSColor colorWithSRGBRed:0.15 green:0.12 blue:0.44 alpha:1.0],
            [NSColor colorWithSRGBRed:0.42 green:0.32 blue:0.78 alpha:1.0],
            [NSColor colorWithSRGBRed:0.94 green:0.65 blue:0.68 alpha:1.0]
        ]];
        [g drawInRect:fullRect angle:42.0];
    } else if (self.backdropMode == 2) {
        NSGradient *g = [[NSGradient alloc] initWithColors:@[
            [NSColor colorWithSRGBRed:0.07 green:0.14 blue:0.26 alpha:1.0],
            [NSColor colorWithSRGBRed:0.14 green:0.30 blue:0.48 alpha:1.0],
            [NSColor colorWithSRGBRed:0.30 green:0.52 blue:0.68 alpha:1.0]
        ]];
        [g drawInRect:fullRect angle:135.0];
    } else if (self.backdropMode == 3) {
        [self.activeColor setFill];
        NSRectFill(fullRect);
    }
}

- (void)drawSceneInOrigin:(NSPoint)origin scale:(CGFloat)scale includeUI:(BOOL)includeUI {
    CGSize baseSize = self.baseImage.size;
    CGSize effSize = [self effectiveCanvasPtSize];
    CGFloat pad = (self.backdropMode != 0) ? self.backdropPadding : 0.0;

    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *xf = [NSAffineTransform transform];
    [xf translateXBy:origin.x yBy:origin.y];
    [xf scaleBy:scale];
    [xf concat];

    if (self.backdropMode != 0) {
        [self drawBackdropInRect:NSMakeRect(0, 0, effSize.width, effSize.height)];
    }

    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *imgXf = [NSAffineTransform transform];
    [imgXf translateXBy:pad yBy:pad];
    [imgXf concat];

    if (self.backdropMode != 0) {
        [NSGraphicsContext saveGraphicsState];
        NSShadow *sh = [[NSShadow alloc] init];
        sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.42];
        sh.shadowBlurRadius = 28.0;
        sh.shadowOffset = NSMakeSize(0, -10.0);
        [sh set];
        [[NSColor whiteColor] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, baseSize.width, baseSize.height)
                                         xRadius:self.backdropRadius yRadius:self.backdropRadius] fill];
        [NSGraphicsContext restoreGraphicsState];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, baseSize.width, baseSize.height)
                                         xRadius:self.backdropRadius yRadius:self.backdropRadius] addClip];
    }

    [self.baseImage drawInRect:NSMakeRect(0, 0, baseSize.width, baseSize.height)
                      fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];

    for (BSAnnotation *a in self.annotations) if (a.kind == BSToolBlur) [self drawAnnotation:a inBaseSize:baseSize];
    if (self.draft && self.draft.kind == BSToolBlur) [self drawAnnotation:self.draft inBaseSize:baseSize];

    [self drawSpotlightsInBaseSize:baseSize];

    for (NSUInteger i = 0; i < self.annotations.count; i++) {
        BSAnnotation *a = self.annotations[i];
        if (a.kind == BSToolBlur || a.kind == BSToolSpotlight) continue;
        if ((NSInteger)i == self.editingTextAnnIndex && self.inlineTextField) continue;
        [self drawAnnotation:a inBaseSize:baseSize];
    }
    if (self.draft && self.draft.kind != BSToolBlur && self.draft.kind != BSToolSpotlight) {
        [self drawAnnotation:self.draft inBaseSize:baseSize];
    }

    if (includeUI && self.activeTool == BSToolMeasure && self.hasHoverMeasure) {
        [self drawMeasureHR:self.hoverMeasureH VR:self.hoverMeasureV color:[self.activeColor colorWithAlphaComponent:0.9]];
    }

    if (includeUI && self.selectedIndex >= 0 && self.selectedIndex < (NSInteger)self.annotations.count) {
        NSRect br = NSInsetRect([self.annotations[self.selectedIndex] boundingRect], -3.0, -3.0);
        NSBezierPath *sel = [NSBezierPath bezierPathWithRect:br];
        CGFloat dash[2] = {5.0, 3.0};
        [sel setLineDash:dash count:2 phase:0];
        sel.lineWidth = 1.5 / fmax(0.25, scale);
        [bs_col_accent() setStroke];
        [sel stroke];
    }

    if (includeUI && self.activeTool == BSToolCrop && self.hasCropRect) {
        NSBezierPath *dim = [NSBezierPath bezierPathWithRect:NSMakeRect(0, 0, baseSize.width, baseSize.height)];
        [dim appendBezierPath:[NSBezierPath bezierPathWithRect:self.cropRect]];
        dim.windingRule = NSWindingRuleEvenOdd;
        [[NSColor colorWithWhite:0.0 alpha:0.52] setFill];
        [dim fill];
        NSBezierPath *cr = [NSBezierPath bezierPathWithRect:self.cropRect];
        cr.lineWidth = 2.0 / fmax(0.25, scale);
        [[NSColor whiteColor] setStroke];
        [cr stroke];
    }

    [NSGraphicsContext restoreGraphicsState];
    [NSGraphicsContext restoreGraphicsState];
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect clip = NSIntersectionRect(dirtyRect, self.bounds);
    [self.dotGridColor setFill];
    NSRectFill(clip);

    if (!self.baseImage) return;
    NSRect dr = [self imageDisplayRect];

    [NSGraphicsContext saveGraphicsState];
    NSShadow *sh = [[NSShadow alloc] init];
    sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.48];
    sh.shadowBlurRadius = 26.0;
    sh.shadowOffset = NSMakeSize(0, -10.0);
    [sh set];
    // NSRectFill copies, so the shadow's transparent pixels would punch a hole in the canvas.
    [[NSColor blackColor] setFill];
    NSRectFillUsingOperation(dr, NSCompositingOperationSourceOver);
    [NSGraphicsContext restoreGraphicsState];

    [self drawSceneInOrigin:dr.origin scale:self.zoom includeUI:YES];

    // Subtle 1px dark specular frame around capture
    [[NSColor colorWithWhite:1.0 alpha:0.10] setStroke];
    NSBezierPath *frame = [NSBezierPath bezierPathWithRect:NSInsetRect(dr, 0.5, 0.5)];
    frame.lineWidth = 1.0;
    [frame stroke];
}

- (NSImage *)renderFinalImage {
    [self commitInlineText];
    CGSize eff = [self effectiveCanvasPtSize];
    NSInteger pxW = MAX(1, (NSInteger)llround(eff.width * self.backingScale));
    NSInteger pxH = MAX(1, (NSInteger)llround(eff.height * self.backingScale));
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:pxW pixelsHigh:pxH bitsPerSample:8
                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:pxW * 4 bitsPerPixel:32];
    rep.size = eff;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [NSGraphicsContext setCurrentContext:ctx];
    [self drawSceneInOrigin:NSZeroPoint scale:1.0 includeUI:NO];
    [NSGraphicsContext restoreGraphicsState];
    NSImage *out = [[NSImage alloc] initWithSize:eff];
    [out addRepresentation:rep];
    return out;
}

- (NSColor *)sampleColorAtImagePoint:(NSPoint)ip {
    if (!self.baseRGBA || !self.baseImage) return nil;
    CGSize bs = self.baseImage.size;
    if (ip.x < 0 || ip.y < 0 || ip.x >= bs.width || ip.y >= bs.height) return nil;
    NSInteger px = MAX(0, MIN(self.baseRGBA.pixelsWide - 1, (NSInteger)floor(ip.x * self.backingScale)));
    NSInteger py = MAX(0, MIN(self.baseRGBA.pixelsHigh - 1, (NSInteger)floor((bs.height - 1.0 - ip.y) * self.backingScale)));
    const uint8_t *data = self.baseRGBA.bitmapData;
    size_t idx = (size_t)py * (size_t)self.baseRGBA.bytesPerRow + (size_t)px * 4;
    return [NSColor colorWithSRGBRed:data[idx] / 255.0 green:data[idx + 1] / 255.0 blue:data[idx + 2] / 255.0 alpha:1.0];
}

- (void)updateSmartMeasureAtImagePoint:(NSPoint)ip {
    if (!self.baseRGBA || !self.baseImage) { self.hasHoverMeasure = NO; return; }
    CGSize bs = self.baseImage.size;
    if (ip.x < 0 || ip.y < 0 || ip.x >= bs.width || ip.y >= bs.height) { self.hasHoverMeasure = NO; return; }
    uint32_t w = (uint32_t)self.baseRGBA.pixelsWide;
    uint32_t h = (uint32_t)self.baseRGBA.pixelsHigh;
    uint32_t px = (uint32_t)MAX(0, MIN((NSInteger)w - 1, (NSInteger)floor(ip.x * self.backingScale)));
    uint32_t py = (uint32_t)MAX(0, MIN((NSInteger)h - 1, (NSInteger)floor((bs.height - 1.0 - ip.y) * self.backingScale)));
    BSMeasureResult res = bs_core_measure_at(self.baseRGBA.bitmapData, (size_t)self.baseRGBA.bytesPerRow * (size_t)h, w, h, px, py, 36);
    CGFloat s = self.backingScale;
    self.hoverMeasureH = NSMakeRect(res.left / s, ip.y - 1.0, fmax(1.0, (res.right + 1 - res.left) / s), 2.0);
    self.hoverMeasureV = NSMakeRect(ip.x - 1.0, bs.height - ((res.bottom + 1) / s), 2.0, fmax(1.0, (res.bottom + 1 - res.top) / s));
    self.hasHoverMeasure = YES;
}

- (void)beginInlineTextAtImagePoint:(NSPoint)ip existingIndex:(NSInteger)existingIdx {
    [self commitInlineText];
    self.inlineTextImgPt = ip;
    self.editingTextAnnIndex = existingIdx;
    NSString *initial = @"";
    NSColor *col = self.activeColor;
    BOOL filled = self.textFilledBadge;
    CGFloat sw = self.strokeWidth;
    if (existingIdx >= 0 && existingIdx < (NSInteger)self.annotations.count) {
        BSAnnotation *a = self.annotations[existingIdx];
        initial = a.text ?: @""; col = a.color; filled = a.styleAlt; sw = a.strokeWidth;
    }
    CGFloat fontSize = fmax(14.0, 12.0 + sw * 2.0) * self.zoom;
    NSPoint vp = [self viewPointFromImagePoint:ip];
    NSTextField *tf = [[NSTextField alloc] initWithFrame:NSMakeRect(vp.x - 12, vp.y - 6, 220, fontSize + 16)];
    tf.stringValue = initial;
    tf.font = [NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold];
    tf.bordered = NO;
    tf.focusRingType = NSFocusRingTypeNone;
    tf.drawsBackground = YES;
    tf.backgroundColor = filled ? col : [NSColor colorWithWhite:0.12 alpha:0.92];
    tf.textColor = filled ? [NSColor whiteColor] : col;
    tf.wantsLayer = YES;
    tf.layer.cornerRadius = (fontSize + 16) * 0.5;
    tf.delegate = self;
    [self addSubview:tf];
    self.inlineTextField = tf;
    [self.window makeFirstResponder:tf];
    [self setNeedsDisplay:YES];
}

- (void)commitInlineText {
    if (!self.inlineTextField) return;
    NSString *txt = [self.inlineTextField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    [self.inlineTextField removeFromSuperview];
    self.inlineTextField = nil;

    if (self.editingTextAnnIndex >= 0 && self.editingTextAnnIndex < (NSInteger)self.annotations.count) {
        [self pushUndoSnapshot];
        if (txt.length == 0) [self.annotations removeObjectAtIndex:self.editingTextAnnIndex];
        else self.annotations[self.editingTextAnnIndex].text = txt;
    } else if (txt.length > 0) {
        [self pushUndoSnapshot];
        BSAnnotation *ann = [[BSAnnotation alloc] init];
        ann.kind = BSToolText;
        ann.startPt = self.inlineTextImgPt;
        ann.color = self.activeColor;
        ann.strokeWidth = self.strokeWidth;
        ann.styleAlt = self.textFilledBadge;
        ann.text = txt;
        [self.annotations addObject:ann];
        self.selectedIndex = (NSInteger)self.annotations.count - 1;
    }
    self.editingTextAnnIndex = -1;
    [self.window makeFirstResponder:self];
    [self setNeedsDisplay:YES];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(insertNewline:) || commandSelector == @selector(cancelOperation:)) {
        [self commitInlineText];
        return YES;
    }
    return NO;
}
- (void)controlTextDidEndEditing:(NSNotification *)obj { [self commitInlineText]; }

- (void)applyCropIfActive {
    if (!self.hasCropRect || self.cropRect.size.width < 8 || self.cropRect.size.height < 8) { [self cancelCrop]; return; }
    NSRect cr = NSIntersectionRect(self.cropRect, NSMakeRect(0, 0, self.baseImage.size.width, self.baseImage.size.height));
    if (cr.size.width < 8 || cr.size.height < 8) { [self cancelCrop]; return; }
    NSImage *rendered = [self renderFinalImage];
    CGFloat pad = (self.backdropMode != 0) ? self.backdropPadding : 0.0;
    NSRect srcRect = NSOffsetRect(cr, pad, pad);
    NSInteger pxW = MAX(1, (NSInteger)llround(cr.size.width * self.backingScale));
    NSInteger pxH = MAX(1, (NSInteger)llround(cr.size.height * self.backingScale));
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:pxW pixelsHigh:pxH bitsPerSample:8
                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:pxW * 4 bitsPerPixel:32];
    rep.size = cr.size;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [rendered drawInRect:NSMakeRect(0, 0, cr.size.width, cr.size.height) fromRect:srcRect operation:NSCompositingOperationCopy fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    NSImage *cropped = [[NSImage alloc] initWithSize:cr.size];
    [cropped addRepresentation:rep];
    [self.annotations removeAllObjects]; [self.undoStack removeAllObjects]; [self.redoStack removeAllObjects];
    self.backdropMode = 0; self.hasCropRect = NO;
    [self setBaseImageAndRefreshRGBA:cropped];
    [self.controller selectTool:BSToolSelect];
    [self.controller updateTelemetryLabels];
    [self setNeedsDisplay:YES];
}

- (void)cancelCrop {
    self.hasCropRect = NO;
    [self.controller selectTool:BSToolSelect];
    [self setNeedsDisplay:YES];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint vp = [self convertPoint:event.locationInWindow fromView:nil];
    NSPoint ip = [self imagePointFromViewPoint:vp];
    NSColor *c = [self sampleColorAtImagePoint:ip];
    if (c) [self.controller updateHoveredColor:c hex:bs_hex_from_color(c)];
    if (self.activeTool == BSToolMeasure) { [self updateSmartMeasureAtImagePoint:ip]; [self setNeedsDisplay:YES]; }
}

- (void)mouseDown:(NSEvent *)event {
    if (self.inlineTextField) [self commitInlineText];
    [self.window makeFirstResponder:self];
    NSPoint vp = [self convertPoint:event.locationInWindow fromView:nil];
    NSPoint ip = [self imagePointFromViewPoint:vp];

    if (self.activeTool == BSToolSelect) {
        NSInteger hit = -1;
        for (NSInteger i = (NSInteger)self.annotations.count - 1; i >= 0; i--) {
            if (NSPointInRect(ip, NSInsetRect([self.annotations[i] boundingRect], -6.0, -6.0))) { hit = i; break; }
        }
        self.selectedIndex = hit;
        if (hit >= 0 && event.clickCount == 2 && self.annotations[hit].kind == BSToolText) {
            [self beginInlineTextAtImagePoint:self.annotations[hit].startPt existingIndex:hit];
            return;
        }
        if (hit >= 0) { [self pushUndoSnapshot]; self.isDragging = YES; self.dragLastImgPt = ip; }
        [self setNeedsDisplay:YES];
        return;
    }
    if (self.activeTool == BSToolText) { [self beginInlineTextAtImagePoint:ip existingIndex:-1]; return; }
    if (self.activeTool == BSToolCounter) {
        [self pushUndoSnapshot];
        BSAnnotation *ann = [[BSAnnotation alloc] init];
        ann.kind = BSToolCounter; ann.startPt = ip; ann.color = self.activeColor;
        ann.strokeWidth = self.strokeWidth; ann.counterValue = self.nextCounter++;
        [self.annotations addObject:ann]; self.selectedIndex = (NSInteger)self.annotations.count - 1;
        [self setNeedsDisplay:YES];
        return;
    }
    if (self.activeTool == BSToolMeasure) {
        [self updateSmartMeasureAtImagePoint:ip];
        if (self.hasHoverMeasure) {
            [self pushUndoSnapshot];
            BSAnnotation *ann = [[BSAnnotation alloc] init];
            ann.kind = BSToolMeasure; ann.startPt = ip; ann.color = self.activeColor;
            ann.measureHRect = self.hoverMeasureH; ann.measureVRect = self.hoverMeasureV;
            [self.annotations addObject:ann]; self.selectedIndex = (NSInteger)self.annotations.count - 1;
            [self setNeedsDisplay:YES];
        }
        return;
    }
    if (self.activeTool == BSToolCrop) {
        self.isDragging = YES; self.dragLastImgPt = ip; self.hasCropRect = YES;
        self.cropRect = NSMakeRect(ip.x, ip.y, 1, 1); [self setNeedsDisplay:YES];
        return;
    }
    self.isDragging = YES;
    BSAnnotation *d = [[BSAnnotation alloc] init];
    d.kind = self.activeTool; d.startPt = ip; d.endPt = ip; d.color = self.activeColor;
    d.strokeWidth = self.strokeWidth;
    d.styleAlt = (self.activeTool == BSToolText) ? self.textFilledBadge : NO;
    d.subStyle = (self.activeTool == BSToolArrow) ? self.arrowSubStyle : self.blurSubStyle;
    if (d.kind == BSToolPen || d.kind == BSToolHighlighter) [d.points addObject:[NSValue valueWithPoint:ip]];
    self.draft = d;
    [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.isDragging) return;
    NSPoint vp = [self convertPoint:event.locationInWindow fromView:nil];
    NSPoint ip = [self imagePointFromViewPoint:vp];
    if (self.activeTool == BSToolSelect && self.selectedIndex >= 0) {
        [self.annotations[self.selectedIndex] translateByDX:ip.x - self.dragLastImgPt.x dy:ip.y - self.dragLastImgPt.y];
        self.dragLastImgPt = ip; [self setNeedsDisplay:YES]; return;
    }
    if (self.activeTool == BSToolCrop) {
        self.cropRect = NSMakeRect(fmin(self.dragLastImgPt.x, ip.x), fmin(self.dragLastImgPt.y, ip.y),
                                   fabs(ip.x - self.dragLastImgPt.x), fabs(ip.y - self.dragLastImgPt.y));
        [self setNeedsDisplay:YES]; return;
    }
    if (self.draft) {
        if (self.draft.kind == BSToolPen || self.draft.kind == BSToolHighlighter) {
            [self.draft.points addObject:[NSValue valueWithPoint:ip]];
        } else {
            if ((event.modifierFlags & NSEventModifierFlagShift) &&
                (self.draft.kind == BSToolRect || self.draft.kind == BSToolOval || self.draft.kind == BSToolMagnifier)) {
                CGFloat dx = ip.x - self.draft.startPt.x, dy = ip.y - self.draft.startPt.y;
                CGFloat m = fmax(fabs(dx), fabs(dy));
                ip = NSMakePoint(self.draft.startPt.x + (dx >= 0 ? m : -m), self.draft.startPt.y + (dy >= 0 ? m : -m));
            }
            self.draft.endPt = ip;
        }
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseUp:(NSEvent *)event {
    if (!self.isDragging) return;
    self.isDragging = NO;
    if (self.draft) {
        BOOL valid = (self.draft.kind == BSToolPen || self.draft.kind == BSToolHighlighter)
            ? (self.draft.points.count >= 2)
            : (hypot(self.draft.endPt.x - self.draft.startPt.x, self.draft.endPt.y - self.draft.startPt.y) >= 4.0);
        if (valid) {
            [self pushUndoSnapshot];
            [self.annotations addObject:self.draft];
            self.selectedIndex = (NSInteger)self.annotations.count - 1;
        }
        self.draft = nil;
        [self setNeedsDisplay:YES];
    }
}

- (void)bsUndo:(id)sender { [self performUndo]; }
- (void)bsRedo:(id)sender { [self performRedo]; }
- (void)copy:(id)sender   { [self.controller copyRenderedToClipboardAndClose:NO]; }
- (void)paste:(id)sender  {
    NSImage *clipImg = [[NSImage alloc] initWithPasteboard:[NSPasteboard generalPasteboard]];
    if (clipImg) [self addImageOverlay:clipImg];
}
- (void)cancelOperation:(id)sender { [self.controller handleEscapeKey]; }

- (void)keyDown:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSString *ch = event.charactersIgnoringModifiers.lowercaseString;

    if (event.keyCode == kVK_Escape) { [self.controller handleEscapeKey]; return; }
    if (event.keyCode == kVK_Tab) {
        NSString *hex = self.controller.currentHoveredHex ?: @"#7256DB";
        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        [pb setString:hex forType:NSPasteboardTypeString];
        bs_app_show_toast(@"Color Copied", hex);
        return;
    }
    if ((event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter) && self.activeTool == BSToolCrop && self.hasCropRect) {
        [self applyCropIfActive]; return;
    }
    if ((event.keyCode == kVK_Delete || event.keyCode == kVK_ForwardDelete) &&
        self.selectedIndex >= 0 && self.selectedIndex < (NSInteger)self.annotations.count) {
        [self pushUndoSnapshot]; [self.annotations removeObjectAtIndex:self.selectedIndex];
        self.selectedIndex = -1; [self setNeedsDisplay:YES]; return;
    }
    if (mods & NSEventModifierFlagCommand) {
        if ([ch isEqualToString:@"k"]) { [self.controller openQuickPalette]; return; }
        if ([ch isEqualToString:@"z"]) { if (mods & NSEventModifierFlagShift) [self performRedo]; else [self performUndo]; return; }
        if ([ch isEqualToString:@"c"]) { [self.controller copyRenderedToClipboardAndClose:NO]; return; }
        if ([ch isEqualToString:@"s"]) { [self.controller saveRenderedImage]; return; }
        if ([ch isEqualToString:@"p"]) { [self.controller pinRenderedImage]; return; }
        if ([ch isEqualToString:@"a"]) {
            bs_capture_area_for_callback(^(NSImage *img, CGFloat scale) { if (img) [self addImageOverlay:img]; });
            return;
        }
        if ([ch isEqualToString:@"v"]) { [self paste:nil]; return; }
        if ([ch isEqualToString:@"="] || [ch isEqualToString:@"+"]) { self.zoom = fmin(6.0, self.zoom * 1.25); [self.controller updateTelemetryLabels]; [self setNeedsDisplay:YES]; return; }
        if ([ch isEqualToString:@"-"]) { self.zoom = fmax(0.15, self.zoom / 1.25); [self.controller updateTelemetryLabels]; [self setNeedsDisplay:YES]; return; }
        if ([ch isEqualToString:@"0"]) { self.zoom = 1.0; [self.controller updateTelemetryLabels]; [self setNeedsDisplay:YES]; return; }
        return;
    }
    if (mods == 0) {
        if ([ch isEqualToString:@"v"]) { [self.controller selectTool:BSToolSelect]; return; }
        if ([ch isEqualToString:@"a"]) { [self.controller selectTool:BSToolArrow]; return; }
        if ([ch isEqualToString:@"t"]) { [self.controller selectTool:BSToolText]; return; }
        if ([ch isEqualToString:@"d"]) { [self.controller selectTool:BSToolMeasure]; return; }
        if ([ch isEqualToString:@"r"]) { [self.controller selectTool:BSToolRect]; return; }
        if ([ch isEqualToString:@"f"]) { [self.controller selectTool:BSToolBackdrop]; return; }
        if ([ch isEqualToString:@"p"]) { [self.controller selectTool:BSToolPen]; return; }
        if ([ch isEqualToString:@"m"]) { [self.controller selectTool:BSToolMagnifier]; return; }
        if ([ch isEqualToString:@"b"]) { [self.controller selectTool:BSToolBlur]; return; }
        if ([ch isEqualToString:@"h"]) { [self.controller selectTool:BSToolHighlighter]; return; }
        if ([ch isEqualToString:@"s"]) { [self.controller selectTool:BSToolSpotlight]; return; }
        if ([ch isEqualToString:@"c"]) { [self.controller selectTool:BSToolCounter]; return; }
        if ([ch isEqualToString:@"o"]) { [self.controller selectTool:BSToolOval]; return; }
        if ([ch isEqualToString:@"l"]) { [self.controller selectTool:BSToolLine]; return; }
        if ([ch isEqualToString:@"k"]) { [self.controller selectTool:BSToolCrop]; return; }
    }
    [super keyDown:event];
}

- (void)scrollWheel:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagCommand) {
        self.zoom = fmax(0.15, fmin(6.0, self.zoom * (event.scrollingDeltaY > 0 ? 1.08 : 1.0 / 1.08)));
        [self.controller updateTelemetryLabels]; [self setNeedsDisplay:YES]; return;
    }
    [super scrollWheel:event];
}
- (void)magnifyWithEvent:(NSEvent *)event {
    self.zoom = fmax(0.15, fmin(6.0, self.zoom * (1.0 + event.magnification)));
    [self.controller updateTelemetryLabels]; [self setNeedsDisplay:YES];
}

@end

// ============================================================================
// BSEditorWindowController (Astra Carbon/Vermilion Floating Dock + Status Bar)
// ============================================================================

@implementation BSEditorWindowController

- (instancetype)initWithImage:(NSImage *)image scale:(CGFloat)scale {
    NSScreen *scr = [NSScreen mainScreen];
    NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1440, 900);
    CGFloat initW = fmax(920.0, fmin(vf.size.width * 0.80, image.size.width + 200.0));
    CGFloat initH = fmax(580.0, fmin(vf.size.height * 0.82, image.size.height + 168.0));
    NSRect winRect = NSMakeRect(NSMidX(vf) - initW * 0.5, NSMidY(vf) - initH * 0.5, initW, initH);

    NSWindow *win = [[NSWindow alloc] initWithContentRect:winRect
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                          NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
                                                          NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.titleVisibility = NSWindowTitleHidden;
    win.titlebarAppearsTransparent = YES;
    win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    win.backgroundColor = bs_col_chrome();
    win.minSize = NSMakeSize(820.0, 480.0);

    self = [super initWithWindow:win];
    if (self) {
        win.delegate = self;
        _toolButtons = [NSMutableDictionary dictionary];
        _swatchButtons = [NSMutableArray array];
        _currentHoveredHex = @"#7256DB";
        [self buildUIWithImage:image scale:scale];
    }
    return self;
}

- (NSButton *)makeChromeIconBtn:(NSString *)sym tip:(NSString *)tip action:(SEL)sel x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(x, y, w, h)];
    b.bordered = NO;
    b.buttonType = NSButtonTypeMomentaryChange;
    b.image = bs_sf_icon(sym, 14.0, NSFontWeightMedium);
    b.contentTintColor = [NSColor colorWithWhite:0.78 alpha:1.0];
    b.toolTip = tip;
    b.target = self;
    b.action = sel;
    b.wantsLayer = YES;
    b.layer.cornerRadius = 7.0;
    return b;
}

- (NSButton *)makePillActionBtn:(NSString *)title sym:(NSString *)sym primary:(BOOL)primary action:(SEL)sel frame:(NSRect)f {
    NSButton *b = [[NSButton alloc] initWithFrame:f];
    b.bordered = NO;
    b.title = title;
    b.image = bs_sf_icon(sym, 12.5, NSFontWeightSemibold);
    b.imagePosition = NSImageLeading;
    b.imageHugsTitle = YES;
    b.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
    b.contentTintColor = primary ? [NSColor whiteColor] : [NSColor colorWithWhite:0.88 alpha:1.0];
    b.target = self;
    b.action = sel;
    b.wantsLayer = YES;
    b.layer.cornerRadius = 7.0;
    if (primary) {
        b.layer.backgroundColor = bs_col_vermilion().CGColor;
        b.layer.borderWidth = 0.75;
        b.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
    } else {
        b.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.07].CGColor;
        b.layer.borderWidth = 0.75;
        b.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.12].CGColor;
    }
    return b;
}

- (void)buildUIWithImage:(NSImage *)image scale:(CGFloat)scale {
    NSView *root = self.window.contentView;
    root.wantsLayer = YES;
    CGFloat W = root.bounds.size.width;
    CGFloat H = root.bounds.size.height;
    CGFloat topH = 46.0;
    CGFloat footH = 40.0;

    // 1. Canvas Area (added FIRST so chrome + floating cards sit above it!)
    self.canvasView = [[BSCanvasView alloc] initWithImage:image scale:scale];
    self.canvasView.controller = self;
    self.canvasView.frame = NSMakeRect(0, footH, W, H - topH - footH);
    self.canvasView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.canvasView.zoom = bs_core_compute_fit_zoom(image.size.width, image.size.height, W - 40.0, H - topH - footH - 80.0);
    [root addSubview:self.canvasView];

    // 2. Top Chrome Bar (Astra Concept 3!)
    NSView *top = [[NSView alloc] initWithFrame:NSMakeRect(0, H - topH, W, topH)];
    top.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    top.wantsLayer = YES;
    top.layer.backgroundColor = bs_col_chrome().CGColor;

    NSView *topBorder = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, W, 1)];
    topBorder.autoresizingMask = NSViewWidthSizable;
    topBorder.wantsLayer = YES;
    topBorder.layer.backgroundColor = bs_col_hairline().CGColor;
    [top addSubview:topBorder];

    // Left: filename + Undo / Redo (after native traffic lights)
    NSMutableAttributedString *fileName = [[NSMutableAttributedString alloc]
        initWithString:@"Lancet"
            attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
                         NSForegroundColorAttributeName: [NSColor colorWithWhite:0.93 alpha:1.0]}];
    [fileName appendAttributedString:[[NSAttributedString alloc]
        initWithString:@".png"
            attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular],
                         NSForegroundColorAttributeName: [NSColor colorWithWhite:0.52 alpha:1.0]}]];
    NSTextField *fileTitle = [NSTextField labelWithAttributedString:fileName];
    fileTitle.frame = NSMakeRect(84, 14, 100, 18);
    [top addSubview:fileTitle];

    NSView *lSep = [[NSView alloc] initWithFrame:NSMakeRect(190, 14, 1, 18)];
    lSep.wantsLayer = YES;
    lSep.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.14].CGColor;
    [top addSubview:lSep];

    [top addSubview:[self makeChromeIconBtn:@"arrow.uturn.backward" tip:@"Undo (⌘Z)" action:@selector(actUndo:) x:200 y:9 w:28 h:28]];
    [top addSubview:[self makeChromeIconBtn:@"arrow.uturn.forward" tip:@"Redo (⇧⌘Z)" action:@selector(actRedo:) x:232 y:9 w:28 h:28]];

    // Right: Pin, Quick Actions (⌘K), sep, Save, Vermilion Copy!
    NSView *rightActions = [[NSView alloc] initWithFrame:NSMakeRect(W - 260, 0, 248, topH)];
    rightActions.autoresizingMask = NSViewMinXMargin;
    [rightActions addSubview:[self makeChromeIconBtn:@"pin" tip:@"Pin Floating Window (⌘P)" action:@selector(actPin:) x:0 y:9 w:28 h:28]];
    [rightActions addSubview:[self makeChromeIconBtn:@"command" tip:@"Quick Actions Palette (⌘K)" action:@selector(actOpenPalette:) x:34 y:9 w:28 h:28]];

    NSView *rSep = [[NSView alloc] initWithFrame:NSMakeRect(70, 14, 1, 18)];
    rSep.wantsLayer = YES;
    rSep.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.14].CGColor;
    [rightActions addSubview:rSep];

    [rightActions addSubview:[self makePillActionBtn:@" Save" sym:@"arrow.down.to.line" primary:NO action:@selector(actSave:) frame:NSMakeRect(82, 9, 76, 28)]];
    [rightActions addSubview:[self makePillActionBtn:@" Copy" sym:@"doc.on.doc" primary:YES action:@selector(actCopy:) frame:NSMakeRect(166, 9, 80, 28)]];
    [top addSubview:rightActions];

    [root addSubview:top];
    self.topBarView = top;

    // 3. Bottom Status Bar (Astra Concept 3: #HEX Tab | Size | - Zoom + | ESC Copy & Close!)
    NSView *foot = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, W, footH)];
    foot.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    foot.wantsLayer = YES;
    foot.layer.backgroundColor = bs_col_footer().CGColor;

    NSView *footBorder = [[NSView alloc] initWithFrame:NSMakeRect(0, footH - 1, W, 1)];
    footBorder.autoresizingMask = NSViewWidthSizable;
    footBorder.wantsLayer = YES;
    footBorder.layer.backgroundColor = bs_col_hairline().CGColor;
    [foot addSubview:footBorder];

    // Left telemetry: color swatch + #HEX + [Tab] + sep + size
    self.liveColorDot = [[NSView alloc] initWithFrame:NSMakeRect(16, 13, 14, 14)];
    self.liveColorDot.wantsLayer = YES;
    self.liveColorDot.layer.cornerRadius = 3.5;
    self.liveColorDot.layer.backgroundColor = [NSColor colorWithSRGBRed:0.447 green:0.337 blue:0.859 alpha:1.0].CGColor;
    self.liveColorDot.layer.borderWidth = 0.75;
    self.liveColorDot.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
    [foot addSubview:self.liveColorDot];

    self.liveHexLabel = [NSTextField labelWithString:@"#7256DB"];
    self.liveHexLabel.font = [NSFont monospacedSystemFontOfSize:12.0 weight:NSFontWeightMedium];
    self.liveHexLabel.textColor = [NSColor colorWithWhite:0.82 alpha:1.0];
    self.liveHexLabel.frame = NSMakeRect(38, 12, 66, 16);
    [foot addSubview:self.liveHexLabel];

    [foot addSubview:bs_make_keycap(@"Tab", 106, 9.5)];

    NSView *fSep1 = [[NSView alloc] initWithFrame:NSMakeRect(150, 12, 1, 16)];
    fSep1.wantsLayer = YES;
    fSep1.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.12].CGColor;
    [foot addSubview:fSep1];

    NSButton *sizeHit = [[NSButton alloc] initWithFrame:NSMakeRect(162, 7, 138, 26)];
    sizeHit.bordered = NO;
    sizeHit.title = @"";
    sizeHit.target = self;
    sizeHit.action = @selector(actShowResizePopover:);
    [foot addSubview:sizeHit];

    NSImageView *szIc = [[NSImageView alloc] initWithFrame:NSMakeRect(162, 13, 14, 14)];
    szIc.image = bs_sf_icon(@"viewfinder", 12, NSFontWeightRegular);
    szIc.contentTintColor = [NSColor colorWithWhite:0.58 alpha:1.0];
    [foot addSubview:szIc];

    self.sizeLabel = [NSTextField labelWithString:@"0 × 0 pt"];
    self.sizeLabel.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightRegular];
    self.sizeLabel.textColor = [NSColor colorWithWhite:0.78 alpha:1.0];
    self.sizeLabel.frame = NSMakeRect(182, 12, 120, 16);
    [foot addSubview:self.sizeLabel];

    // Right footer: - Zoom + | [ESC] Copy & Close
    NSView *footRight = [[NSView alloc] initWithFrame:NSMakeRect(W - 266, 0, 254, footH)];
    footRight.autoresizingMask = NSViewMinXMargin;

    NSButton *zOut = [self makeChromeIconBtn:@"minus" tip:@"Zoom Out (⌘-)" action:@selector(actZoomOut:) x:0 y:8 w:24 h:24];
    [footRight addSubview:zOut];

    NSButton *zLblBtn = [[NSButton alloc] initWithFrame:NSMakeRect(24, 8, 46, 24)];
    zLblBtn.bordered = NO;
    zLblBtn.title = @"";
    zLblBtn.target = self;
    zLblBtn.action = @selector(actToggleZoom:);
    [footRight addSubview:zLblBtn];

    self.zoomLabel = [NSTextField labelWithString:@"100%"];
    self.zoomLabel.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium];
    self.zoomLabel.textColor = [NSColor colorWithWhite:0.84 alpha:1.0];
    self.zoomLabel.alignment = NSTextAlignmentCenter;
    self.zoomLabel.frame = NSMakeRect(24, 12, 46, 16);
    [footRight addSubview:self.zoomLabel];

    NSButton *zIn = [self makeChromeIconBtn:@"plus" tip:@"Zoom In (⌘+)" action:@selector(actZoomIn:) x:70 y:8 w:24 h:24];
    [footRight addSubview:zIn];

    NSView *fSep2 = [[NSView alloc] initWithFrame:NSMakeRect(102, 12, 1, 16)];
    fSep2.wantsLayer = YES;
    fSep2.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.12].CGColor;
    [footRight addSubview:fSep2];

    NSButton *escHit = [[NSButton alloc] initWithFrame:NSMakeRect(112, 6, 138, 28)];
    escHit.bordered = NO;
    escHit.title = @"";
    escHit.target = self;
    escHit.action = @selector(actEscCopyClose:);
    [footRight addSubview:escHit];

    [footRight addSubview:bs_make_keycap(@"ESC", 114, 9.5)];

    NSTextField *escTxt = [NSTextField labelWithString:@"Copy & Close"];
    escTxt.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    escTxt.textColor = [NSColor colorWithWhite:0.84 alpha:1.0];
    escTxt.frame = NSMakeRect(156, 12, 92, 16);
    [footRight addSubview:escTxt];

    [foot addSubview:footRight];
    [root addSubview:foot];
    self.footerBarView = foot;

    // 4. Floating Bottom Tool Dock (Astra Concept 3!)
    [self buildFloatingBottomDockInRoot:root footH:footH];

    // 5. Floating Top-Right Contextual Tool Inspector (Astra Concept 3!)
    [self buildFloatingInspectorInRoot:root topH:topH];

    [self selectTool:BSToolArrow];
    [self updateTelemetryLabels];
}

- (void)buildFloatingBottomDockInRoot:(NSView *)root footH:(CGFloat)footH {
    NSArray *dockSpec = @[
        @[@(BSToolSelect),   @"cursorarrow",        @"Select / Move (V)"],
        @[@(BSToolArrow),    @"arrow.up.right",     @"Arrow (A)"],
        @[@(BSToolText),     @"textformat",         @"Text (T)"],
        @[@(BSToolRect),     @"rectangle",          @"Rectangle (R)"],
        @[@(BSToolPen),      @"pencil.tip",         @"Freehand Pen (P)"],
        @[@(BSToolMeasure),  @"ruler",              @"Smart Pixel Measure (D)"],
        @[@(-1),             @"",                   @""],
        @[@(BSToolCrop),     @"crop",               @"Crop (K)"],
        @[@(BSToolBackdrop), @"square.dashed.inset.filled", @"Backdrop / Frame (F)"],
        @[@(-1),             @"",                   @""],
        @[@(-2),             @"ellipsis",           @"More Tools & Quick Actions (⌘K)"],
    ];

    CGFloat btnW = 36.0, btnH = 34.0, padX = 7.0, gap = 3.0;
    CGFloat totalW = padX * 2.0;
    for (NSArray *sp in dockSpec) {
        totalW += ([sp[0] integerValue] == -1) ? 11.0 : (btnW + gap);
    }
    totalW -= gap;

    CGFloat dockH = 46.0;
    CGFloat W = root.bounds.size.width;
    BSFilledCardView *dock = [[BSFilledCardView alloc] initWithFrame:NSMakeRect(floor((W - totalW) * 0.5), footH + 14.0, totalW, dockH)];
    dock.fillColor = [NSColor colorWithSRGBRed:0.155 green:0.155 blue:0.175 alpha:0.98];
    dock.borderColor = [NSColor colorWithWhite:1.0 alpha:0.16];
    dock.cornerRadius = 13.0;
    dock.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMaxYMargin;
    dock.wantsLayer = YES;
    dock.shadow = [[NSShadow alloc] init];
    dock.shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.48];
    dock.shadow.shadowBlurRadius = 18.0;
    dock.shadow.shadowOffset = NSMakeSize(0, -6.0);

    CGFloat x = padX;
    for (NSArray *sp in dockSpec) {
        NSInteger tag = [sp[0] integerValue];
        if (tag == -1) {
            NSView *sep = [[NSView alloc] initWithFrame:NSMakeRect(x + 4.0, 12.0, 1.0, 22.0)];
            sep.wantsLayer = YES;
            sep.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.14].CGColor;
            [dock addSubview:sep];
            x += 11.0;
            continue;
        }
        NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(x, 6.0, btnW, btnH)];
        b.bordered = NO;
        b.buttonType = NSButtonTypeMomentaryChange;
        b.image = bs_sf_icon(sp[1], 15.0, NSFontWeightMedium);
        b.contentTintColor = [NSColor colorWithWhite:0.84 alpha:1.0];
        b.toolTip = sp[2];
        b.wantsLayer = YES;
        b.layer.cornerRadius = 8.0;
        b.target = self;
        if (tag == -2) {
            b.action = @selector(actOpenPalette:);
            self.moreBtn = b;
        } else {
            b.tag = tag;
            b.action = @selector(actToolClicked:);
            self.toolButtons[@(tag)] = b;
        }
        [dock addSubview:b];
        x += btnW + gap;
    }

    [root addSubview:dock];
    self.dockCard = dock;
}

- (void)buildFloatingInspectorInRoot:(NSView *)root topH:(CGFloat)topH {
    CGFloat W = root.bounds.size.width;
    CGFloat H = root.bounds.size.height;
    CGFloat cardW = 220.0, cardH = 160.0;

    BSFilledCardView *card = [[BSFilledCardView alloc] initWithFrame:NSMakeRect(W - cardW - 18.0, H - topH - cardH - 18.0, cardW, cardH)];
    card.fillColor = [NSColor colorWithSRGBRed:0.155 green:0.155 blue:0.175 alpha:0.98];
    card.borderColor = [NSColor colorWithWhite:1.0 alpha:0.16];
    card.cornerRadius = 13.0;
    card.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    card.wantsLayer = YES;
    card.shadow = [[NSShadow alloc] init];
    card.shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.46];
    card.shadow.shadowBlurRadius = 18.0;
    card.shadow.shadowOffset = NSMakeSize(0, -6.0);

    // Header: tool name + ellipsis
    NSTextField *title = [NSTextField labelWithString:@"Arrow"];
    title.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    title.textColor = [NSColor colorWithWhite:0.94 alpha:1.0];
    title.frame = NSMakeRect(16, cardH - 32, 144, 18);
    [card addSubview:title];
    self.inspectorTitleLabel = title;

    NSButton *moreDots = [self makeChromeIconBtn:@"ellipsis" tip:@"All Tools (⌘K)" action:@selector(actOpenPalette:) x:cardW - 36 y:cardH - 34 w:24 h:22];
    [card addSubview:moreDots];

    // 6 circular swatches (exact Astra palette with airy spacing!)
    NSArray<NSString *> *swatches = @[@"#FF564C", @"#FFB648", @"#6BD9A7", @"#78A4FF", @"#FFFFFF", @"#161619"];
    CGFloat sx = 16.0;
    for (NSUInteger i = 0; i < swatches.count; i++) {
        NSButton *sw = [[NSButton alloc] initWithFrame:NSMakeRect(sx, cardH - 68, 22, 22)];
        sw.bordered = NO;
        sw.title = @"";
        sw.identifier = swatches[i];
        sw.wantsLayer = YES;
        sw.layer.cornerRadius = 11.0;
        sw.layer.backgroundColor = bs_color_from_hex(swatches[i], bs_col_accent()).CGColor;
        sw.layer.borderWidth = (i == 0) ? 2.0 : 1.0;
        sw.layer.borderColor = (i == 0) ? [NSColor whiteColor].CGColor : [NSColor colorWithWhite:1.0 alpha:0.20].CGColor;
        sw.target = self;
        sw.action = @selector(actPickSwatch:);
        [card addSubview:sw];
        [self.swatchButtons addObject:sw];
        sx += 33.2;
    }

    // Vermilion width slider + "4 px"
    BSVermilionSlider *slider = [[BSVermilionSlider alloc] initWithFrame:NSMakeRect(14, 56, 146, 22)];
    slider.value = 0.25;
    __weak typeof(self) weakSelf = self;
    slider.onChange = ^(CGFloat val) {
        CGFloat sw = round(1.5 + val * 12.5);
        weakSelf.canvasView.strokeWidth = sw;
        weakSelf.widthValueLabel.stringValue = [NSString stringWithFormat:@"%ld px", (long)llround(sw)];
        [weakSelf.canvasView setNeedsDisplay:YES];
    };
    [card addSubview:slider];
    self.widthSlider = slider;

    NSTextField *pxLbl = [NSTextField labelWithString:@"4 px"];
    pxLbl.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium];
    pxLbl.textColor = [NSColor colorWithWhite:0.78 alpha:1.0];
    pxLbl.alignment = NSTextAlignmentRight;
    pxLbl.frame = NSMakeRect(cardW - 56, 59, 40, 16);
    [card addSubview:pxLbl];
    self.widthValueLabel = pxLbl;

    // Segmented style toggle at bottom
    NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithLabels:@[@"Straight", @"Curved", @"Double"]
                                                                trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                      target:self
                                                                      action:@selector(actStyleSegmentChanged:)];
    seg.frame = NSMakeRect(14, 15, cardW - 28, 28);
    seg.selectedSegment = 1;
    [card addSubview:seg];
    self.styleSegment = seg;

    [root addSubview:card];
    self.inspectorCard = card;
}

- (void)refreshInspectorForTool:(BSTool)tool {
    BOOL show = (tool != BSToolSelect && tool != BSToolCrop);
    self.inspectorCard.hidden = !show;
    if (!show) return;
    self.inspectorTitleLabel.stringValue = bs_tool_display_name(tool);

    if (tool == BSToolArrow) {
        self.styleSegment.segmentCount = 3;
        [self.styleSegment setLabel:@"Straight" forSegment:0];
        [self.styleSegment setLabel:@"Curved" forSegment:1];
        [self.styleSegment setLabel:@"Double" forSegment:2];
        self.styleSegment.selectedSegment = self.canvasView.arrowSubStyle;
        self.styleSegment.hidden = NO;
    } else if (tool == BSToolText) {
        self.styleSegment.segmentCount = 2;
        [self.styleSegment setLabel:@"Badge" forSegment:0];
        [self.styleSegment setLabel:@"Plain" forSegment:1];
        self.styleSegment.selectedSegment = self.canvasView.textFilledBadge ? 0 : 1;
        self.styleSegment.hidden = NO;
    } else if (tool == BSToolBlur) {
        self.styleSegment.segmentCount = 3;
        [self.styleSegment setLabel:@"Blur" forSegment:0];
        [self.styleSegment setLabel:@"Pix" forSegment:1];
        [self.styleSegment setLabel:@"Erase" forSegment:2];
        self.styleSegment.selectedSegment = self.canvasView.blurSubStyle;
        self.styleSegment.hidden = NO;
    } else if (tool == BSToolBackdrop) {
        self.styleSegment.segmentCount = 3;
        [self.styleSegment setLabel:@"Wall" forSegment:0];
        [self.styleSegment setLabel:@"Grad" forSegment:1];
        [self.styleSegment setLabel:@"Off" forSegment:2];
        self.styleSegment.selectedSegment = (self.canvasView.backdropMode == 1) ? 0 : (self.canvasView.backdropMode == 2 ? 1 : 2);
        self.styleSegment.hidden = NO;
    } else {
        self.styleSegment.hidden = YES;
    }
}

- (void)selectTool:(BSTool)tool {
    [self.canvasView commitInlineText];
    self.canvasView.activeTool = tool;
    if (tool == BSToolBackdrop && self.canvasView.backdropMode == 0) {
        self.canvasView.backdropMode = 1;
    }
    if (tool == BSToolHighlighter) {
        self.canvasView.activeColor = [NSColor colorWithSRGBRed:1.0 green:0.847 blue:0.239 alpha:1.0]; // #FFD83D marker yellow
    }
    if (tool != BSToolMeasure) self.canvasView.hasHoverMeasure = NO;

    for (NSNumber *k in self.toolButtons) {
        NSButton *b = self.toolButtons[k];
        BOOL active = (k.integerValue == tool);
        if (active) {
            b.layer.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:0.35 blue:0.28 alpha:0.20].CGColor;
            b.layer.borderWidth = 1.0;
            b.layer.borderColor = [NSColor colorWithSRGBRed:1.0 green:0.41 blue:0.34 alpha:0.38].CGColor;
            b.contentTintColor = [NSColor colorWithSRGBRed:1.0 green:0.45 blue:0.40 alpha:1.0];
        } else {
            b.layer.backgroundColor = [NSColor clearColor].CGColor;
            b.layer.borderWidth = 0.0;
            b.contentTintColor = [NSColor colorWithWhite:0.84 alpha:1.0];
        }
    }
    [self refreshInspectorForTool:tool];
    [self updateTelemetryLabels];
    [self.canvasView setNeedsDisplay:YES];
}

- (void)openQuickPalette {
    if (!gQuickPalette) gQuickPalette = [[BSQuickPaletteController alloc] init];
    [gQuickPalette openForEditor:self relativeToWindow:self.window];
}

- (void)updateHoveredColor:(NSColor *)color hex:(NSString *)hex {
    self.currentHoveredHex = hex;
    self.liveColorDot.layer.backgroundColor = color.CGColor;
    self.liveHexLabel.stringValue = hex;
}

- (void)updateTelemetryLabels {
    CGSize eff = [self.canvasView effectiveCanvasPtSize];
    self.sizeLabel.stringValue = [NSString stringWithFormat:@"%ld × %ld pt",
                                  (long)llround(eff.width), (long)llround(eff.height)];
    self.zoomLabel.stringValue = [NSString stringWithFormat:@"%ld%%",
                                  (long)llround(self.canvasView.zoom * 100.0)];
}

- (void)windowDidResize:(NSNotification *)notification { [self.canvasView setNeedsDisplay:YES]; }
- (void)windowWillClose:(NSNotification *)notification { [gOpenEditors removeObject:self]; }

// ============================================================================
// Actions
// ============================================================================

- (void)actToolClicked:(NSButton *)sender { [self selectTool:(BSTool)sender.tag]; }
- (void)actOpenPalette:(id)sender         { [self openQuickPalette]; }
- (void)actCopy:(id)sender                { [self copyRenderedToClipboardAndClose:NO]; }
- (void)actSave:(id)sender                { [self saveRenderedImage]; }
- (void)actPin:(id)sender                 { [self pinRenderedImage]; }
- (void)actUndo:(id)sender                { [self.canvasView performUndo]; }
- (void)actRedo:(id)sender                { [self.canvasView performRedo]; }
- (void)actEscCopyClose:(id)sender        { [self handleEscapeKey]; }

- (void)actZoomIn:(id)sender {
    self.canvasView.zoom = fmin(6.0, self.canvasView.zoom * 1.25);
    [self updateTelemetryLabels]; [self.canvasView setNeedsDisplay:YES];
}
- (void)actZoomOut:(id)sender {
    self.canvasView.zoom = fmax(0.15, self.canvasView.zoom / 1.25);
    [self updateTelemetryLabels]; [self.canvasView setNeedsDisplay:YES];
}
- (void)actToggleZoom:(id)sender {
    if (fabs(self.canvasView.zoom - 1.0) < 0.03) {
        CGSize eff = [self.canvasView effectiveCanvasPtSize];
        self.canvasView.zoom = bs_core_compute_fit_zoom(eff.width, eff.height,
                                                        self.canvasView.bounds.size.width - 40,
                                                        self.canvasView.bounds.size.height - 80);
    } else {
        self.canvasView.zoom = 1.0;
    }
    [self updateTelemetryLabels]; [self.canvasView setNeedsDisplay:YES];
}

- (void)actPickSwatch:(NSButton *)sender {
    NSColor *c = bs_color_from_hex(sender.identifier, bs_col_accent());
    self.canvasView.activeColor = c;
    for (NSButton *b in self.swatchButtons) {
        BOOL sel = (b == sender);
        b.layer.borderWidth = sel ? 2.0 : 1.0;
        b.layer.borderColor = sel ? [NSColor whiteColor].CGColor : [NSColor colorWithWhite:1.0 alpha:0.20].CGColor;
    }
    [self.canvasView setNeedsDisplay:YES];
}

- (void)actStyleSegmentChanged:(NSSegmentedControl *)sender {
    BSTool t = self.canvasView.activeTool;
    if (t == BSToolArrow) self.canvasView.arrowSubStyle = sender.selectedSegment;
    else if (t == BSToolText) self.canvasView.textFilledBadge = (sender.selectedSegment == 0);
    else if (t == BSToolBlur) self.canvasView.blurSubStyle = sender.selectedSegment;
    else if (t == BSToolBackdrop) {
        self.canvasView.backdropMode = (sender.selectedSegment == 0) ? 1 : (sender.selectedSegment == 1 ? 2 : 0);
        [self updateTelemetryLabels];
    }
    [self.canvasView setNeedsDisplay:YES];
}

- (void)actShowResizePopover:(NSButton *)sender {
    NSViewController *vc = [[NSViewController alloc] init];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 224, 126)];
    vc.view = v;
    CGSize sz = self.canvasView.baseImage.size;
    NSTextField *hdr = [NSTextField labelWithString:@"Resize Image (pt)"];
    hdr.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightSemibold];
    hdr.frame = NSMakeRect(14, 96, 190, 18);
    [v addSubview:hdr];

    NSTextField *wField = [[NSTextField alloc] initWithFrame:NSMakeRect(14, 62, 86, 24)];
    wField.stringValue = [NSString stringWithFormat:@"%ld", (long)llround(sz.width)];
    wField.tag = 101;
    [v addSubview:wField];

    NSTextField *xLbl = [NSTextField labelWithString:@"×"];
    xLbl.alignment = NSTextAlignmentCenter;
    xLbl.frame = NSMakeRect(102, 65, 16, 18);
    [v addSubview:xLbl];

    NSTextField *hField = [[NSTextField alloc] initWithFrame:NSMakeRect(120, 62, 86, 24)];
    hField.stringValue = [NSString stringWithFormat:@"%ld", (long)llround(sz.height)];
    hField.tag = 102;
    [v addSubview:hField];

    NSButton *halfBtn = [NSButton buttonWithTitle:@"50%" target:self action:@selector(actResizeHalf:)];
    halfBtn.bezelStyle = NSBezelStyleRounded;
    halfBtn.frame = NSMakeRect(14, 16, 62, 28);
    [v addSubview:halfBtn];

    NSButton *applyBtn = [NSButton buttonWithTitle:@"Apply" target:self action:@selector(actResizeApply:)];
    applyBtn.bezelStyle = NSBezelStyleRounded;
    applyBtn.keyEquivalent = @"\r";
    applyBtn.frame = NSMakeRect(132, 16, 76, 28);
    [v addSubview:applyBtn];

    NSPopover *pop = [[NSPopover alloc] init];
    pop.contentViewController = vc;
    pop.behavior = NSPopoverBehaviorTransient;
    pop.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.resizePopover = pop;
    [pop showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMaxY];
}

- (void)resizeBaseImageTo:(CGSize)newSize {
    if (newSize.width < 16 || newSize.height < 16) return;
    NSImage *rendered = [self.canvasView renderFinalImage];
    NSInteger pxW = MAX(1, (NSInteger)llround(newSize.width * self.canvasView.backingScale));
    NSInteger pxH = MAX(1, (NSInteger)llround(newSize.height * self.canvasView.backingScale));
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:pxW pixelsHigh:pxH bitsPerSample:8
                 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:pxW * 4 bitsPerPixel:32];
    rep.size = newSize;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [NSGraphicsContext setCurrentContext:ctx];
    [rendered drawInRect:NSMakeRect(0, 0, newSize.width, newSize.height) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    NSImage *out = [[NSImage alloc] initWithSize:newSize];
    [out addRepresentation:rep];
    [self.canvasView.annotations removeAllObjects];
    self.canvasView.backdropMode = 0;
    [self.canvasView setBaseImageAndRefreshRGBA:out];
    [self updateTelemetryLabels];
    [self.canvasView setNeedsDisplay:YES];
}

- (void)actResizeHalf:(id)sender {
    CGSize sz = self.canvasView.baseImage.size;
    [self.resizePopover close];
    [self resizeBaseImageTo:NSMakeSize(round(sz.width * 0.5), round(sz.height * 0.5))];
}

- (void)actResizeApply:(id)sender {
    NSView *v = self.resizePopover.contentViewController.view;
    CGFloat w = [[v viewWithTag:101] doubleValue];
    CGFloat h = [[v viewWithTag:102] doubleValue];
    [self.resizePopover close];
    if (w >= 16 && h >= 16) [self resizeBaseImageTo:NSMakeSize(round(w), round(h))];
}

- (void)copyRenderedToClipboardAndClose:(BOOL)closeAfter {
    NSImage *finalImg = [self.canvasView renderFinalImage];
    BOOL ok = bs_app_copy_image_to_clipboard(finalImg, self.canvasView.backingScale);
    if (closeAfter) {
        [self.window close];
        if (ok) bs_app_show_menubar_pill(@"Copied", @"checkmark.circle.fill");
    } else if (ok) {
        bs_app_show_menubar_pill(@"Copied", @"checkmark.circle.fill");
    }
}

- (void)saveRenderedImage {
    NSImage *finalImg = [self.canvasView renderFinalImage];
    NSString *saved = bs_app_save_image_to_disk(finalImg, self.canvasView.backingScale, nil);
    if (saved) bs_app_show_menubar_pill(@"Saved", @"arrow.down.circle.fill");
    else bs_app_show_menubar_pill(@"Save Failed", nil);
}

- (void)pinRenderedImage {
    NSImage *finalImg = [self.canvasView renderFinalImage];
    bs_editor_pin_image(finalImg, self.canvasView.backingScale);
    [self.window close];
}

- (void)cancelOperation:(id)sender { [self handleEscapeKey]; }

- (void)handleEscapeKey {
    int32_t outcome = bs_core_decide_escape(
        self.canvasView.inlineTextField != nil ? 1 : 0,
        (self.canvasView.activeTool == BSToolCrop && self.canvasView.hasCropRect) ? 1 : 0,
        [BSAppSettings shared].escCopiesClipboard ? 1 : 0
    );
    if (outcome == 0) {
        if (self.canvasView.inlineTextField) [self.canvasView commitInlineText];
        else [self.canvasView cancelCrop];
        return;
    }
    if (outcome == 1) [self copyRenderedToClipboardAndClose:YES];
    else [self.window close];
}

@end

// ============================================================================
// Floating Pinned Screenshot Window (⌘P)
// ============================================================================

@interface BSPinnedWindow : NSPanel
@property (nonatomic, strong) NSImage *pinnedImage;
@property (nonatomic, assign) CGFloat pinnedScale;
@end

@implementation BSPinnedWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)cancelOperation:(id)sender {
    if ([BSAppSettings shared].escCopiesClipboard && self.pinnedImage) {
        bs_app_copy_image_to_clipboard(self.pinnedImage, self.pinnedScale);
    }
    [self close];
    [gPinnedWindows removeObject:self];
}
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == kVK_Escape) { [self cancelOperation:nil]; return; }
    if ((event.modifierFlags & NSEventModifierFlagCommand) &&
        [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"c"]) {
        if (self.pinnedImage) {
            bs_app_copy_image_to_clipboard(self.pinnedImage, self.pinnedScale);
            bs_app_show_toast(@"Pinned Image Copied", @"Ready to paste");
        }
    }
}
- (void)scrollWheel:(NSEvent *)event {
    self.alphaValue = fmax(0.2, fmin(1.0, self.alphaValue + event.scrollingDeltaY * 0.01));
}
@end

void bs_editor_pin_image(NSImage *image, CGFloat backingScale) {
    if (!image) return;
    if (!gPinnedWindows) gPinnedWindows = [NSMutableArray array];
    NSScreen *scr = [NSScreen mainScreen];
    NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1440, 900);
    CGFloat scDown = fmin(1.0, fmin((vf.size.width * 0.5) / fmax(1, image.size.width),
                                    (vf.size.height * 0.5) / fmax(1, image.size.height)));
    CGSize sz = NSMakeSize(fmax(120, round(image.size.width * scDown)), fmax(80, round(image.size.height * scDown)));
    BSPinnedWindow *win = [[BSPinnedWindow alloc]
        initWithContentRect:NSMakeRect(NSMidX(vf) - sz.width * 0.5, NSMidY(vf) - sz.height * 0.5, sz.width, sz.height)
                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered defer:NO];
    win.pinnedImage = image; win.pinnedScale = backingScale;
    win.level = NSFloatingWindowLevel; win.movableByWindowBackground = YES;
    win.opaque = NO; win.backgroundColor = [NSColor clearColor]; win.hasShadow = YES;
    win.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces;

    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, sz.width, sz.height)];
    iv.image = image; iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    iv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    iv.wantsLayer = YES; iv.layer.cornerRadius = 10.0; iv.layer.masksToBounds = YES;
    iv.layer.borderWidth = 1.0; iv.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
    win.contentView = iv;
    [gPinnedWindows addObject:win];
    [win makeKeyAndOrderFront:nil];
}

// ============================================================================
// Floating Preview Thumbnail (Dark Carbon Card)
// ============================================================================

@interface BSThumbnailHandler : NSObject
@property (nonatomic, strong) NSImage *image;
@property (nonatomic, assign) CGFloat scale;
@end
static BSThumbnailHandler *gThumbHandler = nil;

@implementation BSThumbnailHandler
- (void)openInEditor:(id)sender {
    NSImage *img = self.image; CGFloat sc = self.scale;
    [gThumbnailTimer invalidate]; gThumbnailTimer = nil;
    [gThumbnailPanel orderOut:nil]; gThumbnailPanel = nil; gThumbHandler = nil;
    if (img) bs_editor_open_image(img, sc);
}
- (void)copyAndDismiss:(id)sender {
    if (self.image) bs_app_copy_image_to_clipboard(self.image, self.scale);
    [gThumbnailTimer invalidate]; gThumbnailTimer = nil;
    [gThumbnailPanel orderOut:nil]; gThumbnailPanel = nil; gThumbHandler = nil;
    bs_app_show_toast(@"Copied to Clipboard", @"");
}
- (void)closeOnly:(id)sender {
    [gThumbnailTimer invalidate]; gThumbnailTimer = nil;
    [gThumbnailPanel orderOut:nil]; gThumbnailPanel = nil; gThumbHandler = nil;
}
@end

void bs_editor_show_thumbnail(NSImage *image, CGFloat backingScale) {
    if (!image) return;
    [gThumbnailTimer invalidate]; gThumbnailTimer = nil;
    [gThumbnailPanel orderOut:nil]; gThumbnailPanel = nil;
    BSThumbnailHandler *h = [[BSThumbnailHandler alloc] init];
    h.image = image; h.scale = backingScale; gThumbHandler = h;

    NSScreen *scr = [NSScreen mainScreen];
    NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1440, 900);
    CGFloat w = 248.0, ht = 172.0;
    NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(NSMaxX(vf) - w - 20, NSMinY(vf) + 20, w, ht)
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered defer:NO];
    p.level = NSFloatingWindowLevel; p.opaque = NO; p.backgroundColor = [NSColor clearColor]; p.hasShadow = YES;
    p.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

    NSView *card = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, w, ht)];
    card.wantsLayer = YES;
    card.layer.backgroundColor = bs_col_float().CGColor;
    card.layer.cornerRadius = 12.0; card.layer.masksToBounds = YES;
    card.layer.borderWidth = 1.0; card.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.16].CGColor;
    p.contentView = card;

    NSButton *thumbBtn = [[NSButton alloc] initWithFrame:NSMakeRect(8, 38, w - 16, ht - 46)];
    thumbBtn.bordered = NO; thumbBtn.image = image; thumbBtn.imageScaling = NSImageScaleProportionallyUpOrDown;
    thumbBtn.target = h; thumbBtn.action = @selector(openInEditor:);
    [card addSubview:thumbBtn];

    NSButton *editBtn = [NSButton buttonWithTitle:@"Edit" target:h action:@selector(openInEditor:)];
    editBtn.bezelStyle = NSBezelStyleRounded; editBtn.controlSize = NSControlSizeSmall;
    editBtn.frame = NSMakeRect(10, 8, 62, 24);
    [card addSubview:editBtn];

    NSButton *copyBtn = [NSButton buttonWithTitle:@"Copy" target:h action:@selector(copyAndDismiss:)];
    copyBtn.bezelStyle = NSBezelStyleRounded; copyBtn.controlSize = NSControlSizeSmall;
    copyBtn.frame = NSMakeRect(78, 8, 64, 24);
    [card addSubview:copyBtn];

    NSButton *closeBtn = [[NSButton alloc] initWithFrame:NSMakeRect(w - 30, 9, 22, 22)];
    closeBtn.bordered = NO; closeBtn.image = bs_sf_icon(@"xmark.circle.fill", 14, NSFontWeightRegular);
    closeBtn.contentTintColor = [NSColor colorWithWhite:0.65 alpha:1.0];
    closeBtn.target = h; closeBtn.action = @selector(closeOnly:);
    [card addSubview:closeBtn];

    gThumbnailPanel = p;
    [p orderFrontRegardless];

    NSString *hide = [BSAppSettings shared].hideThumbnail;
    NSTimeInterval delay = [hide isEqualToString:@"3s"] ? 3.0 : ([hide isEqualToString:@"5s"] ? 5.0 : ([hide isEqualToString:@"10s"] ? 10.0 : 0.0));
    if (delay > 0) {
        gThumbnailTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer * _Nonnull t) {
            [gThumbHandler closeOnly:nil];
        }];
    }
}

// ============================================================================
// Public Editor & Palette Entry Points
// ============================================================================

void bs_editor_open_image(NSImage *image, CGFloat backingScale) {
    if (!image) return;
    if (!gOpenEditors) gOpenEditors = [NSMutableArray array];
    BSEditorWindowController *ctrl = [[BSEditorWindowController alloc] initWithImage:image scale:backingScale];
    [gOpenEditors addObject:ctrl];
    [NSApp activateIgnoringOtherApps:YES];
    [ctrl showWindow:nil];
    [ctrl.window makeKeyAndOrderFront:nil];
    [ctrl.window makeFirstResponder:ctrl.canvasView];
}

void bs_editor_show_or_focus_last(void) {
    if (gOpenEditors.count > 0) {
        [NSApp activateIgnoringOtherApps:YES];
        [gOpenEditors.lastObject.window makeKeyAndOrderFront:nil];
    } else {
        bs_editor_open_from_clipboard();
    }
}

void bs_editor_open_from_clipboard(void) {
    NSImage *img = [[NSImage alloc] initWithPasteboard:[NSPasteboard generalPasteboard]];
    if (img && img.size.width > 0 && img.size.height > 0) {
        CGFloat sc = [NSScreen mainScreen] ? [NSScreen mainScreen].backingScaleFactor : 2.0;
        bs_editor_open_image(img, sc);
    } else {
        bs_app_show_toast(@"No Image on Clipboard", @"Take a screenshot or copy an image first");
    }
}

void bs_editor_open_quick_palette_global(void) {
    if (!gQuickPalette) gQuickPalette = [[BSQuickPaletteController alloc] init];
    BSEditorWindowController *ed = gOpenEditors.count > 0 ? gOpenEditors.lastObject : nil;
    [gQuickPalette openForEditor:ed relativeToWindow:ed ? ed.window : nil];
}

NSWindow *bs_editor_last_window(void) {
    return gOpenEditors.count > 0 ? gOpenEditors.lastObject.window : nil;
}

NSWindow *bs_editor_palette_window(void) {
    return (gQuickPalette && gQuickPalette.window.isVisible) ? gQuickPalette.window : nil;
}

NSImage *bs_editor_render_headless_annotations(NSImage *image, CGFloat scale, NSDictionary *req) {
    if (!image) return nil;
    CGFloat sc = fmax(1.0, scale);
    BSCanvasView *cv = [[BSCanvasView alloc] initWithImage:image scale:sc];
    CGSize sz = image.size;

    // Optional crop first (top-left origin -> AppKit bottom-left origin)
    if ([req[@"has_crop"] boolValue]) {
        CGFloat cx = [req[@"cx"] doubleValue];
        CGFloat cy = [req[@"cy"] doubleValue];
        CGFloat cw = [req[@"cw"] doubleValue];
        CGFloat ch = [req[@"ch"] doubleValue];
        NSRect appCrop = NSMakeRect(cx, sz.height - (cy + ch), cw, ch);
        NSRect clamped = NSIntersectionRect(appCrop, NSMakeRect(0, 0, sz.width, sz.height));
        if (clamped.size.width >= 4 && clamped.size.height >= 4) {
            NSInteger pxW = MAX(1, (NSInteger)llround(clamped.size.width * sc));
            NSInteger pxH = MAX(1, (NSInteger)llround(clamped.size.height * sc));
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
                initWithBitmapDataPlanes:NULL pixelsWide:pxW pixelsHigh:pxH bitsPerSample:8
                         samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                          colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:pxW * 4 bitsPerPixel:32];
            rep.size = clamped.size;
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
            [image drawInRect:NSMakeRect(0, 0, clamped.size.width, clamped.size.height)
                     fromRect:clamped operation:NSCompositingOperationCopy fraction:1.0];
            [NSGraphicsContext restoreGraphicsState];
            NSImage *cropped = [[NSImage alloc] initWithSize:clamped.size];
            [cropped addRepresentation:rep];
            [cv setBaseImageAndRefreshRGBA:cropped];
            sz = cropped.size;
        }
    }

    // Merge --ops JSON array if supplied
    NSMutableArray<NSDictionary *> *allOps = [NSMutableArray array];
    NSArray *cliOps = req[@"ops"];
    if ([cliOps isKindOfClass:[NSArray class]]) [allOps addObjectsFromArray:cliOps];
    NSString *opsJson = req[@"ops_json"];
    if (opsJson.length > 0) {
        NSArray *parsed = [NSJSONSerialization JSONObjectWithData:[opsJson dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if ([parsed isKindOfClass:[NSArray class]]) [allOps addObjectsFromArray:parsed];
    }

    NSInteger nextCnt = 1;
    for (NSDictionary *op in allOps) {
        if (![op isKindOfClass:[NSDictionary class]]) continue;
        NSString *kind = [op[@"kind"] lowercaseString] ?: @"";
        CGFloat x = [op[@"x"] doubleValue];
        CGFloat y = [op[@"y"] doubleValue];
        CGFloat x2 = [op[@"x2"] doubleValue];
        CGFloat y2 = [op[@"y2"] doubleValue];
        CGFloat w = [op[@"w"] doubleValue];
        CGFloat h = [op[@"h"] doubleValue];
        CGFloat stroke = op[@"stroke"] ? [op[@"stroke"] doubleValue] : 4.0;
        if (stroke <= 0) stroke = 4.0;
        NSString *style = [op[@"style"] lowercaseString] ?: @"";
        NSString *hexCol = op[@"color"];
        NSColor *defaultCol = [kind isEqualToString:@"highlight"]
            ? [NSColor colorWithSRGBRed:1.0 green:0.847 blue:0.239 alpha:1.0]
            : bs_col_accent();
        NSColor *col = (hexCol.length > 0) ? bs_color_from_hex(hexCol, defaultCol) : defaultCol;

        BSAnnotation *ann = [[BSAnnotation alloc] init];
        ann.color = col;
        ann.strokeWidth = stroke;

        if ([kind isEqualToString:@"highlight"]) {
            ann.kind = BSToolHighlighter;
            ann.startPt = NSMakePoint(x, sz.height - (y + h));
            ann.endPt = NSMakePoint(x + w, sz.height - y);
        } else if ([kind isEqualToString:@"arrow"]) {
            ann.kind = BSToolArrow;
            ann.startPt = NSMakePoint(x, sz.height - y);
            ann.endPt = NSMakePoint(x2, sz.height - y2);
            ann.subStyle = [style isEqualToString:@"straight"] ? 0 : ([style isEqualToString:@"double"] ? 2 : 1);
        } else if ([kind isEqualToString:@"line"]) {
            ann.kind = BSToolLine;
            ann.startPt = NSMakePoint(x, sz.height - y);
            ann.endPt = NSMakePoint(x2, sz.height - y2);
        } else if ([kind isEqualToString:@"rect"]) {
            ann.kind = BSToolRect;
            ann.startPt = NSMakePoint(x, sz.height - (y + h));
            ann.endPt = NSMakePoint(x + w, sz.height - y);
            ann.styleAlt = [style isEqualToString:@"filled"];
        } else if ([kind isEqualToString:@"oval"]) {
            ann.kind = BSToolOval;
            ann.startPt = NSMakePoint(x, sz.height - (y + h));
            ann.endPt = NSMakePoint(x + w, sz.height - y);
            ann.styleAlt = [style isEqualToString:@"filled"];
        } else if ([kind isEqualToString:@"text"]) {
            ann.kind = BSToolText;
            ann.startPt = NSMakePoint(x, sz.height - y);
            ann.text = op[@"text"] ?: @"";
            ann.styleAlt = ![style isEqualToString:@"plain"];
        } else if ([kind isEqualToString:@"counter"]) {
            ann.kind = BSToolCounter;
            ann.startPt = NSMakePoint(x, sz.height - y);
            NSInteger n = [op[@"counter"] integerValue];
            ann.counterValue = (n > 0) ? n : nextCnt++;
        } else if ([kind isEqualToString:@"blur"] || [kind isEqualToString:@"pixelate"] || [kind isEqualToString:@"erase"]) {
            ann.kind = BSToolBlur;
            ann.startPt = NSMakePoint(x, sz.height - (y + h));
            ann.endPt = NSMakePoint(x + w, sz.height - y);
            ann.subStyle = [kind isEqualToString:@"pixelate"] ? 1 : ([kind isEqualToString:@"erase"] ? 2 : 0);
        } else if ([kind isEqualToString:@"spotlight"]) {
            ann.kind = BSToolSpotlight;
            ann.startPt = NSMakePoint(x, sz.height - (y + h));
            ann.endPt = NSMakePoint(x + w, sz.height - y);
        } else if ([kind isEqualToString:@"magnifier"]) {
            ann.kind = BSToolMagnifier;
            CGFloat r = fmax(24.0, w * 0.5);
            CGFloat ay = sz.height - y;
            ann.startPt = NSMakePoint(x - r, ay - r);
            ann.endPt = NSMakePoint(x + r, ay + r);
        } else if ([kind isEqualToString:@"measure"]) {
            [cv updateSmartMeasureAtImagePoint:NSMakePoint(x, sz.height - y)];
            if (!cv.hasHoverMeasure) continue;
            ann.kind = BSToolMeasure;
            ann.measureHRect = cv.hoverMeasureH;
            ann.measureVRect = cv.hoverMeasureV;
        } else {
            continue;
        }
        [cv.annotations addObject:ann];
    }

    // Optional backdrop framing
    NSString *bd = [req[@"backdrop"] lowercaseString] ?: @"";
    if ([bd isEqualToString:@"wallpaper"]) cv.backdropMode = 1;
    else if ([bd isEqualToString:@"gradient"]) cv.backdropMode = 2;
    else if ([bd isEqualToString:@"solid"]) cv.backdropMode = 3;

    NSImage *rendered = [cv renderFinalImage];

    // Optional resize at the end
    if ([req[@"has_resize"] boolValue]) {
        CGFloat rw = [req[@"resize_w"] doubleValue];
        CGFloat rh = [req[@"resize_h"] doubleValue];
        if (rw >= 16 && rh >= 16) {
            NSInteger pxW = MAX(1, (NSInteger)llround(rw * sc));
            NSInteger pxH = MAX(1, (NSInteger)llround(rh * sc));
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
                initWithBitmapDataPlanes:NULL pixelsWide:pxW pixelsHigh:pxH bitsPerSample:8
                         samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                          colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:pxW * 4 bitsPerPixel:32];
            rep.size = NSMakeSize(rw, rh);
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            ctx.imageInterpolation = NSImageInterpolationHigh;
            [NSGraphicsContext setCurrentContext:ctx];
            [rendered drawInRect:NSMakeRect(0, 0, rw, rh) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
            [NSGraphicsContext restoreGraphicsState];
            NSImage *resized = [[NSImage alloc] initWithSize:NSMakeSize(rw, rh)];
            [resized addRepresentation:rep];
            rendered = resized;
        }
    }
    return rendered;
}

void bs_editor_demo_open_more_menu(void) {
    if (gOpenEditors.count == 0) return;
    [gOpenEditors.lastObject openQuickPalette];
}

void bs_editor_demo_show_annotations(void) {
    if (gOpenEditors.count == 0) return;
    if (gQuickPalette) [gQuickPalette.window orderOut:nil];
    BSEditorWindowController *ctrl = gOpenEditors.lastObject;
    [ctrl selectTool:BSToolArrow];

    BSCanvasView *cv = ctrl.canvasView;
    [cv.annotations removeAllObjects];
    CGSize sz = cv.baseImage.size;

    // 1. Vermilion pill text callout
    BSAnnotation *txt = [[BSAnnotation alloc] init];
    txt.kind = BSToolText;
    txt.startPt = NSMakePoint(sz.width * 0.56, sz.height * 0.62);
    txt.color = bs_col_accent();
    txt.strokeWidth = 4.0;
    txt.styleAlt = YES;
    txt.text = @"Esc → Copy & Close";
    [cv.annotations addObject:txt];

    // 2. Curved vermilion arrow pointing cleanly at the Wallpaper card
    BSAnnotation *arr = [[BSAnnotation alloc] init];
    arr.kind = BSToolArrow;
    arr.subStyle = 1;
    arr.startPt = NSMakePoint(sz.width * 0.54, sz.height * 0.63);
    arr.endPt = NSMakePoint(sz.width * 0.35, sz.height * 0.72);
    arr.color = bs_col_accent();
    arr.strokeWidth = 4.0;
    [cv.annotations addObject:arr];

    // 3. Step counter badge
    BSAnnotation *cnt = [[BSAnnotation alloc] init];
    cnt.kind = BSToolCounter;
    cnt.startPt = NSMakePoint(sz.width * 0.23, sz.height * 0.74);
    cnt.color = bs_col_accent();
    cnt.strokeWidth = 3.5;
    cnt.counterValue = 1;
    [cv.annotations addObject:cnt];

    // 4. Smart pixel measurement bar (Blood core!)
    [cv updateSmartMeasureAtImagePoint:NSMakePoint(sz.width * 0.42, sz.height * 0.26)];
    if (cv.hasHoverMeasure) {
        BSAnnotation *meas = [[BSAnnotation alloc] init];
        meas.kind = BSToolMeasure;
        meas.color = bs_col_accent();
        meas.measureHRect = cv.hoverMeasureH;
        meas.measureVRect = cv.hoverMeasureV;
        [cv.annotations addObject:meas];
    }

    [cv setNeedsDisplay:YES];
}
