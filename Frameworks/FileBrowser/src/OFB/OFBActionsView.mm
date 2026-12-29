#import "OFBActionsView.h"
#import <OakAppKit/src/OakAppKit.h>
#import <OakAppKit/src/OakUIConstructionFunctions.h>
#import <OakAppKit/src/NSImage Additions.h>

static NSButton* OakCreateImageButton (NSImage* image)
{
	NSButton* res = [NSButton new];
	[res setButtonType:NSButtonTypeMomentaryChange];
	[res setBordered:NO];
	[res setImage:image];
	[res setImagePosition:NSImageOnly];
	return res;
}

@implementation OFBActionsView
- (id)initWithFrame:(NSRect)aRect
{
	if(self = [super initWithFrame:aRect])
	{
		self.createButton       = OakCreateImageButton([NSImage imageNamed:NSImageNameAddTemplate]);
		self.actionsPopUpButton = OakCreateActionPopUpButton();
		self.reloadButton       = OakCreateImageButton([NSImage imageNamed:NSImageNameRefreshTemplate]);
		self.searchButton       = OakCreateImageButton([NSImage imageNamed:@"SearchTemplate" inSameBundleAsClass:[self class]]);
		self.favoritesButton    = OakCreateImageButton([NSImage imageNamed:@"FavoritesTemplate" inSameBundleAsClass:[self class]]);
		self.scmButton          = OakCreateImageButton([NSImage imageNamed:@"SCMTemplate" inSameBundleAsClass:[self class]]);

		self.createButton.toolTip       = @"Create new file";
		self.reloadButton.toolTip       = @"Reload file browser";
		self.searchButton.toolTip       = @"Search current folder";
		self.favoritesButton.toolTip    = @"Show favorites";
		self.scmButton.toolTip          = @"Show source control management status";

		self.reloadButton.image.accessibilityDescription    = self.reloadButton.toolTip;
		self.createButton.image.accessibilityDescription    = self.createButton.toolTip;
		self.searchButton.image.accessibilityDescription    = self.searchButton.toolTip;
		self.favoritesButton.image.accessibilityDescription = self.favoritesButton.toolTip;
		self.scmButton.image.accessibilityDescription       = self.scmButton.toolTip;

#if defined(GNUSTEP)
		NSView* actions = self.actionsPopUpButton;
#else
		// The action pop-up keeps its width, with its arrow at the trailing edge.
		NSView* actions = [NSView new];
		OakAddAutoLayoutViewsToSuperview(@[ self.actionsPopUpButton ], actions);
		[actions addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:[popup]|" options:0 metrics:nil views:@{ @"popup": self.actionsPopUpButton }]];
		[actions addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[popup]|" options:0 metrics:nil views:@{ @"popup": self.actionsPopUpButton }]];
#endif

		// The buttons in a row, the history buttons at the trailing end: a
		// stack view on both platforms, which the GNUstep theme shows as a
		// GtkBox. The divider above it belongs to the file browser view.
		NSView* divider = OakCreateNSBoxSeparator();
		NSView* spacer  = [NSView new];
		[spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
		[spacer setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
		for(NSView* view in @[ self.createButton, divider, actions, spacer, self.reloadButton, self.searchButton, self.favoritesButton, self.scmButton ])
			[self addArrangedSubview:view];

		self.orientation  = NSUserInterfaceLayoutOrientationHorizontal;
		self.alignment    = NSLayoutAttributeCenterY;
		self.distribution = NSStackViewDistributionFill;

#if defined(GNUSTEP)
		self.spacing    = 4;
		self.edgeInsets = NSEdgeInsetsMake(2, 4, 2, 4);
#else
		self.spacing    = 4;
		self.edgeInsets = NSEdgeInsetsMake(0, 8, 0, 12);
		[self setCustomSpacing:8 afterView:self.createButton];
		[self setCustomSpacing:8 afterView:divider];
		[self setCustomSpacing:8 afterView:actions];
		[self setCustomSpacing:0 afterView:spacer];
		[self.heightAnchor constraintEqualToConstant:24].active = YES;
		[divider.widthAnchor constraintEqualToConstant:1].active = YES;
		[divider.heightAnchor constraintEqualToConstant:15].active = YES;
		[actions.widthAnchor constraintEqualToConstant:31].active = YES;
		[spacer.heightAnchor constraintEqualToConstant:1].active = YES;
#endif

		OakSetupKeyViewLoop(@[ self, _createButton, _actionsPopUpButton, _reloadButton, _searchButton, _favoritesButton, _scmButton ]);
	}
	return self;
}
@end
