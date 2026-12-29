#import "OTVStatusBar.h"
#import <oak/TextMateResponderActions.h>
#import <OakAppKit/src/OakAppKit.h>
#import <OakAppKit/src/NSImage Additions.h>
#import <OakAppKit/src/NSMenuItem Additions.h>
#import <OakAppKit/src/OakUIConstructionFunctions.h>
#import <OakFoundation/src/NSString Additions.h>
#import <MenuBuilder/src/MenuBuilder.h>
#import <bundles/src/bundles.h>
#import <text/src/my_ctype.h>
#import <ns/src/ns.h>

static NSTextField* OakCreateTextField (NSString* label)
{
	NSTextField* res = [[NSTextField alloc] initWithFrame:NSZeroRect];
	[res setBordered:NO];
	[res setEditable:NO];
	[res setSelectable:NO];
	[res setBezeled:NO];
	[res setDrawsBackground:NO];
	[res setFont:OakStatusBarFont()];
	[res setStringValue:label];
	[res setAlignment:NSTextAlignmentRight];
	[[res cell] setLineBreakMode:NSLineBreakByTruncatingMiddle];

	// This is to match the other controls in the status bar
	if(@available(macOS 10.14, *))
		res.textColor = NSColor.secondaryLabelColor;

	return res;
}

static NSPopUpButton* OakCreateStatusBarPopUpButton (NSString* initialItemTitle = nil, NSString* accessibilityLabel = nil)
{
	NSPopUpButton* res = OakCreatePopUpButton(NO, initialItemTitle);
	res.font     = OakStatusBarFont();
	res.bordered = NO;
	res.accessibilityLabel = accessibilityLabel;
	return res;
}

static NSButton* OakCreateImageToggleButton (NSImage* image, NSString* accessibilityLabel)
{
	NSButton* res = [NSButton new];
	res.accessibilityLabel = accessibilityLabel;
	[res setButtonType:NSButtonTypeToggle];
	[res setBordered:NO];
	[res setImage:image];
	[res setImagePosition:NSImageOnly];
	return res;
}

@interface OTVStatusBar () <NSMenuDelegate>
@property (nonatomic) CGFloat recordingTime;
@property (nonatomic) NSTimer* recordingTimer;

@property (nonatomic) NSTextField*   selectionField;
@property (nonatomic) NSPopUpButton* grammarPopUp;
@property (nonatomic) NSPopUpButton* tabSizePopUp;
@property (nonatomic) NSPopUpButton* bundleItemsPopUp;
@property (nonatomic) NSPopUpButton* symbolPopUp;
@property (nonatomic) NSButton*      macroRecordingButton;
@property (nonatomic) NSButton*      navigationBackButton;
@property (nonatomic) NSButton*      navigationForwardButton;
@end

@implementation OTVStatusBar
- (id)initWithFrame:(NSRect)aRect
{
	if(self = [super initWithFrame:aRect])
	{
		NSImage* recordMacroImage = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect dstRect){
			[NSColor.systemRedColor set];
			[[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(dstRect, 2, 2)] fill];
			return YES;
		}];

#if !GNUSTEP
		self.wantsLayer   = YES;
		self.material     = NSVisualEffectMaterialTitlebar;
		self.blendingMode = NSVisualEffectBlendingModeWithinWindow;
		self.state        = NSVisualEffectStateFollowsWindowActiveState;
#endif

		self.selectionField               = OakCreateTextField(@"1:1");
		self.grammarPopUp                 = OakCreateStatusBarPopUpButton(@"", @"Grammar");
		self.tabSizePopUp                 = OakCreateStatusBarPopUpButton();
		self.tabSizePopUp.pullsDown       = YES;
		self.bundleItemsPopUp             = OakCreateStatusBarPopUpButton(nil, @"Bundle Item");
		self.symbolPopUp                  = OakCreateStatusBarPopUpButton(@"", @"Symbol");
		self.macroRecordingButton         = OakCreateImageToggleButton(recordMacroImage, @"Record a macro");
		self.macroRecordingButton.action  = @selector(toggleMacroRecording:);
		self.macroRecordingButton.toolTip = @"Click to start recording a macro";
		self.navigationBackButton         = [NSButton new];
		self.navigationBackButton.buttonType = NSButtonTypeMomentaryChange;
		self.navigationBackButton.bordered   = NO;
		self.navigationBackButton.image      = [NSImage imageNamed:NSImageNameGoLeftTemplate];
		self.navigationBackButton.imagePosition = NSImageOnly;
		self.navigationBackButton.action     = @selector(goBackInNavigationHistory:);
		self.navigationBackButton.toolTip    = @"Go Back in Navigation History";
		self.navigationBackButton.accessibilityLabel = self.navigationBackButton.toolTip;
		self.navigationBackButton.enabled    = NO;
		self.navigationForwardButton         = [NSButton new];
		self.navigationForwardButton.buttonType = NSButtonTypeMomentaryChange;
		self.navigationForwardButton.bordered   = NO;
		self.navigationForwardButton.image      = [NSImage imageNamed:NSImageNameGoRightTemplate];
		self.navigationForwardButton.imagePosition = NSImageOnly;
		self.navigationForwardButton.action     = @selector(goForwardInNavigationHistory:);
		self.navigationForwardButton.toolTip    = @"Go Forward in Navigation History";
		self.navigationForwardButton.accessibilityLabel = self.navigationForwardButton.toolTip;
		self.navigationForwardButton.enabled    = NO;

		NSFontDescriptor* descriptor = [self.selectionField.font.fontDescriptor fontDescriptorByAddingAttributes:@{
			NSFontFeatureSettingsAttribute: @[ @{ NSFontFeatureTypeIdentifierKey: @(kNumberSpacingType), NSFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector) } ]
		}];
		self.selectionField.font = [NSFont fontWithDescriptor:descriptor size:0];

		[self setupTabSizeMenu:self];

		// ===========================
		// = Wrap/Clip Bundles PopUp =
		// ===========================

		NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
		item.image = [NSImage imageNamed:NSImageNameActionTemplate];
		[[self.bundleItemsPopUp cell] setUsesItemFromMenu:NO];
		[[self.bundleItemsPopUp cell] setMenuItem:item];

		// ==========
		// = Layout =
		// ==========

		// The controls in a row, the symbol pop-up taking the room left. On
		// GNUstep the theme shows the stack view as a GtkBox, which lays them
		// out at GTK's natural sizes.
		NSTextField* line = OakCreateTextField(@"Line:");
		NSView* navigationDivider = OakCreateNSBoxSeparator();
		NSView* dividerOne        = OakCreateNSBoxSeparator();
		NSView* dividerTwo        = OakCreateNSBoxSeparator();
		NSView* dividerThree      = OakCreateNSBoxSeparator();
		NSView* dividerFour       = OakCreateNSBoxSeparator();
		NSView* dividerFive       = OakCreateNSBoxSeparator();

#if GNUSTEP
		NSView* items = self.bundleItemsPopUp;
#else
		// The action pop-up keeps its width, with its arrow at the trailing edge.
		NSView* items = [NSView new];
		OakAddAutoLayoutViewsToSuperview(@[ self.bundleItemsPopUp ], items);
		[items addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:[popup]|" options:0 metrics:nil views:@{ @"popup": self.bundleItemsPopUp }]];
		[items addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[popup]|" options:0 metrics:nil views:@{ @"popup": self.bundleItemsPopUp }]];
#endif

		NSStackView* stack = [NSStackView stackViewWithViews:@[
			self.navigationBackButton, self.navigationForwardButton, navigationDivider,
			line, self.selectionField, dividerOne,
			self.grammarPopUp, dividerTwo,
			self.tabSizePopUp, dividerThree,
			items, dividerFour,
			self.symbolPopUp, dividerFive,
			self.macroRecordingButton,
		]];
		stack.orientation  = NSUserInterfaceLayoutOrientationHorizontal;
		stack.alignment    = NSLayoutAttributeCenterY;
		stack.distribution = NSStackViewDistributionFill;

		[self.selectionField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
		[self.selectionField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow+2 forOrientation:NSLayoutConstraintOrientationHorizontal];
		[[self.selectionField cell] setLineBreakMode:NSLineBreakByTruncatingTail];
		[self.grammarPopUp setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow+1 forOrientation:NSLayoutConstraintOrientationHorizontal];
		[self.symbolPopUp setContentHuggingPriority:NSLayoutPriorityDefaultLow-1 forOrientation:NSLayoutConstraintOrientationHorizontal];
		[self.symbolPopUp setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow-1 forOrientation:NSLayoutConstraintOrientationHorizontal];

#if GNUSTEP
		stack.spacing    = 4;
		stack.edgeInsets = NSEdgeInsetsMake(2, 4, 2, 4);
		// The divider above the bar, as the file browser's above its buttons;
		// the bar keeps GTK's natural height.
		NSView* topDivider = OakCreateNSBoxSeparator();
		OakAddAutoLayoutViewsToSuperview(@[ stack, topDivider ], self);
		NSDictionary* views = NSDictionaryOfVariableBindings(stack, topDivider);
		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[stack]|" options:0 metrics:nil views:views]];
		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[topDivider]|" options:0 metrics:nil views:views]];
		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[topDivider(==1)][stack]|" options:0 metrics:nil views:views]];
#else
		stack.spacing    = 2;
		stack.edgeInsets = NSEdgeInsetsMake(0, 3, 0, 7);
		[stack setCustomSpacing:8 afterView:navigationDivider];
		[stack setCustomSpacing:8 afterView:line];
		[stack setCustomSpacing:8 afterView:self.selectionField];
		[stack setCustomSpacing:5 afterView:self.grammarPopUp];
		[stack setCustomSpacing:4 afterView:self.tabSizePopUp];
		[stack setCustomSpacing:5 afterView:dividerThree];
		[stack setCustomSpacing:4 afterView:items];
		[stack setCustomSpacing:5 afterView:self.symbolPopUp];
		[stack setCustomSpacing:6 afterView:dividerFive];

		NSView* topDivider = OakCreateNSBoxSeparator();
		OakAddAutoLayoutViewsToSuperview(@[ stack, topDivider ], self);
		NSDictionary* views = NSDictionaryOfVariableBindings(stack, topDivider);
		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[stack]|" options:0 metrics:nil views:views]];
		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[stack(==25)]|" options:0 metrics:nil views:views]];
		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[topDivider]|" options:0 metrics:nil views:views]];
		[self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[topDivider(==1)]" options:0 metrics:nil views:views]];

		// AppKit's sizes: the navigation buttons and the action pop-up keep
		// theirs, the separators are short vertical lines.
		[self.navigationBackButton.widthAnchor constraintEqualToConstant:22].active = YES;
		[self.navigationForwardButton.widthAnchor constraintEqualToConstant:22].active = YES;
		[items.widthAnchor constraintEqualToConstant:31].active = YES;
		for(NSView* divider in @[ navigationDivider, dividerOne, dividerTwo, dividerThree, dividerFour, dividerFive ])
		{
			[divider.widthAnchor constraintEqualToConstant:1].active = YES;
			[divider.heightAnchor constraintEqualToConstant:15].active = YES;
		}
		NSDictionary* sized = @{ @"selection": self.selectionField, @"grammar": self.grammarPopUp, @"symbol": self.symbolPopUp };
		[stack addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:[selection(>=50,<=225)]" options:0 metrics:nil views:sized]];
		[stack addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:[grammar(>=125@400,>=50,<=225)]" options:0 metrics:nil views:sized]];
		[stack addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:[symbol(>=125@450,>=50)]" options:0 metrics:nil views:sized]];
#endif
		OakSetupKeyViewLoop(@[ self, _navigationBackButton, _navigationForwardButton, _grammarPopUp, _tabSizePopUp, _bundleItemsPopUp, _symbolPopUp, _macroRecordingButton ]);

		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(grammarPopUpButtonWillPopUp:) name:NSPopUpButtonWillPopUpNotification object:self.grammarPopUp];
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(bundleItemsPopUpButtonWillPopUp:) name:NSPopUpButtonWillPopUpNotification object:self.bundleItemsPopUp];
		[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(symbolPopUpButtonWillPopUp:) name:NSPopUpButtonWillPopUpNotification object:self.symbolPopUp];
	}
	return self;
}

- (void)setupTabSizeMenu:(id)sender
{
	MBMenu const items = {
		{ @"Current Indent" },
		{ @"Indent Size",  @selector(nop:) },
		MBMenuItem{ @"2",            @selector(takeTabSizeFrom:) }.withTag(2).withIndent(1).withTarget(self.target),
		MBMenuItem{ @"3",            @selector(takeTabSizeFrom:) }.withTag(3).withIndent(1).withTarget(self.target),
		MBMenuItem{ @"4",            @selector(takeTabSizeFrom:) }.withTag(4).withIndent(1).withTarget(self.target),
		MBMenuItem{ @"8",            @selector(takeTabSizeFrom:) }.withTag(8).withIndent(1).withTarget(self.target),
		MBMenuItem{ @"Other…",       @selector(showTabSizeSelectorPanel:) }.withIndent(1).withTarget(self.target),
		{ /* -------- */ },
		{ @"Indent Using", @selector(nop:) },
		MBMenuItem{ @"Auto",         @selector(setIndentAutomatically:) }.withIndent(1).withTarget(self.target),
		MBMenuItem{ @"Tabs",         @selector(setIndentWithTabs:) }.withIndent(1).withTarget(self.target),
		MBMenuItem{ @"Spaces",       @selector(setIndentWithSpaces:) }.withIndent(1).withTarget(self.target),
	};
	self.tabSizePopUp.menu = MBCreateMenu(items);
}

- (void)setTarget:(id)newTarget
{
	_target = newTarget;
	[self setupTabSizeMenu:self];
}

- (void)setNavigationTarget:(id)newTarget
{
	_navigationTarget = newTarget;
	self.navigationBackButton.target = newTarget;
	self.navigationForwardButton.target = newTarget;
}

- (void)setCanNavigateBack:(BOOL)flag
{
	_canNavigateBack = flag;
	self.navigationBackButton.enabled = flag;
}

- (void)setCanNavigateForward:(BOOL)flag
{
	_canNavigateForward = flag;
	self.navigationForwardButton.enabled = flag;
}

- (void)updateMacroRecordingAnimation:(NSTimer*)aTimer
{
	CGFloat fraction = std::clamp(0.70 + 0.30 * cos(M_PI + _recordingTime), 0.00, 1.0);
	self.macroRecordingButton.alphaValue = fraction;
	_recordingTime += 0.075;
}

- (void)grammarPopUpButtonWillPopUp:(NSNotification*)aNotification
{
	NSMenu* grammarMenu = self.grammarPopUp.menu;
	[grammarMenu removeAllItems];

	std::multimap<std::string, bundles::item_ptr, text::less_t> grammars;
	for(auto item : bundles::query(bundles::kFieldAny, NULL_STR, scope::wildcard, bundles::kItemTypeGrammar))
	{
		if(item->value_for_field(bundles::kFieldGrammarScope) != NULL_STR)
			grammars.emplace(item->name(), item);
	}

	for(auto pair : grammars)
	{
		if(!pair.second->hidden_from_user())
		{
			NSMenuItem* item = [grammarMenu addItemWithTitle:[NSString stringWithCxxString:pair.first] action:@selector(takeGrammarUUIDFrom:) keyEquivalent:@""];
			[item setKeyEquivalentCxxString:key_equivalent(pair.second)];
			[item setRepresentedObject:[NSString stringWithCxxString:pair.second->uuid()]];
			[item setTarget:self.target];
		}
	}

	if(grammars.empty())
		[grammarMenu addItemWithTitle:@"No Grammars Loaded" action:@selector(nop:) keyEquivalent:@""];

	[grammarMenu update];

	for(NSMenuItem* item in grammarMenu.itemArray)
	{
		if([item state] == NSControlStateValueOn)
			[self.grammarPopUp selectItem:item];
	}
}

- (void)bundleItemsPopUpButtonWillPopUp:(NSNotification*)aNotification
{
	[self.delegate showBundleItemSelector:self.bundleItemsPopUp];
}

- (void)symbolPopUpButtonWillPopUp:(NSNotification*)aNotification
{
	[self.delegate showSymbolSelector:self.symbolPopUp];
}

// ===========
// = Actions =
// ===========

- (void)showBundlesMenu:(id)sender
{
	[self.bundleItemsPopUp performClick:self];
}

// ==============
// = Properties =
// ==============

- (void)setSelectionString:(NSString*)newSelectionString
{
	if(_selectionString == newSelectionString || [_selectionString isEqualToString:newSelectionString])
		return;
	_selectionString = newSelectionString;

	newSelectionString = [newSelectionString stringByReplacingOccurrencesOfString:@"&" withString:@", "];
	newSelectionString = [newSelectionString stringByReplacingOccurrencesOfString:@"x" withString:@"×"];
	self.selectionField.stringValue = newSelectionString;
}

- (void)setGrammarName:(NSString*)newGrammarName
{
	if(_grammarName == newGrammarName || [_grammarName isEqualToString:newGrammarName])
		return;
	_grammarName = newGrammarName;
	[self.grammarPopUp.menu removeAllItems];
	[self.grammarPopUp addItemWithTitle:newGrammarName ?: @"(no grammar)"];
}

- (void)setSymbolName:(NSString*)newSymbolName
{
	if(_symbolName == newSymbolName || [_symbolName isEqualToString:newSymbolName])
		return;
	_symbolName = newSymbolName;
	[self.symbolPopUp.menu removeAllItems];
	[self.symbolPopUp addItemWithTitle:newSymbolName ?: @"Symbols"];
}

- (void)setFileType:(NSString*)newFileType
{
	if(_fileType == newFileType)
		return;

	_fileType = newFileType;
	for(auto const& item : bundles::query(bundles::kFieldGrammarScope, to_s(newFileType)))
		self.grammarName = [NSString stringWithCxxString:item->name()];
}

- (void)setRecordingTimer:(NSTimer*)aTimer
{
	if(_recordingTimer != aTimer)
	{
		[_recordingTimer invalidate];
		_recordingTimer = aTimer;
	}
}

- (void)setRecordingMacro:(BOOL)flag
{
	_recordingMacro = flag;
	if(_recordingMacro)
	{
		self.recordingTimer = [NSTimer scheduledTimerWithTimeInterval:0.02 target:self selector:@selector(updateMacroRecordingAnimation:) userInfo:nil repeats:YES];
	}
	else
	{
		self.recordingTimer = nil;
		_recordingTime = 0;
		[self updateMacroRecordingAnimation:nil];
	}
}

- (void)updateTabSettings
{
	NSString* label = _softTabs ? @"Soft Tabs" : @"Tab Size";
	if(_automaticallyDetectsIndentation)
		label = _softTabs ? @"Auto (Spaces)" : @"Auto (Tabs)";
	self.tabSizePopUp.title = [NSString stringWithFormat:@"%@:\u2003%lu", label, _tabSize];
}

- (void)setTabSize:(NSUInteger)size
{
	_tabSize = size;
	[self updateTabSettings];
}

- (void)setSoftTabs:(BOOL)flag
{
	_softTabs = flag;
	[self updateTabSettings];
}

- (void)setAutomaticallyDetectsIndentation:(BOOL)flag
{
	_automaticallyDetectsIndentation = flag;
	[self updateTabSettings];
}

- (void)dealloc
{
	[NSNotificationCenter.defaultCenter removeObserver:self];
	self.recordingTimer = nil;
}
@end
