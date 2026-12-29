#ifdef __aarch64__
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdio.h>

static void swizzle_instance(Class cls, SEL orig, IMP replacement, IMP *out_orig) {
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, orig);
    if (!m) return;
    IMP old = method_setImplementation(m, replacement);
    if (out_orig) *out_orig = old;
}

static void (*orig_setHasShadow)(id, SEL, BOOL) = NULL;
static void hook_setHasShadow(id self, SEL _cmd, BOOL flag) {
    if (orig_setHasShadow) orig_setHasShadow(self, _cmd, NO);
}

static void (*orig_setOpaque)(id, SEL, BOOL) = NULL;
static void hook_setOpaque(id self, SEL _cmd, BOOL flag) {
    if (orig_setOpaque) orig_setOpaque(self, _cmd, YES);
}

static void (*orig_setBackgroundColor)(id, SEL, id) = NULL;
static void hook_setBackgroundColor(id self, SEL _cmd, id color) {
    if (orig_setBackgroundColor) orig_setBackgroundColor(self, _cmd, [NSColor windowBackgroundColor]);
}

static id hook_cornerMask(id self, SEL _cmd) {
    return nil;
}

static void (*orig_backdropSetEnabled)(id, SEL, BOOL) = NULL;
static void hook_backdropSetEnabled(id self, SEL _cmd, BOOL flag) {
    if (orig_backdropSetEnabled) orig_backdropSetEnabled(self, _cmd, NO);
}

static void (*orig_setFilters)(id, SEL, id) = NULL;
static void hook_setFilters(id self, SEL _cmd, id filters) {
    if (orig_setFilters) orig_setFilters(self, _cmd, nil);
}

static void hook_addAnimation(id self, SEL _cmd, id anim, id key) {
}

__attribute__((constructor))
static void noglass_init(void) {
    swizzle_instance([NSWindow class], @selector(setHasShadow:), (IMP)hook_setHasShadow, (IMP *)&orig_setHasShadow);
    swizzle_instance([NSWindow class], @selector(setOpaque:), (IMP)hook_setOpaque, (IMP *)&orig_setOpaque);
    swizzle_instance([NSWindow class], @selector(setBackgroundColor:), (IMP)hook_setBackgroundColor, (IMP *)&orig_setBackgroundColor);
    swizzle_instance(objc_getClass("NSThemeFrame"), sel_registerName("_cornerMask"), (IMP)hook_cornerMask, NULL);
    swizzle_instance(objc_getClass("CABackdropLayer"), sel_registerName("setEnabled:"), (IMP)hook_backdropSetEnabled, (IMP *)&orig_backdropSetEnabled);
    swizzle_instance(objc_getClass("CABackdropLayer"), @selector(setFilters:), (IMP)hook_setFilters, (IMP *)&orig_setFilters);
    swizzle_instance([CALayer class], @selector(addAnimation:forKey:), (IMP)hook_addAnimation, NULL);
    fprintf(stderr, "[noglass] arm64 hooks v2 initialized\n");
}
#endif
