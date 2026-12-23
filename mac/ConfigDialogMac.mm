// PythonScript.macos — ConfigDialogMac.mm
// "Python Script Configuration" (see ConfigDialogMac.h). Programmatic
// AppKit, modeled on the Windows dialog: a Machine/User scripts browser, the
// "Menu items" and "Toolbar icons" lists, initialisation mode and console
// options. The Windows-only "Prefer installed Python 2.7" checkbox is
// deliberately absent (the macOS build always runs its bundled runtime).

#include "stdafx.h"

#import <Cocoa/Cocoa.h>

#include "ConfigDialogMac.h"
#include "ConfigFile.h"
#include "MenuManager.h"

// COLORREF (0x00BBGGRR) <-> NSColor, sRGB both ways (house rule).
static NSColor *colorFromColorref(int c) {
    return [NSColor colorWithSRGBRed:((c) & 0xFF) / 255.0
                               green:((c >> 8) & 0xFF) / 255.0
                                blue:((c >> 16) & 0xFF) / 255.0
                               alpha:1.0];
}
static int colorrefFromColor(NSColor *color) {
    NSColor *srgb = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    int r = (int)lround(srgb.redComponent * 255.0);
    int g = (int)lround(srgb.greenComponent * 255.0);
    int b = (int)lround(srgb.blueComponent * 255.0);
    return r | (g << 8) | (b << 16);
}

@interface PSConfigController : NSWindowController <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSSegmentedControl *sourceSwitch;   // Machine / User
@property (nonatomic, strong) NSTableView *scriptsTable;          // flattened script list
@property (nonatomic, strong) NSTableView *menuTable;
@property (nonatomic, strong) NSTableView *toolbarTable;
@property (nonatomic, strong) NSPopUpButton *startupModeCombo;
@property (nonatomic, strong) NSButton *openConsoleCheck;
@property (nonatomic, strong) NSButton *extraLineCheck;
@property (nonatomic, strong) NSButton *colorizeCheck;
@property (nonatomic, strong) NSColorWell *colorizeWell;
@property (nonatomic, strong) NSButton *errorColorCheck;
@property (nonatomic, strong) NSColorWell *errorColorWell;
@property (nonatomic, strong) NSButton *disableWarningCheck;

@property (nonatomic, strong) NSMutableArray<NSString *> *scripts;        // full paths (current source)
@property (nonatomic, strong) NSMutableArray<NSString *> *scriptTitles;   // relative display
@property (nonatomic, strong) NSMutableArray<NSString *> *menuItems;      // full paths
@property (nonatomic, strong) NSMutableArray<NSString *> *toolbarScripts; // full paths
@property (nonatomic, strong) NSMutableArray<NSString *> *toolbarIcons;   // icon path or ""
@end

@implementation PSConfigController

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 640, 620)
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    window.title = @"Python Script Configuration";
    self = [super initWithWindow:window];
    if (!self) return nil;

    _scripts = [NSMutableArray array];
    _scriptTitles = [NSMutableArray array];
    _menuItems = [NSMutableArray array];
    _toolbarScripts = [NSMutableArray array];
    _toolbarIcons = [NSMutableArray array];

    [self buildUI];
    [self loadFromConfig];
    [window center];
    return self;
}

- (NSTableView *)makeListInScroll:(NSScrollView **)scrollOut {
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    col.resizingMask = NSTableColumnAutoresizingMask;
    [table addTableColumn:col];
    table.headerView = nil;
    table.dataSource = self;
    table.delegate = self;
    table.allowsMultipleSelection = NO;
    table.usesAlternatingRowBackgroundColors = YES;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    col.width = 560;
    *scrollOut = scroll;
    return table;
}

- (void)buildUI {
    NSView *content = self.window.contentView;
    CGFloat pad = 16;

    // Scripts source switch + list
    NSTextField *scriptsLabel = [NSTextField labelWithString:@"Scripts"];
    _sourceSwitch = [NSSegmentedControl segmentedControlWithLabels:@[ @"Machine Scripts", @"User Scripts" ]
                                                      trackingMode:NSSegmentSwitchTrackingSelectOne
                                                            target:self action:@selector(sourceChanged:)];
    _sourceSwitch.selectedSegment = 1;

    NSScrollView *scriptsScroll;
    _scriptsTable = [self makeListInScroll:&scriptsScroll];
    _scriptsTable.target = self;
    _scriptsTable.doubleAction = @selector(addMenuItem:);

    NSButton *addMenuBtn = [NSButton buttonWithTitle:@"Add" target:self action:@selector(addMenuItem:)];
    NSButton *removeMenuBtn = [NSButton buttonWithTitle:@"Remove" target:self action:@selector(removeMenuItem:)];
    NSButton *addTbBtn = [NSButton buttonWithTitle:@"Add" target:self action:@selector(addToolbarItem:)];
    NSButton *removeTbBtn = [NSButton buttonWithTitle:@"Remove" target:self action:@selector(removeToolbarItem:)];
    NSButton *setIconBtn = [NSButton buttonWithTitle:@"Set Icon…" target:self action:@selector(setToolbarIcon:)];

    NSTextField *menuLabel = [NSTextField labelWithString:@"Menu items"];
    NSTextField *tbLabel = [NSTextField labelWithString:@"Toolbar icons"];
    NSScrollView *menuScroll, *tbScroll;
    _menuTable = [self makeListInScroll:&menuScroll];
    _toolbarTable = [self makeListInScroll:&tbScroll];

    NSTextField *initLabel = [NSTextField labelWithString:@"Initialisation:"];
    _startupModeCombo = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [_startupModeCombo addItemsWithTitles:@[ @"LAZY", @"ATSTARTUP" ]];
    NSTextField *initHelp = [NSTextField wrappingLabelWithString:
        @"Lazy initialisation starts Python when it is first used. Use ATSTARTUP "
        @"if you want your startup.py scripts to run as soon as Nextpad++ starts."];
    initHelp.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    initHelp.textColor = [NSColor secondaryLabelColor];

    _openConsoleCheck = [NSButton checkboxWithTitle:@"Automatically open console on error (no restart required)"
                                             target:nil action:nil];
    _extraLineCheck = [NSButton checkboxWithTitle:@"Add an additional end of line character for run statements and error messages to the console"
                                           target:nil action:nil];
    _colorizeCheck = [NSButton checkboxWithTitle:@"Color output from run statements differently"
                                          target:nil action:nil];
    _colorizeWell = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    _errorColorCheck = [NSButton checkboxWithTitle:@"Color console errors differently"
                                            target:nil action:nil];
    _errorColorWell = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    _disableWarningCheck = [NSButton checkboxWithTitle:@"DISABLE another script is running popup warning"
                                                target:nil action:nil];

    NSButton *okBtn = [NSButton buttonWithTitle:@"OK" target:self action:@selector(okClicked:)];
    okBtn.keyEquivalent = @"\r";
    NSButton *cancelBtn = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancelClicked:)];
    cancelBtn.keyEquivalent = @"\033";

    NSArray *views = @[ scriptsLabel, _sourceSwitch, scriptsScroll,
                        addMenuBtn, removeMenuBtn, addTbBtn, removeTbBtn, setIconBtn,
                        menuLabel, tbLabel, menuScroll, tbScroll,
                        initLabel, _startupModeCombo, initHelp,
                        _openConsoleCheck, _extraLineCheck,
                        _colorizeCheck, _colorizeWell, _errorColorCheck, _errorColorWell,
                        _disableWarningCheck, okBtn, cancelBtn ];
    for (NSView *v in views) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:v];
    }

    NSDictionary *m = @{ @"pad": @(pad) };
    (void)m;
    [NSLayoutConstraint activateConstraints:@[
        [scriptsLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:pad],
        [scriptsLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [_sourceSwitch.centerYAnchor constraintEqualToAnchor:scriptsLabel.centerYAnchor],
        [_sourceSwitch.leadingAnchor constraintEqualToAnchor:scriptsLabel.trailingAnchor constant:12],

        [scriptsScroll.topAnchor constraintEqualToAnchor:scriptsLabel.bottomAnchor constant:8],
        [scriptsScroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [scriptsScroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-pad],
        [scriptsScroll.heightAnchor constraintEqualToConstant:150],

        [addMenuBtn.topAnchor constraintEqualToAnchor:scriptsScroll.bottomAnchor constant:8],
        [addMenuBtn.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [removeMenuBtn.centerYAnchor constraintEqualToAnchor:addMenuBtn.centerYAnchor],
        [removeMenuBtn.leadingAnchor constraintEqualToAnchor:addMenuBtn.trailingAnchor constant:8],

        [setIconBtn.centerYAnchor constraintEqualToAnchor:addMenuBtn.centerYAnchor],
        [setIconBtn.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-pad],
        [removeTbBtn.centerYAnchor constraintEqualToAnchor:addMenuBtn.centerYAnchor],
        [removeTbBtn.trailingAnchor constraintEqualToAnchor:setIconBtn.leadingAnchor constant:-8],
        [addTbBtn.centerYAnchor constraintEqualToAnchor:addMenuBtn.centerYAnchor],
        [addTbBtn.trailingAnchor constraintEqualToAnchor:removeTbBtn.leadingAnchor constant:-8],

        [menuLabel.topAnchor constraintEqualToAnchor:addMenuBtn.bottomAnchor constant:8],
        [menuLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [tbLabel.topAnchor constraintEqualToAnchor:menuLabel.topAnchor],
        [tbLabel.leadingAnchor constraintEqualToAnchor:tbScroll.leadingAnchor],

        [menuScroll.topAnchor constraintEqualToAnchor:menuLabel.bottomAnchor constant:4],
        [menuScroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [menuScroll.widthAnchor constraintEqualToConstant:295],
        [menuScroll.heightAnchor constraintEqualToConstant:130],
        [tbScroll.topAnchor constraintEqualToAnchor:menuScroll.topAnchor],
        [tbScroll.leadingAnchor constraintEqualToAnchor:menuScroll.trailingAnchor constant:18],
        [tbScroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-pad],
        [tbScroll.heightAnchor constraintEqualToAnchor:menuScroll.heightAnchor],

        [initLabel.topAnchor constraintEqualToAnchor:menuScroll.bottomAnchor constant:14],
        [initLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [_startupModeCombo.centerYAnchor constraintEqualToAnchor:initLabel.centerYAnchor],
        [_startupModeCombo.leadingAnchor constraintEqualToAnchor:initLabel.trailingAnchor constant:8],
        [_startupModeCombo.widthAnchor constraintEqualToConstant:140],
        [initHelp.topAnchor constraintEqualToAnchor:initLabel.topAnchor],
        [initHelp.leadingAnchor constraintEqualToAnchor:_startupModeCombo.trailingAnchor constant:12],
        [initHelp.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-pad],

        [_openConsoleCheck.topAnchor constraintEqualToAnchor:initHelp.bottomAnchor constant:14],
        [_openConsoleCheck.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [_extraLineCheck.topAnchor constraintEqualToAnchor:_openConsoleCheck.bottomAnchor constant:8],
        [_extraLineCheck.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [_extraLineCheck.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-pad],

        [_colorizeCheck.topAnchor constraintEqualToAnchor:_extraLineCheck.bottomAnchor constant:8],
        [_colorizeCheck.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [_colorizeWell.centerYAnchor constraintEqualToAnchor:_colorizeCheck.centerYAnchor],
        [_colorizeWell.leadingAnchor constraintEqualToAnchor:_colorizeCheck.trailingAnchor constant:12],
        [_colorizeWell.widthAnchor constraintEqualToConstant:44],
        [_colorizeWell.heightAnchor constraintEqualToConstant:22],

        [_errorColorCheck.topAnchor constraintEqualToAnchor:_colorizeCheck.bottomAnchor constant:8],
        [_errorColorCheck.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],
        [_errorColorWell.centerYAnchor constraintEqualToAnchor:_errorColorCheck.centerYAnchor],
        [_errorColorWell.leadingAnchor constraintEqualToAnchor:_errorColorCheck.trailingAnchor constant:12],
        [_errorColorWell.widthAnchor constraintEqualToConstant:44],
        [_errorColorWell.heightAnchor constraintEqualToConstant:22],

        [_disableWarningCheck.topAnchor constraintEqualToAnchor:_errorColorCheck.bottomAnchor constant:8],
        [_disableWarningCheck.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:pad],

        [okBtn.topAnchor constraintEqualToAnchor:_disableWarningCheck.bottomAnchor constant:16],
        [okBtn.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-pad],
        [okBtn.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-pad],
        [okBtn.widthAnchor constraintGreaterThanOrEqualToConstant:80],
        [cancelBtn.centerYAnchor constraintEqualToAnchor:okBtn.centerYAnchor],
        [cancelBtn.trailingAnchor constraintEqualToAnchor:okBtn.leadingAnchor constant:-8],
        [cancelBtn.widthAnchor constraintGreaterThanOrEqualToConstant:80],
    ]];
}

// ── Data ────────────────────────────────────────────────────────────────────

- (void)loadFromConfig {
    ConfigFile *config = ConfigFile::getInstance();
    if (!config) return;

    [self.menuItems removeAllObjects];
    for (const auto &item : config->getMenuItems())
        [self.menuItems addObject:[NSString stringWithUTF8String:item.c_str()] ?: @""];

    [self.toolbarScripts removeAllObjects];
    [self.toolbarIcons removeAllObjects];
    for (const auto &item : config->getToolbarItems()) {
        [self.toolbarScripts addObject:[NSString stringWithUTF8String:item.first.c_str()] ?: @""];
        [self.toolbarIcons addObject:[NSString stringWithUTF8String:item.second.second.c_str()] ?: @""];
    }

    tstring startup = config->getSetting(_T("STARTUP"));
    [self.startupModeCombo selectItemWithTitle:(startup == _T("ATSTARTUP") ? @"ATSTARTUP" : @"LAZY")];
    self.openConsoleCheck.state = (config->getSetting(_T("OPENCONSOLEONERROR")) == _T("1")) ? NSControlStateValueOn : NSControlStateValueOff;
    self.extraLineCheck.state = (config->getSetting(_T("ADDEXTRALINETOOUTPUT")) == _T("1")) ? NSControlStateValueOn : NSControlStateValueOff;
    self.disableWarningCheck.state = (config->getSetting(_T("DISABLEPOPUPWARNING")) == _T("1")) ? NSControlStateValueOn : NSControlStateValueOff;

    tstring colorize = config->getSetting(_T("COLORIZEOUTPUT"));
    bool colorOn = !colorize.empty() && colorize != _T("-1");
    self.colorizeCheck.state = colorOn ? NSControlStateValueOn : NSControlStateValueOff;
    self.colorizeWell.color = colorFromColorref(colorOn ? atoi(colorize.c_str()) : 0x008000);

    tstring errColor = config->getSetting(_T("CUSTOMCONSOLEERRORCOLOR"));
    bool errOn = !errColor.empty() && errColor != _T("-1");
    self.errorColorCheck.state = errOn ? NSControlStateValueOn : NSControlStateValueOff;
    self.errorColorWell.color = colorFromColorref(errOn ? atoi(errColor.c_str()) : 0x0000FF);

    [self reloadScripts];
    [self.menuTable reloadData];
    [self.toolbarTable reloadData];
}

- (void)reloadScripts {
    [self.scripts removeAllObjects];
    [self.scriptTitles removeAllObjects];
    ConfigFile *config = ConfigFile::getInstance();
    if (!config) return;
    tstring dir = (self.sourceSwitch.selectedSegment == 0)
        ? config->getMachineScriptsDir() : config->getUserScriptsDir();
    NSString *base = [NSString stringWithUTF8String:dir.c_str()] ?: @"";
    NSDirectoryEnumerator *en = [[NSFileManager defaultManager] enumeratorAtPath:base];
    for (NSString *rel in en) {
        if ([rel.lastPathComponent hasPrefix:@"."]) continue;
        if (![rel.pathExtension.lowercaseString isEqualToString:@"py"]) continue;
        [self.scripts addObject:[base stringByAppendingPathComponent:rel]];
        [self.scriptTitles addObject:rel];
    }
    [self.scriptsTable reloadData];
}

// ── Table plumbing ──────────────────────────────────────────────────────────

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv {
    if (tv == self.scriptsTable) return (NSInteger)self.scriptTitles.count;
    if (tv == self.menuTable) return (NSInteger)self.menuItems.count;
    if (tv == self.toolbarTable) return (NSInteger)self.toolbarScripts.count;
    return 0;
}

- (NSView *)tableView:(NSTableView *)tv viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    NSTextField *label = [tv makeViewWithIdentifier:@"cell" owner:self];
    if (!label) {
        label = [NSTextField labelWithString:@""];
        label.identifier = @"cell";
        label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    }
    NSString *text = @"";
    if (tv == self.scriptsTable && row < (NSInteger)self.scriptTitles.count)
        text = self.scriptTitles[(NSUInteger)row];
    else if (tv == self.menuTable && row < (NSInteger)self.menuItems.count)
        text = self.menuItems[(NSUInteger)row].lastPathComponent;
    else if (tv == self.toolbarTable && row < (NSInteger)self.toolbarScripts.count) {
        NSString *icon = self.toolbarIcons[(NSUInteger)row];
        text = icon.length
            ? [NSString stringWithFormat:@"%@  —  %@", self.toolbarScripts[(NSUInteger)row].lastPathComponent, icon.lastPathComponent]
            : self.toolbarScripts[(NSUInteger)row].lastPathComponent;
    }
    label.stringValue = text;
    label.toolTip = text;
    return label;
}

// ── Actions ─────────────────────────────────────────────────────────────────

- (void)sourceChanged:(id)sender { [self reloadScripts]; }

- (NSString *)selectedScript {
    NSInteger row = self.scriptsTable.selectedRow;
    if (row < 0 || row >= (NSInteger)self.scripts.count) return nil;
    return self.scripts[(NSUInteger)row];
}

- (void)addMenuItem:(id)sender {
    NSString *script = [self selectedScript];
    if (!script) return;
    [self.menuItems addObject:script];
    [self.menuTable reloadData];
}

- (void)removeMenuItem:(id)sender {
    NSInteger row = self.menuTable.selectedRow;
    if (row < 0 || row >= (NSInteger)self.menuItems.count) return;
    [self.menuItems removeObjectAtIndex:(NSUInteger)row];
    [self.menuTable reloadData];
}

- (void)addToolbarItem:(id)sender {
    NSString *script = [self selectedScript];
    if (!script) return;
    [self.toolbarScripts addObject:script];
    [self.toolbarIcons addObject:@""];
    [self.toolbarTable reloadData];
}

- (void)removeToolbarItem:(id)sender {
    NSInteger row = self.toolbarTable.selectedRow;
    if (row < 0 || row >= (NSInteger)self.toolbarScripts.count) return;
    [self.toolbarScripts removeObjectAtIndex:(NSUInteger)row];
    [self.toolbarIcons removeObjectAtIndex:(NSUInteger)row];
    [self.toolbarTable reloadData];
}

- (void)setToolbarIcon:(id)sender {
    NSInteger row = self.toolbarTable.selectedRow;
    if (row < 0 || row >= (NSInteger)self.toolbarScripts.count) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"Choose a toolbar icon (PNG)";
    panel.allowedFileTypes = @[ @"png" ];
    panel.allowsMultipleSelection = NO;
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        self.toolbarIcons[(NSUInteger)row] = panel.URL.path;
        [self.toolbarTable reloadData];
    }
}

- (void)okClicked:(id)sender {
    ConfigFile *config = ConfigFile::getInstance();
    if (config) {
        config->clearItems();
        for (NSString *item in self.menuItems)
            config->addMenuItem(item.UTF8String);
        for (NSUInteger i = 0; i < self.toolbarScripts.count; ++i)
            config->addToolbarItem(self.toolbarScripts[i].UTF8String, self.toolbarIcons[i].UTF8String);

        config->setSetting(_T("STARTUP"),
            [self.startupModeCombo.titleOfSelectedItem isEqualToString:@"ATSTARTUP"] ? _T("ATSTARTUP") : _T("LAZY"));
        config->setSetting(_T("OPENCONSOLEONERROR"), self.openConsoleCheck.state == NSControlStateValueOn ? _T("1") : _T("0"));
        config->setSetting(_T("ADDEXTRALINETOOUTPUT"), self.extraLineCheck.state == NSControlStateValueOn ? _T("1") : _T("0"));
        config->setSetting(_T("DISABLEPOPUPWARNING"), self.disableWarningCheck.state == NSControlStateValueOn ? _T("1") : _T("0"));

        char buf[32];
        if (self.colorizeCheck.state == NSControlStateValueOn) {
            snprintf(buf, sizeof(buf), "%d", colorrefFromColor(self.colorizeWell.color));
            config->setSetting(_T("COLORIZEOUTPUT"), buf);
        } else {
            config->setSetting(_T("COLORIZEOUTPUT"), _T("-1"));
        }
        if (self.errorColorCheck.state == NSControlStateValueOn) {
            snprintf(buf, sizeof(buf), "%d", colorrefFromColor(self.errorColorWell.color));
            config->setSetting(_T("CUSTOMCONSOLEERRORCOLOR"), buf);
        } else {
            config->setSetting(_T("CUSTOMCONSOLEERRORCOLOR"), _T("-1"));
        }

        config->save();

        MenuManager *mm = MenuManager::getInstance();
        if (mm) mm->reconfigure();
    }
    [self close];
}

- (void)cancelClicked:(id)sender {
    ConfigFile *config = ConfigFile::getInstance();
    if (config) config->refresh();   // drop any in-memory edits
    [self close];
}

@end

static PSConfigController *sController = nil;

void psConfigDialogShow()
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!sController)
            sController = [[PSConfigController alloc] init];
        else
            [sController loadFromConfig];
        [sController showWindow:nil];
        [sController.window makeKeyAndOrderFront:nil];
    });
}
