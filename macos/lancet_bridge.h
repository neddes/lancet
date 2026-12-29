#ifndef LANCET_BRIDGE_H
#define LANCET_BRIDGE_H

#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <ImageIO/ImageIO.h>
#include <stdint.h>
#include <stddef.h>

// ===== Blood Core @export C ABI =====

typedef struct {
    int32_t left;
    int32_t right;
    int32_t top;
    int32_t bottom;
    int32_t width;
    int32_t height;
} BSMeasureResult;

extern uint64_t bs_core_load_settings_json(uint8_t *out, size_t out_len);
extern int32_t bs_core_save_settings_json(const uint8_t *in_ptr, size_t in_len);
extern uint64_t bs_core_default_settings_json(uint8_t *out, size_t out_len);
extern BSMeasureResult bs_core_measure_at(const uint8_t *pixels, size_t pixels_len,
                                          uint32_t width, uint32_t height,
                                          uint32_t x, uint32_t y, uint32_t threshold);
extern int32_t bs_core_should_use_jpeg(const uint8_t *pixels, size_t pixels_len,
                                       uint32_t width, uint32_t height);
extern uint32_t bs_core_find_scroll_overlap(const uint8_t *prev, size_t prev_len,
                                            const uint8_t *curr, size_t curr_len,
                                            uint32_t width, uint32_t prev_h, uint32_t curr_h);
extern void bs_core_pixelate_region(uint8_t *pixels, size_t pixels_len,
                                    uint32_t width, uint32_t height,
                                    uint32_t rx, uint32_t ry, uint32_t rw, uint32_t rh,
                                    uint32_t block);
extern uint64_t bs_core_format_hex(uint8_t r, uint8_t g, uint8_t b, uint8_t *out, size_t out_len);
extern int32_t bs_core_decide_escape(int32_t is_editing_text, int32_t is_cropping, int32_t esc_copies);
extern double bs_core_compute_fit_zoom(double img_w, double img_h, double view_w, double view_h);

// Pure Blood Fast PNG Encoder (src/png.blood)
extern uint64_t bs_core_encode_png_to_file(const uint8_t *pixels, size_t pixels_len,
                                           uint32_t width, uint32_t height,
                                           uint32_t scale, uint8_t level,
                                           const uint8_t *path_ptr, size_t path_len);
extern uint64_t bs_core_encode_png_buf(const uint8_t *pixels, size_t pixels_len,
                                       uint32_t width, uint32_t height,
                                       uint32_t scale, uint8_t level,
                                       uint8_t *out, size_t out_len);

// Pure Blood Wallpaper Cache & Rounded Window Compositor (src/wallpaper.blood)
extern uint64_t bs_core_wp_cache_init(void);
extern int32_t bs_core_wp_cache_matches(uint64_t handle, const uint8_t *path_ptr, size_t path_len);
extern int32_t bs_core_wp_cache_set(uint64_t handle, const uint8_t *path_ptr, size_t path_len,
                                    uint32_t width, uint32_t height,
                                    const uint8_t *rgba, size_t rgba_len);
extern int32_t bs_core_wp_compose(uint64_t handle,
                                  int32_t use_solid, uint8_t solid_r, uint8_t solid_g, uint8_t solid_b,
                                  const uint8_t *win_rgba, size_t win_len,
                                  uint32_t win_w, uint32_t win_h,
                                  uint32_t pad_x, uint32_t pad_y, uint32_t radius,
                                  uint8_t *out_rgba, size_t out_len);

// Pure Blood Unix Domain Socket Daemon IPC (src/ipc.blood)
extern int32_t bs_core_ipc_serve(void);
extern void bs_core_ipc_cleanup(void);

// Blood -> macOS entry & daemon IPC
int32_t bs_mac_run_app(void);
int32_t bs_mac_run_cli(const uint8_t *req_json_ptr, size_t req_json_len);
int32_t bs_mac_handle_daemon_cli(const uint8_t *req_json_ptr, size_t req_json_len,
                                 uint8_t *out_ptr, size_t out_cap, uint64_t *out_len);

// ===== Shared ObjC Settings & App Types =====

typedef NS_ENUM(NSInteger, BSHotkeyAction) {
    BSHotkeyFullscreen = 1,
    BSHotkeyArea = 2,
    BSHotkeyRepeatArea = 3,
    BSHotkeyAnyWindow = 4,
    BSHotkeyActiveWindow = 5,
    BSHotkeyScrolling = 6,
    BSHotkeyShowApp = 7,
    BSHotkeyOcrQr = 8,
};

@interface BSAppSettings : NSObject
@property (nonatomic, copy) NSString *windowBg;          // wallpaper | transparent | solid | trim
@property (nonatomic, copy) NSString *solidBgHex;
@property (nonatomic, copy) NSString *screenshotsFolder;
@property (nonatomic, copy) NSString *saveFormat;        // png | auto
@property (nonatomic, assign) NSInteger jpegQuality;
@property (nonatomic, assign) BOOL downscaleRetina;
@property (nonatomic, assign) NSInteger scrollMaxHeight;
@property (nonatomic, assign) NSInteger scrollSpeed;
@property (nonatomic, assign) BOOL launchAtStartup;
@property (nonatomic, assign) BOOL afterShow;
@property (nonatomic, assign) BOOL afterCopy;
@property (nonatomic, assign) BOOL afterSave;
@property (nonatomic, copy) NSString *afterAreaCrop;     // thumbnail | editor
@property (nonatomic, copy) NSString *hideThumbnail;     // manual | 3s | 5s | 10s
@property (nonatomic, assign) BOOL escCopiesClipboard;
@property (nonatomic, assign) BOOL showCrosshair;
@property (nonatomic, assign) BOOL playSound;
@property (nonatomic, assign) BOOL copyAsRetina;
@property (nonatomic, copy) NSString *uploadMode;
@property (nonatomic, copy) NSString *uploadEndpoint;

// Hotkey bindings (keyCode = -1 means unassigned, modifiers = Carbon flags)
@property (nonatomic, assign) int32_t hkFullscreenKey;   @property (nonatomic, assign) uint32_t hkFullscreenMod;
@property (nonatomic, assign) int32_t hkAreaKey;         @property (nonatomic, assign) uint32_t hkAreaMod;
@property (nonatomic, assign) int32_t hkRepeatAreaKey;   @property (nonatomic, assign) uint32_t hkRepeatAreaMod;
@property (nonatomic, assign) int32_t hkAnyWindowKey;    @property (nonatomic, assign) uint32_t hkAnyWindowMod;
@property (nonatomic, assign) int32_t hkActiveWindowKey; @property (nonatomic, assign) uint32_t hkActiveWindowMod;
@property (nonatomic, assign) int32_t hkScrollingKey;    @property (nonatomic, assign) uint32_t hkScrollingMod;
@property (nonatomic, assign) int32_t hkShowAppKey;      @property (nonatomic, assign) uint32_t hkShowAppMod;
@property (nonatomic, assign) int32_t hkOcrQrKey;        @property (nonatomic, assign) uint32_t hkOcrQrMod;

+ (instancetype)shared;
- (void)reloadFromBlood;
- (void)saveToBlood;
- (void)resetDefaults;
- (NSColor *)solidBgColor;
@end

// ===== App Coordinator Helpers (bs_app.m) =====

void bs_app_register_hotkeys(void);
void bs_app_update_launch_at_startup(BOOL enabled);
void bs_app_show_toast(NSString *title, NSString *subtitle);
void bs_app_show_menubar_pill(NSString *label, NSString *symbolName);
void bs_app_handle_captured_image(NSImage *image, CGFloat backingScale, BOOL isAreaCrop);
BOOL bs_app_copy_image_to_clipboard(NSImage *image, CGFloat backingScale);
NSString *bs_app_save_image_to_disk(NSImage *image, CGFloat backingScale, NSString *optionalPath);
NSString *bs_hotkey_display_string(int32_t keyCode, uint32_t carbonMods);
NSColor *bs_color_from_hex(NSString *hex, NSColor *fallback);
NSString *bs_hex_from_color(NSColor *color);

// ===== Capture Module (bs_capture.m) =====

void bs_capture_fullscreen(void);
void bs_capture_area(void);
void bs_capture_area_for_callback(void (^completion)(NSImage *image, CGFloat scale));
void bs_capture_repeat_area(void);
void bs_capture_any_window(void);
void bs_capture_active_window(void);
void bs_capture_scrolling(void);
void bs_capture_ocr_qr(void);
BOOL bs_capture_has_last_area(void);

// ===== Editor & Pin & Thumbnail Module (bs_editor.m) =====

void bs_editor_open_image(NSImage *image, CGFloat backingScale);
void bs_editor_show_or_focus_last(void);
void bs_editor_show_thumbnail(NSImage *image, CGFloat backingScale);
void bs_editor_open_from_clipboard(void);
void bs_editor_pin_image(NSImage *image, CGFloat backingScale);

// ===== Preferences Module (bs_prefs.m) =====

void bs_prefs_show(NSInteger initialTab);
NSImage *bs_capture_compose_window_cg(CGImageRef winCG, CGFloat scale, NSScreen *screen);
NSWindow *bs_prefs_window(void);
NSWindow *bs_editor_last_window(void);
NSWindow *bs_editor_palette_window(void);
void bs_editor_open_quick_palette_global(void);
NSImage *bs_editor_render_headless_annotations(NSImage *image, CGFloat scale, NSDictionary *req);
void bs_editor_demo_open_more_menu(void);
void bs_editor_demo_show_annotations(void);

#endif // LANCET_BRIDGE_H
