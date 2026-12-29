#import "OFBHeaderView.h"
#import <OakAppKit/src/OakAppKit.h>
#import <OakAppKit/src/OakUIConstructionFunctions.h>

static NSButton* OakCreateImageButton (NSString* imageName)
{
	NSButton* res = [[NSButton alloc] initWithFrame:NSZeroRect];
	[res setButtonType:NSButtonTypeMomentaryChange];
	[res setBordered:NO];
	[res setImage:[NSImage imageNamed:imageName]];
	[res setImagePosition:NSImageOnly];
	return res;
}

static NSPopUpButton* OakCreateFolderPopUpButton ()
{
	NSPopUpButton* res = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
	[res setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	[res setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
	[res setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
	[res setBordered:NO];
	return res;
}

// The folder pop-up and the history buttons in a row: a stack view on both
// platforms, which the GNUstep theme shows as a GtkBox. The divider below it
// belongs to the file browser view.
@implementation OFBHeaderView
- (id)initWithFrame:(NSRect)aRect
{
	if(self = [super initWithFrame:aRect])
	{
		self.folderPopUpButton       = OakCreateFolderPopUpButton();
		self.goBackButton            = OakCreateImageButton(NSImageNameGoLeftTemplate);
		self.goBackButton.toolTip    = @"Go Back";
		self.goForwardButton         = OakCreateImageButton(NSImageNameGoRightTemplate);
		self.goForwardButton.toolTip = @"Go Forward";

		self.folderPopUpButton.accessibilityLabel           = @"Current folder";
		self.goBackButton.image.accessibilityDescription    = self.goBackButton.toolTip;
		self.goForwardButton.image.accessibilityDescription = self.goForwardButton.toolTip;

		NSView* divider = OakCreateNSBoxSeparator();
		for(NSView* view in @[ self.folderPopUpButton, divider, self.goBackButton, self.goForwardButton ])
			[self addArrangedSubview:view];

		self.orientation  = NSUserInterfaceLayoutOrientationHorizontal;
		self.alignment    = NSLayoutAttributeCenterY;
		self.distribution = NSStackViewDistributionFill;
		[self.folderPopUpButton.widthAnchor constraintGreaterThanOrEqualToConstant:75].active = YES;

#if defined(GNUSTEP)
		self.spacing    = 4;
		self.edgeInsets = NSEdgeInsetsMake(2, 4, 2, 4);
#else
		CGFloat topPadding = 4;
		CGFloat bottomPadding = 4;
		if(@available(macOS 27, *)) {
			topPadding = 6;
			bottomPadding = 6;
		}
		else if(@available(macOS 26, *)) {}
		else {
			topPadding = 6;
			bottomPadding = 5;
		}

		self.spacing    = 2;
		self.edgeInsets = NSEdgeInsetsMake(0, 3, 0, 3);
		[self setCustomSpacing:3 afterView:self.folderPopUpButton];
		[self.heightAnchor constraintEqualToConstant:topPadding + 15 + bottomPadding].active = YES;
		[divider.widthAnchor constraintEqualToConstant:1].active = YES;
		[divider.heightAnchor constraintEqualToConstant:15].active = YES;
		[self.goBackButton.widthAnchor constraintEqualToConstant:22].active = YES;
		[self.goForwardButton.widthAnchor constraintEqualToConstant:22].active = YES;
#endif

		OakSetupKeyViewLoop(@[ self, _folderPopUpButton, _goBackButton, _goForwardButton ]);
	}
	return self;
}
@end
