// SPDX-License-Identifier: MIT
/*
 * src/terminal_o1_daemon.m
 *
 * Terminal-Agnostic O(1) Global Quick Terminal Daemon for macOS.
 *
 * Registers a Tier-2 Carbon global hotkey (`RegisterEventHotKey` in HIToolbox /
 * WindowServer) requiring ZERO macOS Accessibility permissions and remaining
 * unblocked during `EnableSecureEventInput` (password prompts in KeePassXC,
 * 1Password, Safari, sudo).
 *
 * Supported backends:
 *   1. `--backend wezterm` (default):
 *      Supervises an isolated `wezterm-gui` instance (`--always-new-process` +
 *      `--class org.wezfurlong.wezterm.quick` + `wezterm-quick.lua`) so regular
 *      WezTerm windows remain completely independent, while toggling the Quick
 *      Terminal visor in <5ms via `NSRunningApplication` hide/unhide + auto-hide
 *      on focus loss.
 *   2. `--backend app --bundle-id <CFBundleIdentifier>`:
 *      Toggles any macOS terminal `.app` bundle (Alacritty, Kitty, Rio, Terminal).
 *   3. `--backend command --exec <shell-command>`:
 *      Executes an arbitrary shell/RPC command on global chord invocation.
 */

#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const OSType kO1HotKeySignature =
    ((OSType)(((UInt32)'T' << 24) | ((UInt32)'O' << 16) | ((UInt32)'1' << 8) | (UInt32)'!'));

typedef enum {
    BACKEND_WEZTERM = 0,
    BACKEND_APP_BUNDLE = 1,
    BACKEND_COMMAND = 2,
} O1BackendKind;

typedef enum {
    O1_ACTION_SPAWN_AND_FOCUS = 0,
    O1_ACTION_UNHIDE_AND_FOCUS = 1,
    O1_ACTION_HIDE_AND_RESTORE_PREV = 2,
    O1_ACTION_HIDE_ONLY = 3,
} O1HotkeyAction;

typedef enum {
    O1_FOCUS_IGNORE = 0,
    O1_FOCUS_MARK_VISOR_ACTIVE = 1,
    O1_FOCUS_RECORD_PREV_ONLY = 2,
    O1_FOCUS_RECORD_PREV_AND_AUTOHIDE_VISOR = 3,
} O1FocusAction;

typedef struct {
    const char *ident;
    const char *label;
    UInt32 vk_code;
    UInt32 carbon_mods;
} O1ChordEntry;

static const O1ChordEntry kChordTable[] = {
    { "ctrl_semicolon",       "Ctrl + ;",             kVK_ANSI_Semicolon, controlKey },
    { "ctrl_quote",           "Ctrl + '",             kVK_ANSI_Quote,     controlKey },
    { "ctrl_opt_grave",       "Ctrl + Opt + `",       kVK_ANSI_Grave,     controlKey | optionKey },
    { "ctrl_shift_semicolon", "Ctrl + Shift + ;",     kVK_ANSI_Semicolon, controlKey | shiftKey },
    { "ctrl_grave",           "Ctrl + `",             kVK_ANSI_Grave,     controlKey },
    { "ctrl_shift_space",     "Ctrl + Shift + Space", kVK_Space,          controlKey | shiftKey },
    { "opt_space",            "Opt + Space",          kVK_Space,          optionKey },
    { "ctrl_backslash",       "Ctrl + \\",            kVK_ANSI_Backslash, controlKey },
    { "opt_grave",            "Opt + `",              kVK_ANSI_Grave,     optionKey },
    { "ctrl_space",           "Ctrl + Space",         kVK_Space,          controlKey },
    { "ctrl_opt_space",       "Ctrl + Opt + Space",   kVK_Space,          controlKey | optionKey },
    { "cmd_space",            "Cmd + Space",          kVK_Space,          cmdKey },
    { "cmd_grave",            "Cmd + `",              kVK_ANSI_Grave,     cmdKey },
    { "ctrl_letter_k",        "Ctrl + K",             kVK_ANSI_K,         controlKey },
    { "f12_bare",             "F12",                  kVK_F12,            0 },
};

static const size_t kChordTableCount = sizeof(kChordTable) / sizeof(kChordTable[0]);

static const O1ChordEntry *o1_lookup_chord(const char *ident) {
    if (!ident) {
        return NULL;
    }
    for (size_t i = 0; i < kChordTableCount; i++) {
        if (strcmp(kChordTable[i].ident, ident) == 0) {
            return &kChordTable[i];
        }
    }
    return NULL;
}

static bool parse_u32_strict(const char *s, UInt32 max_val, UInt32 *out) {
    if (!s || s[0] == '\0' || !out) {
        return false;
    }
    if (s[0] == '-' || s[0] == '+' || isspace((unsigned char)s[0])) {
        return false;
    }
    errno = 0;
    char *end = NULL;
    unsigned long val = strtoul(s, &end, 0);
    if (errno == ERANGE || end == s || *end != '\0') {
        return false;
    }
    if (val > (unsigned long)max_val) {
        return false;
    }
    *out = (UInt32)val;
    return true;
}

static NSString *decode_fs_arg(const char *arg) {
    if (!arg || arg[0] == '\0') {
        return nil;
    }
    return [[NSFileManager defaultManager]
        stringWithFileSystemRepresentation:arg
                                    length:strlen(arg)];
}

/*
 * Pure deterministic transition function for hotkey press (mirrors Lean 4 & Z3).
 */
static O1HotkeyAction o1_decide_hotkey_action(
    bool visor_alive,
    bool visor_active,
    bool visor_hidden,
    bool has_prev_app
) {
    if (!visor_alive) {
        return O1_ACTION_SPAWN_AND_FOCUS;
    }
    if (visor_active && !visor_hidden) {
        return has_prev_app ? O1_ACTION_HIDE_AND_RESTORE_PREV : O1_ACTION_HIDE_ONLY;
    }
    return O1_ACTION_UNHIDE_AND_FOCUS;
}

/*
 * Pure deterministic transition function for workspace focus change notifications.
 */
static O1FocusAction o1_decide_focus_change(
    bool auto_hide,
    pid_t visor_pid,
    pid_t daemon_pid,
    pid_t activated_pid,
    bool visor_was_active
) {
    if (activated_pid <= 0 || activated_pid == daemon_pid) {
        return O1_FOCUS_IGNORE;
    }
    if (visor_pid > 0 && activated_pid == visor_pid) {
        return O1_FOCUS_MARK_VISOR_ACTIVE;
    }
    if (auto_hide && visor_was_active && visor_pid > 0) {
        return O1_FOCUS_RECORD_PREV_AND_AUTOHIDE_VISOR;
    }
    return O1_FOCUS_RECORD_PREV_ONLY;
}

static void activate_running_app(NSRunningApplication *app) {
    if (!app || app.terminated) {
        return;
    }
    [app unhide];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [app activateWithOptions:(NSApplicationActivateAllWindows | NSApplicationActivateIgnoringOtherApps)];
#pragma clang diagnostic pop
}

@interface TerminalO1Controller : NSObject <NSApplicationDelegate>
@property (nonatomic, assign) O1BackendKind backend;
@property (nonatomic, assign) UInt32 vkCode;
@property (nonatomic, assign) UInt32 carbonMods;
@property (nonatomic, copy) NSString *chordLabel;
@property (nonatomic, assign) BOOL autoHide;
@property (nonatomic, copy) NSString *weztermBin;
@property (nonatomic, copy) NSString *weztermConfig;
@property (nonatomic, copy) NSString *weztermClass;
@property (nonatomic, copy) NSString *targetBundleId;
@property (nonatomic, copy) NSString *customCommand;

@property (nonatomic, strong) NSTask *visorTask;
@property (nonatomic, assign) pid_t visorPid;
@property (nonatomic, assign) BOOL visorWasActive;
@property (nonatomic, assign) BOOL spawnInFlight;
@property (nonatomic, assign) BOOL didShutdown;
@property (nonatomic, strong) NSRunningApplication *previousApp;
@property (nonatomic, assign) EventHotKeyRef hotKeyRef;
@property (nonatomic, assign) EventHandlerRef eventHandlerRef;
@property (nonatomic, strong) dispatch_source_t sigIntSrc;
@property (nonatomic, strong) dispatch_source_t sigTermSrc;

- (BOOL)registerCarbonHotKey;
- (void)unregisterCarbonHotKey;
- (void)handleHotKeyPressed;
- (void)shutdownCleanly;
@end

static OSStatus carbon_hotkey_callback(
    EventHandlerCallRef nextHandler __attribute__((unused)),
    EventRef theEvent,
    void *userData
) {
    EventHotKeyID hkID;
    OSStatus status = GetEventParameter(
        theEvent,
        kEventParamDirectObject,
        typeEventHotKeyID,
        NULL,
        sizeof(hkID),
        NULL,
        &hkID
    );
    if (status == noErr && hkID.signature == kO1HotKeySignature && hkID.id == 1) {
        TerminalO1Controller *ctrl = (__bridge TerminalO1Controller *)userData;
        [ctrl handleHotKeyPressed];
    }
    return noErr;
}

@implementation TerminalO1Controller

- (instancetype)init {
    self = [super init];
    if (self) {
        _backend = BACKEND_WEZTERM;
        _vkCode = kVK_ANSI_Semicolon;
        _carbonMods = controlKey;
        _chordLabel = @"Ctrl + ;";
        _autoHide = YES;
        _weztermClass = @"org.wezfurlong.wezterm.quick";
        _visorPid = 0;
        _visorWasActive = NO;
        _spawnInFlight = NO;
        _didShutdown = NO;
        _hotKeyRef = NULL;
        _eventHandlerRef = NULL;
    }
    return self;
}

- (void)installWorkspaceFocusObserver {
    NSRunningApplication *visor = [self resolveVisorApp];
    if (visor && visor.active && !visor.hidden) {
        self.visorWasActive = YES;
    }
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    pid_t selfPid = [[NSProcessInfo processInfo] processIdentifier];
    if (front &&
        front.processIdentifier != selfPid &&
        (!visor || front.processIdentifier != visor.processIdentifier) &&
        (self.visorPid <= 0 || front.processIdentifier != self.visorPid)) {
        self.previousApp = front;
    }

    [[[NSWorkspace sharedWorkspace] notificationCenter]
        addObserver:self
           selector:@selector(onAppActivated:)
               name:NSWorkspaceDidActivateApplicationNotification
             object:nil];
}

- (NSRunningApplication *)resolveVisorApp {
    if (self.backend == BACKEND_WEZTERM) {
        if (self.visorPid <= 0) {
            return nil;
        }
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:self.visorPid];
        if (!app) {
            /* Keep visorPid intact while newly spawned wezterm-gui checks in with WindowServer. */
            if (self.spawnInFlight && self.visorTask != nil && self.visorTask.running) {
                return nil;
            }
            self.visorPid = 0;
            self.visorWasActive = NO;
            self.spawnInFlight = NO;
            return nil;
        }
        if (app.terminated) {
            self.visorPid = 0;
            self.visorWasActive = NO;
            self.spawnInFlight = NO;
            return nil;
        }
        self.spawnInFlight = NO;
        return app;
    }
    if (self.backend == BACKEND_APP_BUNDLE && self.targetBundleId.length > 0) {
        NSArray<NSRunningApplication *> *apps =
            [NSRunningApplication runningApplicationsWithBundleIdentifier:self.targetBundleId];
        for (NSRunningApplication *candidate in apps) {
            if (!candidate.terminated) {
                self.visorPid = candidate.processIdentifier;
                self.spawnInFlight = NO;
                return candidate;
            }
        }
        if (!self.spawnInFlight) {
            self.visorPid = 0;
            self.visorWasActive = NO;
        }
    }
    return nil;
}

- (void)onAppActivated:(NSNotification *)note {
    NSRunningApplication *activated = note.userInfo[NSWorkspaceApplicationKey];
    if (!activated) {
        return;
    }
    [self resolveVisorApp];
    pid_t selfPid = [[NSProcessInfo processInfo] processIdentifier];
    O1FocusAction act = o1_decide_focus_change(
        self.autoHide,
        self.visorPid,
        selfPid,
        activated.processIdentifier,
        self.visorWasActive
    );

    switch (act) {
        case O1_FOCUS_IGNORE:
            break;
        case O1_FOCUS_MARK_VISOR_ACTIVE:
            self.visorWasActive = YES;
            break;
        case O1_FOCUS_RECORD_PREV_ONLY:
            self.previousApp = activated;
            self.visorWasActive = NO;
            break;
        case O1_FOCUS_RECORD_PREV_AND_AUTOHIDE_VISOR: {
            self.previousApp = activated;
            self.visorWasActive = NO;
            NSRunningApplication *visor = [self resolveVisorApp];
            if (visor && !visor.hidden) {
                [visor hide];
            }
            break;
        }
    }
}

- (void)captureCurrentFrontmostAsPrevious {
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    pid_t selfPid = [[NSProcessInfo processInfo] processIdentifier];
    if (front && front.processIdentifier != selfPid && front.processIdentifier != self.visorPid) {
        self.previousApp = front;
    }
}

- (void)waitAndFocusSpawnedPid:(pid_t)pid attempt:(int)attempt {
    if (pid <= 0 || pid != self.visorPid) {
        return;
    }
    if (attempt > 50) {
        self.spawnInFlight = NO;
        return;
    }
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app && !app.terminated) {
        self.spawnInFlight = NO;
        activate_running_app(app);
        self.visorWasActive = YES;
        return;
    }
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_MSEC)),
        dispatch_get_main_queue(),
        ^{
            [self waitAndFocusSpawnedPid:pid attempt:(attempt + 1)];
        }
    );
}

- (void)spawnWezTermVisorAndFocus {
    if (self.spawnInFlight) {
        return;
    }
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:self.weztermBin]) {
        fprintf(stderr, "[terminal-o1] error: wezterm-gui not executable at %s\n", self.weztermBin.UTF8String);
        return;
    }
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:self.weztermBin];
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    if (self.weztermConfig.length > 0) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:self.weztermConfig]) {
            [args addObject:@"--config-file"];
            [args addObject:self.weztermConfig];
        } else {
            fprintf(
                stderr,
                "[terminal-o1] warning: wezterm config not found at %s; launching with default config\n",
                self.weztermConfig.UTF8String
            );
        }
    }
    [args addObjectsFromArray:@[
        @"start",
        @"--always-new-process",
        @"--class",
        self.weztermClass,
    ]];
    task.arguments = args;

    __weak __typeof__(self) weakSelf = self;
    task.terminationHandler = ^(NSTask *finishedTask) {
        pid_t exitedPid = finishedTask.processIdentifier;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong __typeof__(weakSelf) strongSelf = weakSelf;
            if (strongSelf && strongSelf.visorPid == exitedPid) {
                strongSelf.visorPid = 0;
                strongSelf.visorWasActive = NO;
                strongSelf.visorTask = nil;
                strongSelf.spawnInFlight = NO;
            }
        });
    };

    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        fprintf(stderr, "[terminal-o1] error launching wezterm-gui: %s\n", err.localizedDescription.UTF8String);
        return;
    }
    self.visorTask = task;
    self.visorPid = task.processIdentifier;
    self.spawnInFlight = YES;
    [self waitAndFocusSpawnedPid:self.visorPid attempt:0];
}

- (void)spawnAppBundleAndFocus {
    if (self.spawnInFlight) {
        return;
    }
    NSURL *appURL = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:self.targetBundleId];
    if (!appURL) {
        fprintf(stderr, "[terminal-o1] error: bundle id not found: %s\n", self.targetBundleId.UTF8String);
        return;
    }
    self.spawnInFlight = YES;
    __weak __typeof__(self) weakSelf = self;
    NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
    cfg.activates = YES;
    [[NSWorkspace sharedWorkspace]
        openApplicationAtURL:appURL
               configuration:cfg
           completionHandler:^(NSRunningApplication *app, NSError *error) {
               dispatch_async(dispatch_get_main_queue(), ^{
                   __strong __typeof__(weakSelf) strongSelf = weakSelf;
                   if (!strongSelf) {
                       return;
                   }
                   strongSelf.spawnInFlight = NO;
                   if (error || !app) {
                       fprintf(
                           stderr,
                           "[terminal-o1] error opening bundle: %s\n",
                           error ? error.localizedDescription.UTF8String : "unknown error"
                       );
                       return;
                   }
                   strongSelf.visorPid = app.processIdentifier;
                   strongSelf.visorWasActive = YES;
                   activate_running_app(app);
               });
           }];
}

- (void)runCustomCommand {
    if (self.customCommand.length == 0) {
        return;
    }
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[ @"-c", self.customCommand ];
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        fprintf(stderr, "[terminal-o1] command error: %s\n", err.localizedDescription.UTF8String);
    }
}

- (void)handleHotKeyPressed {
    if (self.backend == BACKEND_COMMAND) {
        [self runCustomCommand];
        return;
    }

    NSRunningApplication *visor = [self resolveVisorApp];
    if (!visor && self.spawnInFlight) {
        return;
    }
    bool alive = (visor != nil && !visor.terminated);
    bool active = alive && visor.active;
    bool hidden = alive && visor.hidden;
    bool hasPrev = (
        self.previousApp != nil &&
        !self.previousApp.terminated &&
        (!visor || self.previousApp.processIdentifier != visor.processIdentifier)
    );

    O1HotkeyAction action = o1_decide_hotkey_action(alive, active, hidden, hasPrev);
    switch (action) {
        case O1_ACTION_SPAWN_AND_FOCUS:
            [self captureCurrentFrontmostAsPrevious];
            if (self.backend == BACKEND_WEZTERM) {
                [self spawnWezTermVisorAndFocus];
            } else {
                [self spawnAppBundleAndFocus];
            }
            break;

        case O1_ACTION_UNHIDE_AND_FOCUS:
            [self captureCurrentFrontmostAsPrevious];
            activate_running_app(visor);
            self.visorWasActive = YES;
            break;

        case O1_ACTION_HIDE_AND_RESTORE_PREV:
            self.visorWasActive = NO;
            [visor hide];
            activate_running_app(self.previousApp);
            break;

        case O1_ACTION_HIDE_ONLY:
            self.visorWasActive = NO;
            [visor hide];
            break;
    }
}

- (BOOL)registerCarbonHotKey {
    EventTypeSpec eventType;
    eventType.eventClass = kEventClassKeyboard;
    eventType.eventKind = kEventHotKeyPressed;

    EventHandlerRef handlerRef = NULL;
    OSStatus handlerStatus = InstallApplicationEventHandler(
        &carbon_hotkey_callback,
        1,
        &eventType,
        (__bridge void *)self,
        &handlerRef
    );
    if (handlerStatus != noErr) {
        fprintf(stderr, "[terminal-o1] InstallApplicationEventHandler failed: %d\n", (int)handlerStatus);
        return NO;
    }
    self.eventHandlerRef = handlerRef;

    EventHotKeyID hotKeyID;
    hotKeyID.signature = kO1HotKeySignature;
    hotKeyID.id = 1;

    EventHotKeyRef ref = NULL;
    OSStatus regStatus = RegisterEventHotKey(
        self.vkCode,
        self.carbonMods,
        hotKeyID,
        GetApplicationEventTarget(),
        0,
        &ref
    );
    if (regStatus != noErr) {
        RemoveEventHandler(self.eventHandlerRef);
        self.eventHandlerRef = NULL;
        fprintf(
            stderr,
            "[terminal-o1] RegisterEventHotKey failed (status=%d, -9878 means chord already claimed): %s\n",
            (int)regStatus,
            self.chordLabel.UTF8String
        );
        return NO;
    }

    self.hotKeyRef = ref;
    [self installWorkspaceFocusObserver];
    return YES;
}

- (void)unregisterCarbonHotKey {
    if (self.hotKeyRef) {
        UnregisterEventHotKey(self.hotKeyRef);
        self.hotKeyRef = NULL;
    }
    if (self.eventHandlerRef) {
        RemoveEventHandler(self.eventHandlerRef);
        self.eventHandlerRef = NULL;
    }
}

- (void)shutdownCleanly {
    if (self.didShutdown) {
        return;
    }
    self.didShutdown = YES;
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    [self unregisterCarbonHotKey];
    if (self.sigIntSrc) {
        dispatch_source_cancel(self.sigIntSrc);
        self.sigIntSrc = nil;
    }
    if (self.sigTermSrc) {
        dispatch_source_cancel(self.sigTermSrc);
        self.sigTermSrc = nil;
    }
    if (self.visorTask && self.visorTask.running) {
        [self.visorTask terminate];
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self shutdownCleanly];
}

@end

static NSString *resolve_executable_path(const char *argv0) {
    uint32_t bufSize = 0;
    _NSGetExecutablePath(NULL, &bufSize);
    if (bufSize > 0) {
        char *buf = (char *)malloc(bufSize);
        if (buf) {
            if (_NSGetExecutablePath(buf, &bufSize) == 0) {
                char resolved[PATH_MAX];
                const char *canon = realpath(buf, resolved) ? resolved : buf;
                NSString *path = decode_fs_arg(canon);
                free(buf);
                if (path.length > 0) {
                    return path;
                }
            } else {
                free(buf);
            }
        }
    }
    NSString *fallback = decode_fs_arg(argv0 ? argv0 : "");
    if (fallback.length > 0 && ![fallback hasPrefix:@"/"]) {
        NSString *cwd = [[NSFileManager defaultManager] currentDirectoryPath];
        fallback = [cwd stringByAppendingPathComponent:fallback];
    }
    return [fallback stringByResolvingSymlinksInPath];
}

static NSString *default_wezterm_binary(void) {
    NSArray<NSString *> *candidates = @[
        @"/Applications/WezTerm.app/Contents/MacOS/wezterm-gui",
        [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/WezTerm.app/Contents/MacOS/wezterm-gui"],
        @"/opt/homebrew/bin/wezterm-gui",
        @"/usr/local/bin/wezterm-gui",
    ];
    for (NSString *path in candidates) {
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return candidates[0];
}

static NSString *default_wezterm_config_relative_to_exec(NSString *execPath) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *binDir = [[execPath stringByResolvingSymlinksInPath] stringByDeletingLastPathComponent];
    NSString *parentDir = [binDir stringByDeletingLastPathComponent];
    NSString *repoCandidate = [parentDir stringByAppendingPathComponent:@"backends/wezterm/wezterm-quick.lua"];
    if ([fm fileExistsAtPath:repoCandidate]) {
        return repoCandidate;
    }

    NSMutableArray<NSString *> *fallbacks = [NSMutableArray array];
    const char *xdgConfig = getenv("XDG_CONFIG_HOME");
    if (xdgConfig && xdgConfig[0] != '\0') {
        NSString *xdgDir = decode_fs_arg(xdgConfig);
        if (xdgDir.length > 0) {
            [fallbacks addObject:[xdgDir stringByAppendingPathComponent:@"terminal-o1/wezterm-quick.lua"]];
        }
    }
    const char *envHome = getenv("HOME");
    if (envHome && envHome[0] != '\0') {
        NSString *homeDir = decode_fs_arg(envHome);
        if (homeDir.length > 0) {
            [fallbacks addObject:[homeDir stringByAppendingPathComponent:@".config/terminal-o1/wezterm-quick.lua"]];
        }
    }
    [fallbacks addObject:[NSHomeDirectory() stringByAppendingPathComponent:@".config/terminal-o1/wezterm-quick.lua"]];
    [fallbacks addObject:[parentDir stringByAppendingPathComponent:@"share/terminal-o1/wezterm-quick.lua"]];
    [fallbacks addObject:@"/usr/local/share/terminal-o1/wezterm-quick.lua"];

    for (NSString *candidate in fallbacks) {
        if ([fm fileExistsAtPath:candidate]) {
            return candidate;
        }
    }
    return repoCandidate;
}

static int run_self_test(NSString *execPath) {
    /* 1. Verify all 15 CandidateChord Carbon keycode & modifier bitmasks match formal model */
    typedef struct {
        const char *ident;
        UInt32 vk_code;
        UInt32 carbon_mods;
    } ExpectedChord;

    static const ExpectedChord kExpected[15] = {
        { "ctrl_semicolon",       41,  4096 },
        { "ctrl_quote",           39,  4096 },
        { "ctrl_opt_grave",       50,  6144 },
        { "ctrl_shift_semicolon", 41,  4608 },
        { "ctrl_grave",           50,  4096 },
        { "ctrl_shift_space",     49,  4608 },
        { "opt_space",            49,  2048 },
        { "ctrl_backslash",       42,  4096 },
        { "opt_grave",            50,  2048 },
        { "ctrl_space",           49,  4096 },
        { "ctrl_opt_space",       49,  6144 },
        { "cmd_space",            49,  256  },
        { "cmd_grave",            50,  256  },
        { "ctrl_letter_k",        40,  4096 },
        { "f12_bare",             111, 0    },
    };

    if (kChordTableCount != 15) {
        fprintf(stderr, "SELF-TEST FAIL: expected 15 chords in kChordTable, got %zu\n", kChordTableCount);
        return 1;
    }
    for (size_t i = 0; i < 15; i++) {
        const O1ChordEntry *entry = o1_lookup_chord(kExpected[i].ident);
        if (!entry ||
            entry->vk_code != kExpected[i].vk_code ||
            entry->carbon_mods != kExpected[i].carbon_mods) {
            fprintf(stderr, "SELF-TEST FAIL: chord mapping mismatch for %s\n", kExpected[i].ident);
            return 1;
        }
    }
    if (o1_lookup_chord("nonexistent_chord") != NULL) {
        fprintf(stderr, "SELF-TEST FAIL: unexpected match for nonexistent_chord\n");
        return 1;
    }

    /* 2. Verify strict CLI unsigned integer parser */
    UInt32 parsed = 0;
    if (!parse_u32_strict("41", 0xFF, &parsed) || parsed != 41 ||
        !parse_u32_strict("0x29", 0xFF, &parsed) || parsed != 41 ||
        parse_u32_strict("", 0xFF, &parsed) ||
        parse_u32_strict("invalid", 0xFF, &parsed) ||
        parse_u32_strict("-1", 0xFF, &parsed) ||
        parse_u32_strict("256", 0xFF, &parsed)) {
        fprintf(stderr, "SELF-TEST FAIL: parse_u32_strict validation mismatch\n");
        return 1;
    }

    /* 3. Verify pure O(1) hotkey state machine transitions */
    if (o1_decide_hotkey_action(false, false, false, true) != O1_ACTION_SPAWN_AND_FOCUS) {
        fprintf(stderr, "SELF-TEST FAIL: dead visor must spawn and focus\n");
        return 1;
    }
    if (o1_decide_hotkey_action(true, false, true, true) != O1_ACTION_UNHIDE_AND_FOCUS) {
        fprintf(stderr, "SELF-TEST FAIL: hidden visor must unhide and focus\n");
        return 1;
    }
    if (o1_decide_hotkey_action(true, false, false, true) != O1_ACTION_UNHIDE_AND_FOCUS) {
        fprintf(stderr, "SELF-TEST FAIL: unfocused visible visor must focus\n");
        return 1;
    }
    if (o1_decide_hotkey_action(true, true, false, true) != O1_ACTION_HIDE_AND_RESTORE_PREV) {
        fprintf(stderr, "SELF-TEST FAIL: active visor with prev app must hide and restore\n");
        return 1;
    }
    if (o1_decide_hotkey_action(true, true, false, false) != O1_ACTION_HIDE_ONLY) {
        fprintf(stderr, "SELF-TEST FAIL: active visor without prev app must hide\n");
        return 1;
    }

    /* 4. Verify auto-hide focus-loss transition invariants */
    if (o1_decide_focus_change(true, 200, 100, 100, true) != O1_FOCUS_IGNORE) {
        fprintf(stderr, "SELF-TEST FAIL: daemon self-pid must be ignored\n");
        return 1;
    }
    if (o1_decide_focus_change(true, 200, 100, 200, false) != O1_FOCUS_MARK_VISOR_ACTIVE) {
        fprintf(stderr, "SELF-TEST FAIL: visor pid activation must mark visor active\n");
        return 1;
    }
    if (o1_decide_focus_change(true, 200, 100, 300, true) != O1_FOCUS_RECORD_PREV_AND_AUTOHIDE_VISOR) {
        fprintf(stderr, "SELF-TEST FAIL: focus loss with autoHide=true must auto-hide visor\n");
        return 1;
    }
    if (o1_decide_focus_change(false, 200, 100, 300, true) != O1_FOCUS_RECORD_PREV_ONLY) {
        fprintf(stderr, "SELF-TEST FAIL: focus loss with autoHide=false must keep visor pinned\n");
        return 1;
    }

    /* 5. Verify relative/XDG path resolution */
    NSString *cfgPath = default_wezterm_config_relative_to_exec(execPath);
    if (![[NSFileManager defaultManager] fileExistsAtPath:cfgPath]) {
        fprintf(stderr, "SELF-TEST FAIL: expected wezterm config at %s\n", cfgPath.UTF8String);
        return 1;
    }

    printf("SELF-TEST OK: all 15 Carbon chords, O(1) state machine, CLI parser, and path resolution verified.\n");
    printf("  Resolved wezterm-gui   : %s\n", default_wezterm_binary().UTF8String);
    printf("  Resolved wezterm-quick : %s\n", cfgPath.UTF8String);
    return 0;
}

static void print_usage(const char *prog) {
    printf("Usage: %s [options]\n\n", prog);
    printf("Terminal-Agnostic O(1) Global Carbon HotKey Daemon for macOS\n\n");
    printf("Options:\n");
    printf("  --backend <wezterm|app|command>  Target terminal backend (default: wezterm)\n");
    printf("  --chord <ident>                  Named chord (default: ctrl_semicolon)\n");
    printf("                                   Choices: ctrl_semicolon, ctrl_quote, ctrl_opt_grave,\n");
    printf("                                   ctrl_shift_semicolon, ctrl_grave, ctrl_shift_space,\n");
    printf("                                   opt_space, ctrl_backslash, opt_grave, ctrl_space,\n");
    printf("                                   ctrl_opt_space, cmd_space, cmd_grave, ctrl_letter_k,\n");
    printf("                                   f12_bare\n");
    printf("  --vk <uint>                      Override macOS Carbon virtual key code (0..255)\n");
    printf("  --carbon-mods <uint>             Override Carbon modifier mask (4096=Ctrl, 2048=Opt, 512=Shift, 256=Cmd)\n");
    printf("  --no-auto-hide                   Keep visor pinned when clicking another window\n");
    printf("  --wezterm-bin <path>             Path to wezterm-gui executable\n");
    printf("  --wezterm-config <path>          Path to wezterm-quick.lua\n");
    printf("  --wezterm-class <class>          Isolated window class (default: org.wezfurlong.wezterm.quick)\n");
    printf("  --bundle-id <id>                 Target CFBundleIdentifier for --backend app\n");
    printf("  --exec <cmd>                     Shell command for --backend command\n");
    printf("  --self-test                      Run deterministic state-machine & path self-tests and exit\n");
    printf("  -h, --help                       Show this help message\n");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *execPath = resolve_executable_path(argc > 0 ? argv[0] : NULL);

        TerminalO1Controller *ctrl = [[TerminalO1Controller alloc] init];
        ctrl.weztermBin = default_wezterm_binary();
        ctrl.weztermConfig = default_wezterm_config_relative_to_exec(execPath);

        bool selfTestMode = false;

        for (int i = 1; i < argc; i++) {
            const char *arg = argv[i];
            if (strcmp(arg, "-h") == 0 || strcmp(arg, "--help") == 0) {
                print_usage(argv[0]);
                return 0;
            } else if (strcmp(arg, "--self-test") == 0) {
                selfTestMode = true;
            } else if (strcmp(arg, "--no-auto-hide") == 0) {
                ctrl.autoHide = NO;
            } else if (strcmp(arg, "--backend") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                const char *b = argv[++i];
                if (strcmp(b, "wezterm") == 0) {
                    ctrl.backend = BACKEND_WEZTERM;
                } else if (strcmp(b, "app") == 0) {
                    ctrl.backend = BACKEND_APP_BUNDLE;
                } else if (strcmp(b, "command") == 0) {
                    ctrl.backend = BACKEND_COMMAND;
                } else {
                    fprintf(stderr, "Unknown backend: %s\n", b);
                    return 2;
                }
            } else if (strcmp(arg, "--chord") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                const char *c = argv[++i];
                const O1ChordEntry *entry = o1_lookup_chord(c);
                if (!entry) {
                    fprintf(stderr, "Unknown chord identifier: %s\n", c);
                    return 2;
                }
                ctrl.vkCode = entry->vk_code;
                ctrl.carbonMods = entry->carbon_mods;
                ctrl.chordLabel = [NSString stringWithUTF8String:entry->label];
            } else if (strcmp(arg, "--vk") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                const char *rawVk = argv[++i];
                UInt32 vk = 0;
                if (!parse_u32_strict(rawVk, 0xFFU, &vk)) {
                    fprintf(stderr, "Invalid --vk value (expected 0..255): %s\n", rawVk);
                    return 2;
                }
                ctrl.vkCode = vk;
                ctrl.chordLabel = [NSString stringWithFormat:@"Custom(vk=%u,mods=%u)", ctrl.vkCode, ctrl.carbonMods];
            } else if (strcmp(arg, "--carbon-mods") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                const char *rawMods = argv[++i];
                UInt32 mods = 0;
                if (!parse_u32_strict(rawMods, UINT32_MAX, &mods)) {
                    fprintf(stderr, "Invalid --carbon-mods value (expected uint32): %s\n", rawMods);
                    return 2;
                }
                ctrl.carbonMods = mods;
                ctrl.chordLabel = [NSString stringWithFormat:@"Custom(vk=%u,mods=%u)", ctrl.vkCode, ctrl.carbonMods];
            } else if (strcmp(arg, "--wezterm-bin") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                NSString *binPath = decode_fs_arg(argv[++i]);
                if (binPath.length == 0) {
                    fprintf(stderr, "Invalid --wezterm-bin path\n");
                    return 2;
                }
                ctrl.weztermBin = binPath;
            } else if (strcmp(arg, "--wezterm-config") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                const char *rawCfg = argv[++i];
                NSString *cfgPath = decode_fs_arg(rawCfg);
                if (cfgPath.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:cfgPath]) {
                    fprintf(stderr, "WezTerm config file does not exist: %s\n", rawCfg);
                    return 2;
                }
                ctrl.weztermConfig = cfgPath;
            } else if (strcmp(arg, "--wezterm-class") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                NSString *cls = [NSString stringWithUTF8String:argv[++i]];
                if (cls.length == 0) {
                    fprintf(stderr, "Invalid --wezterm-class value\n");
                    return 2;
                }
                ctrl.weztermClass = cls;
            } else if (strcmp(arg, "--bundle-id") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                NSString *bundleId = [NSString stringWithUTF8String:argv[++i]];
                if (bundleId.length == 0) {
                    fprintf(stderr, "Invalid --bundle-id value\n");
                    return 2;
                }
                ctrl.targetBundleId = bundleId;
            } else if (strcmp(arg, "--exec") == 0) {
                if (i + 1 >= argc) {
                    fprintf(stderr, "Missing argument for %s\n", arg);
                    return 2;
                }
                NSString *cmd = [NSString stringWithUTF8String:argv[++i]];
                if (cmd.length == 0) {
                    fprintf(stderr, "Invalid --exec command\n");
                    return 2;
                }
                ctrl.customCommand = cmd;
            } else {
                fprintf(stderr, "Unrecognized argument: %s\n", arg);
                print_usage(argv[0]);
                return 2;
            }
        }

        if (ctrl.backend == BACKEND_APP_BUNDLE && ctrl.targetBundleId.length == 0) {
            fprintf(stderr, "Error: --backend app requires --bundle-id <CFBundleIdentifier>\n");
            return 2;
        }
        if (ctrl.backend == BACKEND_COMMAND && ctrl.customCommand.length == 0) {
            fprintf(stderr, "Error: --backend command requires --exec <command>\n");
            return 2;
        }

        if (selfTestMode) {
            return run_self_test(execPath);
        }

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        app.delegate = ctrl;

        if (![ctrl registerCarbonHotKey]) {
            return 1;
        }

        signal(SIGINT, SIG_IGN);
        signal(SIGTERM, SIG_IGN);
        ctrl.sigIntSrc =
            dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(ctrl.sigIntSrc, ^{
            [ctrl shutdownCleanly];
            exit(0);
        });
        dispatch_resume(ctrl.sigIntSrc);

        ctrl.sigTermSrc =
            dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(ctrl.sigTermSrc, ^{
            [ctrl shutdownCleanly];
            exit(0);
        });
        dispatch_resume(ctrl.sigTermSrc);

        fprintf(
            stdout,
            "[terminal-o1] Listening globally on Carbon HotKey '%s' (vk=%u, carbonMods=%u, autoHide=%s)\n",
            ctrl.chordLabel.UTF8String,
            (unsigned)ctrl.vkCode,
            (unsigned)ctrl.carbonMods,
            ctrl.autoHide ? "true" : "false"
        );
        fflush(stdout);

        [app run];
        return 0;
    }
}
