// AmazonCompat — repairs null weak-bound data slots in Amazon 21.18.0 (iOS 14.3, arm64).
// Only writes the listed main-image __got slots; no hooking.

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <stdio.h>
#import <string.h>
#import <objc/runtime.h>
#import <UIKit/UIKit.h>

#define LOG_PATH "/var/tmp/amazoncompat.log"

typedef struct {
	uintptr_t vaddr;      // offset from main image base
	const char *symbol;   // exported data symbol expected at that slot
} AC_Slot;

static AC_Slot kSlots[] = {
	{ 0x311e810, "AVAudioSessionCategoryPlayback" },
};
static const int kSlotCount = sizeof(kSlots) / sizeof(kSlots[0]);

// Keeps fallback CFStrings alive for the process lifetime.
static CFStringRef gFallbackRefs[8];

static void ac_log(NSString *msg) {
	NSString *line = [NSString stringWithFormat:@"[AmazonCompat %d] %@\n", getpid(), msg];
	FILE *f = fopen(LOG_PATH, "a");
	if (f) {
		fputs([line UTF8String], f);
		fclose(f);
	}
	NSLog(@"%@", line);
}

// Total mapped byte span of the main image, computed from its load commands.
static uintptr_t ac_image_max_offset(const struct mach_header_64 *mh) {
	uintptr_t minvm = UINTPTR_MAX, maxvm = 0;
	const uint8_t *p = (const uint8_t *)mh + sizeof(struct mach_header_64);
	for (uint32_t i = 0; i < mh->ncmds; i++) {
		const struct load_command *lc = (const struct load_command *)p;
		if (lc->cmd == LC_SEGMENT_64) {
			const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
			if (seg->vmaddr < minvm) minvm = seg->vmaddr;
			if (seg->vmaddr + seg->vmsize > maxvm) maxvm = seg->vmaddr + seg->vmsize;
		}
		p += lc->cmdsize;
	}
	if (minvm == UINTPTR_MAX) return 0;
	return (uintptr_t)(maxvm - minvm);
}

static void *ac_resolve_symbol(const char *sym, int fallbackIdx) {
	void *h = dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_NOW);
	void *v = NULL;
	if (h) v = dlsym(h, sym);
	if (!v) v = dlsym(RTLD_DEFAULT, sym);
	if (v) return v;
	// Last resort: literal CFString kept alive in a static slot.
	CFStringRef cf = CFStringCreateWithCString(kCFAllocatorDefault, sym, kCFStringEncodingUTF8);
	if (cf && fallbackIdx < 8) {
		gFallbackRefs[fallbackIdx] = cf;
		return (void *)&gFallbackRefs[fallbackIdx];
	}
	return NULL;
}

static void ac_repair_slots(void) {
	const struct mach_header_64 *mh =
		(const struct mach_header_64 *)(uintptr_t)_dyld_get_image_header(0);
	if (!mh || mh->magic != MH_MAGIC_64) {
		ac_log(@"main image header invalid");
		return;
	}
	uintptr_t base = (uintptr_t)mh;
	uintptr_t span = ac_image_max_offset(mh);

	for (int i = 0; i < kSlotCount; i++) {
		uintptr_t vaddr = kSlots[i].vaddr;
		const char *sym = kSlots[i].symbol;
		if (vaddr + sizeof(void *) > span) {
			ac_log([NSString stringWithFormat:@"slot %d @0x%lx out of bounds (span 0x%lx)",
				i, (unsigned long)vaddr, (unsigned long)span]);
			continue;
		}
		void **slot = (void **)(base + vaddr);
		void *before = *slot;
		if (before != NULL) {
			ac_log([NSString stringWithFormat:@"slot %d @0x%lx (%s) already = %p",
				i, (unsigned long)vaddr, sym, before]);
			continue;
		}
		void *v = ac_resolve_symbol(sym, i);
		if (!v) {
			ac_log([NSString stringWithFormat:@"slot %d @0x%lx (%s) unresolved",
				i, (unsigned long)vaddr, sym]);
			continue;
		}
		vm_address_t page = (vm_address_t)((uintptr_t)slot & ~(uintptr_t)0x3FFF);
		kern_return_t kr = vm_protect(mach_task_self(), page, 0x4000, false,
			VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
		*slot = v;
		__sync_synchronize();
		void *after = *slot;
		ac_log([NSString stringWithFormat:@"slot %d @0x%lx (%s) was NULL, wrote %p, now %p (vm_protect=%d, span=0x%lx)",
			i, (unsigned long)vaddr, sym, v, after, kr, (unsigned long)span]);
	}
}

// ---- v0.0.2: version / iOS spoof + narrow jailbreak bypass ----

static NSDictionary *gSpoofInfo;

static NSSet *ac_jb_prefixes(void) {
	static NSSet *s;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		s = [NSSet setWithArray:@[
			@"/Applications/Cydia.app", @"/Applications/Sileo.app",
			@"/Applications/Zebra.app", @"/Applications/Undecimus.app",
			@"/usr/sbin/sshd", @"/usr/bin/ssh", @"/bin/bash", @"/bin/sh",
			@"/etc/apt", @"/etc/ssh", @"/private/etc/apt",
			@"/usr/bin/unc0ver", @"/usr/bin/taurine", @"/usr/bin/sileo",
			@"/usr/bin/cydia", @"/usr/libexec/cydia",
			@"/var/jb", @"/var/binpack", @"/var/lib/dpkg",
			@"/.installed_unc0ver", @"/.installed_taurine",
			@"/.cydia_no_stash", @"/jb", @"/var/containers/Bundle/tweaksupport",
			@"/var/containers/Bundle/Application/.jbroot",
		]];
	});
	return s;
}

static BOOL ac_is_jb_path(NSString *path) {
	if (![path isKindOfClass:[NSString class]]) return NO;
	for (NSString *p in ac_jb_prefixes()) {
		if ([path isEqualToString:p] || [path hasPrefix:[p stringByAppendingString:@"/"]]) return YES;
	}
	return NO;
}

static BOOL ac_is_jb_url(NSURL *url) {
	NSString *scheme = [[url scheme] lowercaseString];
	if (!scheme) return NO;
	return [@[@"cydia", @"sileo", @"zbra", @"filza"] containsObject:scheme];
}

@interface NSBundle (AmazonCompat)
- (NSDictionary *)ac_infoDictionary;
- (id)ac_objectForInfoDictionaryKey:(NSString *)key;
@end
@implementation NSBundle (AmazonCompat)
- (NSDictionary *)ac_infoDictionary {
	NSDictionary *orig = [self ac_infoDictionary];
	if (self == [NSBundle mainBundle] && orig) {
		static dispatch_once_t once;
		dispatch_once(&once, ^{
			NSMutableDictionary *d = [orig mutableCopy];
			d[@"CFBundleShortVersionString"] = @"27.13.2";
			d[@"CFBundleVersion"] = @"9999";
			gSpoofInfo = [d copy];
		});
		return gSpoofInfo ?: orig;
	}
	return orig;
}
- (id)ac_objectForInfoDictionaryKey:(NSString *)key {
	if (self == [NSBundle mainBundle]) {
		if ([key isEqualToString:@"CFBundleShortVersionString"]) return @"27.13.2";
		if ([key isEqualToString:@"CFBundleVersion"]) return @"9999";
	}
	return [self ac_objectForInfoDictionaryKey:key];
}
@end

@interface UIDevice (AmazonCompat)
- (NSString *)ac_systemVersion;
@end
@implementation UIDevice (AmazonCompat)
- (NSString *)ac_systemVersion { return @"15.0"; }
@end

@interface NSProcessInfo (AmazonCompat)
- (NSString *)ac_operatingSystemVersionString;
@end
@implementation NSProcessInfo (AmazonCompat)
- (NSString *)ac_operatingSystemVersionString { return @"Version 15.0 (Build 19A346)"; }
@end

@interface NSFileManager (AmazonCompat)
- (BOOL)ac_fileExistsAtPath:(NSString *)path;
@end
@implementation NSFileManager (AmazonCompat)
- (BOOL)ac_fileExistsAtPath:(NSString *)path {
	if (ac_is_jb_path(path)) return NO;
	return [self ac_fileExistsAtPath:path];
}
@end

@interface UIApplication (AmazonCompat)
- (BOOL)ac_canOpenURL:(NSURL *)url;
@end
@implementation UIApplication (AmazonCompat)
- (BOOL)ac_canOpenURL:(NSURL *)url {
	if (ac_is_jb_url(url)) return NO;
	return [self ac_canOpenURL:url];
}
@end

static void ac_swizzle(Class cls, SEL orig, SEL repl) {
	Method m = class_getInstanceMethod(cls, orig);
	Method r = class_getInstanceMethod(cls, repl);
	if (!m || !r) {
		ac_log([NSString stringWithFormat:@"swizzle failed %s %s", class_getName(cls), sel_getName(orig)]);
		return;
	}
	method_exchangeImplementations(m, r);
	ac_log([NSString stringWithFormat:@"swizzled -[%s %s]", class_getName(cls), sel_getName(orig)]);
}

static void ac_install_spoof(void) {
	ac_swizzle([NSBundle class], @selector(infoDictionary), @selector(ac_infoDictionary));
	ac_swizzle([NSBundle class], @selector(objectForInfoDictionaryKey:), @selector(ac_objectForInfoDictionaryKey:));
	ac_swizzle([UIDevice class], @selector(systemVersion), @selector(ac_systemVersion));
	ac_swizzle([NSProcessInfo class], @selector(operatingSystemVersionString), @selector(ac_operatingSystemVersionString));
	ac_swizzle([NSFileManager class], @selector(fileExistsAtPath:), @selector(ac_fileExistsAtPath:));
	ac_swizzle([UIApplication class], @selector(canOpenURL:), @selector(ac_canOpenURL:));
}

__attribute__((constructor))
static void AmazonCompatInit(void) {
	@autoreleasepool {
		ac_repair_slots();
		ac_install_spoof();
		// One late re-check in case dyld clears the slot after constructors.
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
			dispatch_get_main_queue(), ^{
				@autoreleasepool { ac_repair_slots(); }
			});
	}
}
